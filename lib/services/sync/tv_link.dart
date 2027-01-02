import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/catalog.dart';
import 'link_crypto.dart';
import 'link_server.dart';
import 'shared_data.dart';
import 'sync_journal.dart';

/// Côté télé : montre un code, reçoit ce que le téléphone envoie, et lui renvoie
/// ce qui a été fait ici. Les sources, elles, se gèrent sur le téléphone.
class TvLink extends ChangeNotifier {
  TvLink({
    required this.catalog,
    required this.preferences,
    http.Client? client,
    Uri? server,
  }) : _server = LinkServer(client ?? http.Client(), server ?? linkServer) {
    _state = jsonDecode(preferences.getString(_key) ?? 'null') as Map?;
  }

  static const _key = 'link.phone';
  static const _waitDelay = Duration(seconds: 3);
  static const _pullDelay = Duration(minutes: 1);

  final Catalog catalog;
  final SharedPreferences preferences;
  final LinkServer _server;

  /// Le lien en place : identifiant, jeton, clé privée, clé du téléphone,
  /// dernier envoi reçu et journal.
  Map<dynamic, dynamic>? _state;

  /// Le lien proposé, tant qu'aucun téléphone n'a donné le code.
  Map<String, dynamic>? _offer;
  Timer? _timer;
  bool _offering = false;
  bool _busy = false;
  bool _disposed = false;

  bool get isLinked => _state != null;

  /// Dernière réception, ou `null` si rien n'est encore arrivé.
  DateTime? get receivedAt => switch (_state?['date']) {
    final int date => DateTime.fromMillisecondsSinceEpoch(date),
    _ => null,
  };

  /// Les six chiffres à taper, ou `null` en les attendant.
  String? get code => _offer?['code'] as String?;

  /// L'adresse à mettre dans le QR code.
  Uri? get invite => _offer == null
      ? null
      : linkServer.replace(
          path: '/connexion',
          fragment: '$code.${_offer!['public']}',
        );

  String? get error => _error;
  String? _error;

  /// Échange maintenant avec le téléphone, puis régulièrement.
  void start() => _schedule(Duration.zero);

  /// Propose un code, renouvelé quand il expire, jusqu'à [stopOffer].
  void offer() {
    _offering = true;
    _schedule(Duration.zero);
  }

