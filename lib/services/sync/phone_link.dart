import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/catalog.dart';
import 'link_crypto.dart';
import 'link_server.dart';
import 'sync_journal.dart';

/// Côté téléphone : envoie sources, favoris et vidéos commencées aux télés, et
/// reprend ce qui a été fait sur elles.
class PhoneLink extends ChangeNotifier {
  PhoneLink({
    required this.catalog,
    required this.preferences,
    http.Client? client,
    Uri? server,
    this.delay = const Duration(seconds: 15),
  }) : _server = LinkServer(client ?? http.Client(), server ?? linkServer) {
    _links = (jsonDecode(preferences.getString(_key) ?? '[]') as List).cast();
    catalog.addListener(_onChange);
  }

  static const _key = 'link.tvs';
  static const _journalKey = 'link.journal';
  static const _pullDelay = Duration(minutes: 1);

  /// Un serveur trop ancien pour les retours est redemandé après ce délai.
  static const _probeDelay = Duration(minutes: 10);

  final Catalog catalog;
  final SharedPreferences preferences;

  /// Regroupe les changements faits coup sur coup.
  final Duration delay;
  final LinkServer _server;
  late List<Map<dynamic, dynamic>> _links;
  Timer? _timer;

  /// Relève les télés tant que l'application est à l'écran.
  Timer? _poll;
  DateTime? _probed;
  Future<void>? _sending;
  bool _failed = false;
  bool _disposed = false;

  /// Nombre de télés connectées.
  int get count => _links.length;

  /// Le dernier envoi n'a pas abouti : il sera retenté.
  bool get hasFailed => _failed;

  void _onChange() {
    if (_links.isEmpty || _disposed) return;
    _timer ??= Timer(delay, () => unawaited(send()));
  }

  /// L'application est à l'écran : échange maintenant, puis régulièrement.
  void start() {
    _poll?.cancel();
    _poll = Timer.periodic(_pullDelay, (_) => unawaited(send()));
    unawaited(send());
  }

  /// L'application quitte l'écran : un dernier échange, car la télé prend
  /// souvent la suite.
  void pause() {
    stop();
    unawaited(send());
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
  }

  /// Donne à la télé qui affiche [invite] accès aux données de ce téléphone.
  Future<void> connect(LinkInvite invite) async {
    final Map<String, dynamic> answer;
    try {
      answer = await _server.send('POST', 'claim', body: {'code': invite.code});
    } on Unlinked {
      throw const LinkException('Le lien a été refusé. Réessayez.');
    }
    final link = {
      'id': answer['id'],
      'token': answer['token'],
      'key': answer['key'],
    };
    if (invite.key != null && invite.key != answer['key']) {
      // Une autre télé que celle du QR code.
      await _server.forget(link);
      throw const LinkException(
        'Cette télé n’a pas pu être reconnue. Scannez le QR code affiché.',
      );
    }
    _links.add(link);
    await _save();
    await send();
    if (_failed) {
      throw const LinkException(
        'La télé est connectée, mais l’envoi a échoué. Il sera retenté.',
      );
    }
  }

  /// Échange ce qui a changé. Un seul échange à la fois.
  Future<void> send() async {
    _timer?.cancel();
    _timer = null;
    while (_sending != null) {
      await _sending;
    }
    if (_links.isEmpty || _disposed) return;
    final sending = _sending = _send();
    try {
      await sending;
    } finally {
      _sending = null;
    }
  }

  /// Reprend ce qui a été fait sur les télés. Renvoie `false` en cas d'échec.
  Future<bool> _receive(SyncJournal journal) async {
    var complete = true;
    for (final link in [..._links]) {
      // Connu une fois que le serveur a dit savoir le faire.
      if (link['back'] == null) continue;
      try {
        final answer = await _server.send(
          'GET',
          '${link['id']}?since=${link['back']}',
          token: link['token'] as String,
        );
        if (answer['data'] case final String data) {
          final json = await unseal(data, link['private'] as String);
          final now = catalog.shared;
          journal.record(now, catalog.namesOf);
          if (journal.merge(
            SyncJournal.fromJson(json['journal'] as Map<String, dynamic>),
          )) {
            await catalog.applyShared(
              now,
              journal.applyTo(now, catalog.namesOf),
            );
          }
        }
        link['back'] = answer['version'];
      } on Unlinked {
        // L'envoi qui suit dira si le lien est vraiment rompu.
        link['back'] = null;
        _probed = null;
      } on LinkException catch (e) {
        debugPrint('Retour de la télé : $e');
        complete = false;
      } on Object catch (e) {
        debugPrint('Retour de la télé illisible : $e');
        complete = false;
      }
    }
    return complete;
  }

  Future<void> _saveJournal(SyncJournal journal) => preferences.setString(
    _journalKey,
    jsonEncode(journal.toJson(withNames: true)),
  );

  Future<void> _send() async {
    // Au démarrage, les sources ne sont pas encore lues : la télé croirait
    // qu'elles ont été supprimées.
    if (catalog.loading && catalog.sources.isEmpty) {
      _onChange();
      return;
    }
    final journal = SyncJournal.fromJson(
      jsonDecode(preferences.getString(_journalKey) ?? '{}')
          as Map<String, dynamic>,
    )..record(catalog.shared, catalog.namesOf);
    // Même sans réseau : la date d'un changement compte.
    await _saveJournal(journal);
    var failed = !await _receive(journal);
    final shared = catalog.shared;
    journal.record(shared, catalog.namesOf);
    await _saveJournal(journal);
    final data = {...shared.toJson(), 'journal': journal.toJson()};
    final mark = markOf(data);
    final now = DateTime.now();
    final probing = _probed == null || now.difference(_probed!) > _probeDelay;
    if (probing) _probed = now;
    for (final link in [..._links]) {
      if (link['sent'] == mark && (link['back'] != null || !probing)) continue;
      if (link['private'] == null) {
        final keys = await newKeys();
        link['private'] = keys.private;
        link['reply'] = keys.public;
      }
      try {
        final answer = await _server.send(
          'POST',
          link['id'] as String,
          token: link['token'] as String,
          body: {
            'data': await sealFor(link['key'] as String, {
              ...data,
              // De quoi chiffrer la réponse.
              'reply': link['reply'],
            }),
          },
        );
        link['sent'] = mark;
        if (answer.containsKey('back')) link['back'] ??= 0;
      } on Unlinked {
        _links.remove(link);
      } on LinkException catch (e) {
        debugPrint('Envoi à la télé : $e');
        failed = true;
      }
    }
    _failed = failed;
    if (_disposed) return;
    if (failed) {
      _timer ??= Timer(const Duration(minutes: 5), () => unawaited(send()));
    }
    await _save();
  }

  Future<void> _save() async {
    await preferences.setString(_key, jsonEncode(_links));
    if (!_disposed) notifyListeners();
  }

  /// Rompt le lien avec toutes les télés.
  Future<void> disconnect() async {
    final links = _links;
    _links = [];
    _failed = false;
    await _save();
    await preferences.remove(_journalKey);
    for (final link in links) {
      await _server.forget(link);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    stop();
    catalog.removeListener(_onChange);
    super.dispose();
  }
}
