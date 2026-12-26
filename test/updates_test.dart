import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zappio/services/updates.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('zappio/updates');
  final apk = List.generate(300000, (i) => i % 251);
  late Directory root;
  late Map<String, Object?> manifest;
  late List<int> served;
  late List<String> installed;
  late bool allowed;
  late Updates updates;
  final requested = <String>[];
  var downloads = 0;

  Updates create(int code, {Uri? depot}) => Updates(
    directory: Directory('${root.path}/updates'),
    installedCode: code,
    installedName: '1',
    depot: depot,
    client: MockClient((request) async {
      requested.add(request.url.path);
      if (request.url.path.endsWith('/latest.json')) {
        return http.Response(jsonEncode(manifest), 200);
      }
      downloads++;
      return http.Response.bytes(served, 200);
    }),
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('zappio');
    requested.clear();
    downloads = 0;
    installed = [];
    allowed = true;
    served = apk;
    manifest = {
      'versionCode': 11,
      'versionName': '1.1.0',
      'size': apk.length,
      'sha256': '${sha256.convert(apk)}',
      'apkUrl': 'https://zappio.deloffre.fr/apk/latest.apk',
    };
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      installed.add(call.arguments as String);
      return allowed;
    });
    updates = create(10);
  });

  tearDown(() {
    updates.dispose();
    root.deleteSync(recursive: true);
  });

  test('télécharge, vérifie puis ouvre l’installateur', () async {
    await updates.check();
    expect(updates.status, UpdateStatus.available);
    expect(downloads, 0);
    await updates.install();
    expect(updates.status, UpdateStatus.ready);
    expect(File(installed.single).readAsBytesSync(), apk);
  });

  test('rien à proposer si la version est la même ou plus ancienne', () async {
    for (final code in [11, 12]) {
      final current = create(code);
      addTearDown(current.dispose);
      await current.check();
      expect(current.shouldOffer, isFalse);
    }
  });

  test('une télé prend sa propre version, jamais celle du téléphone', () async {
    final tv = create(10, depot: Updates.tvDepot);
    addTearDown(tv.dispose);
    await expectLater(tv.check(), throwsFormatException);
    manifest = {
      ...manifest,
      'apkUrl': 'https://zappio.deloffre.fr/tele/latest.apk',
    };
    await tv.check();
    await tv.install();
    expect(tv.status, UpdateStatus.ready);
    expect(requested.toSet(), {'/tele/latest.json', '/tele/latest.apk'});
  });

  test('n’ouvre jamais un fichier différent de celui annoncé', () async {
    await updates.check();
    for (final wrong in [
      [...apk]..[7] = 0,
      apk.sublist(1),
      [...apk, 1],
    ]) {
      served = wrong;
      await updates.install();
      expect(updates.status, UpdateStatus.available);
      expect(updates.error, isNotNull);
    }
    expect(installed, isEmpty);
  });

  test('après l’autorisation, installe sans retélécharger', () async {
    allowed = false;
    await updates.check();
    await updates.install();
    expect(updates.error, contains('Autorisez'));
    allowed = true;
    await updates.install();
    expect(updates.error, isNull);
    expect((downloads, installed.length), (1, 2));

    // Même après un redémarrage ; puis le fichier est effacé une fois installé.
    final restarted = create(10);
    addTearDown(restarted.dispose);
    await restarted.check();
    expect(restarted.status, UpdateStatus.ready);
    final updated = create(11);
    addTearDown(updated.dispose);
    await updated.check();
    expect(File(installed.first).existsSync(), isFalse);
  });

  test('refuse une annonce invalide ou venant d’ailleurs', () async {
    for (final change in <String, Object?>{
      'apkUrl': 'https://autre.invalid/latest.apk',
      'sha256': '',
      'size': 0,
      'versionCode': '11',
    }.entries) {
      final valid = manifest;
      manifest = {...valid, change.key: change.value};
      await expectLater(updates.check(), throwsFormatException);
      expect(updates.shouldOffer, isFalse);
      manifest = valid;
    }
  });
}