  void stopOffer() {
    _offering = false;
    _offer = null;
    _error = null;
    _schedule(_pullDelay);
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    if (_disposed || !(isLinked || _offering)) return;
    _timer = Timer(delay, () => unawaited(_tick()));
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      if (isLinked) {
        await _pull();
      } else if (_offer case final offer?
          when DateTime.now().isBefore(offer['expires'] as DateTime)) {
        await _wait(offer);
      } else {
        await _ask();
      }
      _error = null;
    } on LinkException catch (e) {
      _error = e.message;
    } on Object catch (e) {
      debugPrint('Lien avec le téléphone : $e');
      _error = 'Les données reçues sont illisibles.';
    } finally {
      _busy = false;
    }
    if (_disposed) return;
    notifyListeners();
    _schedule(isLinked ? _pullDelay : _waitDelay);
  }

  Future<void> _ask() async {
    _offer = null;
    final (:public, :private) = await newKeys();
    final answer = await _server.send('POST', 'start', body: {'key': public});
    if (!_offering) return;
    _offer = {
      'id': answer['id'],
      'token': answer['token'],
      'code': answer['code'],
      'public': public,
      'private': private,
      'expires': DateTime.now().add(
        // Un peu d'avance, pour ne pas montrer un code qui expire.
        Duration(seconds: (answer['expiresIn'] as int) - 20),
      ),
    };
  }

  /// Regarde si un téléphone a donné le code.
  Future<void> _wait(Map<String, dynamic> offer) async {
    final Map<String, dynamic> answer;
    try {
      answer = await _server.send(
        'GET',
        offer['id'] as String,
        token: offer['token'] as String,
      );
    } on Unlinked {
      // Le serveur a redémarré : un autre code sera demandé.
      _offer = null;
      return;
    }
    // L'écran a pu être quitté entre-temps, mais le téléphone a accepté.
    if (!answer.containsKey('data')) return;
    _offer = null;
    _offering = false;
    await _save({
      'id': offer['id'],
      'token': offer['token'],
      'private': offer['private'],
      'version': 0,
    });
    await _receive(answer);
  }

  SyncJournal? _readJournal() => switch (_state?['journal']) {
    final Map<dynamic, dynamic> json => SyncJournal.fromJson(json.cast()),
    _ => null,
  };

  Future<void> _pull() async {
    // Même sans réseau : la date d'un changement compte.
    if (_readJournal() case final journal?) {
      journal.record(catalog.shared, catalog.namesOf);
      final json = journal.toJson(withNames: true);
      if (jsonEncode(json) != jsonEncode(_state!['journal'])) {
        await _save({..._state!, 'journal': json});
      }
    }
    final state = _state;
    if (state == null) return;
    try {
      final answer = await _server.send(
        'GET',
        '${state['id']}?since=${state['version']}',
        token: state['token'] as String,
      );
      await _receive(answer);
      // Un serveur plus ancien ne sait pas le faire.
      if (answer.containsKey('back')) await _push();
    } on Unlinked {
      await _save(null);
    }
  }

  Future<void> _receive(Map<String, dynamic> answer) async {
    final data = answer['data'], state = _state;
    if (data is! String || state == null) return;
    final json = await unseal(data, state['private'] as String);
    final received = SharedData.fromJson(json);
    final before = switch (state['data']) {
      final Map<dynamic, dynamic> json => SharedData.fromJson(json.cast()),
      // La playlist du premier lancement s'en va si le téléphone ne l'a plus.
      _ => const SharedData(
        sources: [(url: defaultPlaylist, label: '', enabled: true)],
      ),
    };
    // Absent si le téléphone a une version plus ancienne.
    final theirs = switch (json['journal']) {
      final Map<String, dynamic> journal => SyncJournal.fromJson(journal),
      _ => null,
    };
    var journal = _readJournal();
    if (journal == null || theirs == null) {
      await catalog.applyShared(before, received);
      // Le reste, propre à cette télé, est noté comme fait maintenant.
      journal = theirs?..record(catalog.shared, catalog.namesOf);
    } else {
      final now = catalog.shared.copyWith(sources: before.sources);
      journal.record(now, catalog.namesOf);
      journal.merge(theirs);
      final after = journal.applyTo(now, catalog.namesOf);
      // L'ordre des favoris se choisit sur le téléphone.
      final wanted = after.favorites.toSet();
      final sorted = <String>{
        for (final key in received.favorites)
          ...catalog.namesOf(key).where(wanted.contains).take(1),
        ...wanted,
      };
      final updated = after.copyWith(
        sources: received.sources,
        favorites: [...sorted],
      );
      if (jsonEncode(updated) != jsonEncode(now)) {
        await catalog.applyShared(now, updated);
      }
    }
    if (_state != state) return;
    await _save({
      ...state,
      'version': answer['version'],
      'date': DateTime.now().millisecondsSinceEpoch,
      'data': received.toJson(),
      'journal': journal?.toJson(withNames: true),
      // La première clé reçue reste : personne ne peut s'y substituer.
      'phone': state['phone'] ?? json['reply'],
    });
  }

  /// Renvoie au téléphone ce qui a changé ici.
  Future<void> _push() async {
    final state = _state, journal = _readJournal();
    if (state == null || journal == null || state['phone'] == null) return;
    final data = {'journal': journal.toJson()};
    final mark = markOf(data);
    if (state['sent'] == mark) return;
    await _server.send(
      'POST',
      state['id'] as String,
      token: state['token'] as String,
      body: {'data': await sealFor(state['phone'] as String, data)},
    );
    if (_state == state) await _save({...state, 'sent': mark});
  }

  Future<void> _save(Map<dynamic, dynamic>? state) async {
    _state = state;
    state == null
        ? await preferences.remove(_key)
        : await preferences.setString(_key, jsonEncode(state));
    if (!_disposed) notifyListeners();
  }

  /// Rompt le lien. Ce qui a été reçu reste sur la télé.
  Future<void> unlink() async {
    final state = _state;
    if (state == null) return;
    await _save(null);
    await _server.forget(state);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
