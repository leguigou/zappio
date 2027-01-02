import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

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

/// De nouvelles clés pour cet appareil.
Future<({String public, String private})> newKeys() async {
  final pair = await _exchange.newKeyPair();
  return (
    public: _encode((await pair.extractPublicKey()).bytes),
    private: _encode(await pair.extractPrivateKeyBytes()),
  );
}

/// Chiffre [data] pour l'appareil dont [key] est la clé publique.
Future<String> sealFor(String key, Object data) async {
  final other = _decode(key);
  final once = await _exchange.newKeyPair();
  final public = (await once.extractPublicKey()).bytes;
  final box = await _cipher.encrypt(
    gzip.encode(utf8.encode(jsonEncode(data))),
    secretKey: await _secret(once, other, salt: [...public, ...other]),
  );
  return _encode([...public, ...box.concatenation()]);
}

/// Déchiffre ce qui a été envoyé à l'appareil dont [private] est la clé privée.
Future<Map<String, dynamic>> unseal(String sealed, String private) async {
  final own = await _exchange.newKeyPairFromSeed(_decode(private));
  final bytes = _decode(sealed);
  final public = bytes.sublist(0, 32);
  final me = (await own.extractPublicKey()).bytes;
  final clear = await _cipher.decrypt(
    SecretBox.fromConcatenation(
      bytes.sublist(32),
      nonceLength: _cipher.nonceLength,
      macLength: _cipher.macAlgorithm.macLength,
    ),
    secretKey: await _secret(own, public, salt: [...public, ...me]),
  );
  return jsonDecode(utf8.decode(gzip.decode(clear))) as Map<String, dynamic>;
}

/// Empreinte de [data], pour ne renvoyer que ce qui a changé.
String markOf(Object data) =>
    '${hashes.sha256.convert(utf8.encode(jsonEncode(data)))}';
