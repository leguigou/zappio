import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'catalog.dart';
import 'shared_data.dart';

/// Serveur qui met en relation un téléphone et une télé.
final linkServer = Uri.parse('https://zappio.deloffre.fr');

/// Échec, avec un message affichable tel quel.
class LinkException implements Exception {
  const LinkException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// L'autre appareil a rompu le lien.
class _Unlinked implements Exception {}

/// Ce que dit le QR code de la télé : son code, et sa clé, que le serveur ne
/// peut alors pas remplacer par une autre.
typedef LinkInvite = ({String code, String? key});

/// Lit l'adresse d'un QR code, ou `null` si elle ne vient pas d'une télé.
LinkInvite? parseInvite(Uri link) {
  final isPage =
      link.host == linkServer.host &&
      link.path.replaceAll('/', '') == 'connexion';
  if (!isPage && !(link.isScheme('zappio') && link.host == 'connexion')) {
    return null;
  }
  final match = RegExp(r'^(\d{6})(?:\.([\w-]{43}))?$')
      .firstMatch(link.fragment);
  return match == null ? null : (code: match[1]!, key: match[2]);
}

/// Les demandes au serveur.
class _Server {
  _Server(this._client, this._url);

  final http.Client _client;
  final Uri _url;

  Future<Map<String, dynamic>> send(
    String method,
    String path, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final request = http.Request(method, Uri.parse('$_url/sync/$path'));
    if (token != null) request.headers['X-Sync-Token'] = token;
    if (body != null) request.body = jsonEncode(body);
    final http.Response response;
    final Map<String, dynamic> json;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
      json =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    } on Object {
      throw const LinkException(
        'Le serveur de Zappio ne répond pas. Vérifiez la connexion.',
      );
    }
    if (response.statusCode < 300) return json;
    if (json['error'] == 'lien rompu') throw _Unlinked();
    throw LinkException(switch (response.statusCode) {
      429 => 'Trop d’essais. Réessayez dans un quart d’heure.',
      404 when path == 'claim' && json['error'] != 'route inconnue' =>
        'Ce code n’est pas ou plus valable. Regardez celui de la télé.',
      _ => 'Le serveur de Zappio a refusé (code ${response.statusCode}).',
    });
  }
}

final _exchange = X25519();
final _cipher = Chacha20.poly1305Aead();

String _encode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
Uint8List _decode(String text) => base64Url.decode(base64Url.normalize(text));

Future<SecretKey> _secret(
  KeyPair own,
  List<int> other, {
  required List<int> salt,
}) async => Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
  secretKey: await _exchange.sharedSecretKey(
    keyPair: own,
    remotePublicKey: SimplePublicKey(other, type: KeyPairType.x25519),
  ),
  nonce: salt,
  info: utf8.encode('zappio/lien/1'),
);

/// Chiffre [data] pour la télé dont [key] est la clé publique.
Future<String> sealFor(String key, SharedData data) async {
  final tv = _decode(key);
  final once = await _exchange.newKeyPair();
  final public = (await once.extractPublicKey()).bytes;
  final box = await _cipher.encrypt(
    gzip.encode(utf8.encode(jsonEncode(data))),
    secretKey: await _secret(once, tv, salt: [...public, ...tv]),
  );
  return _encode([...public, ...box.concatenation()]);
}

Future<SharedData> _unseal(String sealed, SimpleKeyPair own) async {
  final bytes = _decode(sealed);
  final public = bytes.sublist(0, 32);
  final tv = (await own.extractPublicKey()).bytes;
  final clear = await _cipher.decrypt(
    SecretBox.fromConcatenation(
      bytes.sublist(32),
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    ),
    secretKey: await _secret(own, public, salt: [...public, ...tv]),
  );
  return SharedData.fromJson(
    jsonDecode(utf8.decode(gzip.decode(clear))) as Map<String, dynamic>,
  );
}

/// Côté télé : montre un code, puis reçoit ce que le téléphone envoie.
class TvLink extends ChangeNotifier {
  TvLink({
    required this.catalog,
    required this.preferences,
    http.Client? client,
    Uri? server,
  }) : _server = _Server(client ?? http.Client(), server ?? linkServer) {
    _state = jsonDecode(preferences.getString(_key) ?? 'null') as Map?;
  }

  static const _key = 'link.phone';
  static const _waitDelay = Duration(seconds: 3);
  static const _pullDelay = Duration(minutes: 1);

  final Catalog catalog;
  final SharedPreferences preferences;
  final _Server _server;

  /// Le lien en place : identifiant, jeton, clé privée et dernier envoi reçu.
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

  /// Relève régulièrement les envois du téléphone.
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
    final pair = await _exchange.newKeyPair();
    final public = _encode((await pair.extractPublicKey()).bytes);
    final answer = await _server.send('POST', 'start', body: {'key': public});
    if (!_offering) return;
    _offer = {
      'id': answer['id'],
      'token': answer['token'],
      'code': answer['code'],
      'public': public,
      'private': _encode(await pair.extractPrivateKeyBytes()),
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
    } on _Unlinked {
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

  Future<void> _pull() async {
    final state = _state!;
    try {
      await _receive(
        await _server.send(
          'GET',
          '${state['id']}?since=${state['version']}',
          token: state['token'] as String,
        ),
      );
    } on _Unlinked {
      await _save(null);
    }
  }

  Future<void> _receive(Map<String, dynamic> answer) async {
    final data = answer['data'], state = _state;
    if (data is! String || state == null) return;
    final received = await _unseal(
      data,
      await _exchange.newKeyPairFromSeed(_decode(state['private'] as String)),
    );
    final before = switch (state['data']) {
      final Map<dynamic, dynamic> json => SharedData.fromJson(json.cast()),
      // La playlist du premier lancement s'en va si le téléphone ne l'a plus.
      _ => const SharedData(
        sources: [(url: defaultPlaylist, label: '', enabled: true)],
      ),
    };
    await catalog.applyShared(before, received);
    if (_state != state) return;
    await _save({
      ...state,
      'version': answer['version'],
      'date': DateTime.now().millisecondsSinceEpoch,
      'data': received.toJson(),
    });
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
    await _forget(_server, state);
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// Prévient le serveur, sans insister : l'autre appareil n'y accédera plus de
/// toute façon d'ici.
Future<void> _forget(_Server server, Map<dynamic, dynamic> link) async {
  try {
    await server.send(
      'DELETE',
      link['id'] as String,
      token: link['token'] as String,
    );
  } on Exception catch (e) {
    debugPrint('Rupture du lien : $e');
  }
}

/// Côté téléphone : envoie sources, favoris et vidéos commencées aux télés.
class PhoneLink extends ChangeNotifier {
  PhoneLink({
    required this.catalog,
    required this.preferences,
    http.Client? client,
    Uri? server,
    this.delay = const Duration(seconds: 15),
  }) : _server = _Server(client ?? http.Client(), server ?? linkServer) {
    _links = (jsonDecode(preferences.getString(_key) ?? '[]') as List).cast();
    catalog.addListener(_onChange);
  }

  static const _key = 'link.tvs';

  final Catalog catalog;
  final SharedPreferences preferences;

  /// Regroupe les changements faits coup sur coup.
  final Duration delay;
  final _Server _server;
  late List<Map<dynamic, dynamic>> _links;
  Timer? _timer;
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

  /// Donne à la télé qui affiche [invite] accès aux données de ce téléphone.
  Future<void> connect(LinkInvite invite) async {
    final Map<String, dynamic> answer;
    try {
      answer = await _server.send('POST', 'claim', body: {'code': invite.code});
    } on _Unlinked {
      throw const LinkException('Le lien a été refusé. Réessayez.');
    }
    final link = {
      'id': answer['id'],
      'token': answer['token'],
      'key': answer['key'],
    };
    if (invite.key != null && invite.key != answer['key']) {
      // Une autre télé que celle du QR code.
      await _forget(_server, link);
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

  /// Envoie ce qui a changé. Un seul envoi à la fois.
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

  Future<void> _send() async {
    final data = catalog.shared;
    final mark = '${hashes.sha256.convert(utf8.encode(jsonEncode(data)))}';
    var failed = false;
    for (final link in [..._links]) {
      if (link['sent'] == mark) continue;
      try {
        await _server.send(
          'POST',
          link['id'] as String,
          token: link['token'] as String,
          body: {'data': await sealFor(link['key'] as String, data)},
        );
        link['sent'] = mark;
      } on _Unlinked {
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
    for (final link in links) {
      await _forget(_server, link);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    catalog.removeListener(_onChange);
    super.dispose();
  }
}
