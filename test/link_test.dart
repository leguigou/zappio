import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/services/catalog.dart';
import 'package:zappio/services/device_link.dart';
import 'package:zappio/services/playlist_repository.dart';
import 'package:zappio/services/shared_data.dart';

/// Le vrai serveur, sur cette machine : l'application et lui doivent
/// s'entendre.
void main() {
  late Directory directory;
  late Process server;
  late Uri url;
  final disposals = <void Function()>[];

  setUpAll(() async {
    directory = Directory.systemTemp.createTempSync('link');
    final free = await ServerSocket.bind('127.0.0.1', 0);
    url = Uri.parse('http://127.0.0.1:${free.port}');
    await free.close();
    server = await Process.start(
      'python3',
      ['server/app.py'],
      environment: {
        'DATA_DIR': '${directory.path}/data',
        'PORT': '${url.port}',
        'NO_PROXY': '127.0.0.1',
      },
    );
    unawaited(server.stdout.drain<void>());
    unawaited(server.stderr.drain<void>());
    for (var i = 0; ; i++) {
      try {
        await http.get(url.resolve('/health'));
        break;
      } on Exception {
        if (i > 100) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  tearDownAll(() {
    server.kill();
    directory.deleteSync(recursive: true);
  });

  tearDown(() {
    for (final dispose in disposals.reversed) {
      dispose();
    }
    disposals.clear();
  });

  /// Un appareil neuf, qui a importé [playlists].
  Future<(Catalog, SharedPreferences)> device(List<String> playlists) async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferences.resetStatic();
    final preferences = await SharedPreferences.getInstance();
    final catalog = Catalog(
      PlaylistRepository(
        directory: directory.createTempSync('device'),
        preferences: preferences,
        client: MockClient(
          (request) async => http.Response(
            '#EXTM3U\n#EXTINF:-1,Chaine ${request.url.host}\n'
            'https://${request.url.host}/live.m3u8\n'
            '#EXTINF:5400,Film ${request.url.host}\n'
            'https://${request.url.host}/film.mp4\n',
            200,
          ),
        ),
      ),
    );
    for (final playlist in playlists) {
      await catalog.importUrl(playlist);
    }
    disposals.add(catalog.dispose);
    return (catalog, preferences);
  }

  Future<void> until(bool Function() ready) async {
    for (var i = 0; !ready(); i++) {
      if (i > 200) fail('Trop long');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  const a = 'https://a.invalid/a.m3u', b = 'https://b.invalid/b.m3u?mdp=secret';

  test('du code à la télé : tout arrive, puis suit, puis s’arrête', () async {
    final (mine, phonePreferences) = await device([a, b]);
    final (its, tvPreferences) = await device([
      defaultPlaylist,
      'https://tele.invalid/t.m3u',
    ]);
    final film = mine.library.videos.last;
    await mine.toggleFavorite(mine.channels.first);
    await mine.savePosition(film, const Duration(minutes: 12));
    await its.toggleFavorite(its.channels.last);

    final phone = PhoneLink(
      catalog: mine,
      preferences: phonePreferences,
      client: http.Client(),
      server: url,
      delay: Duration.zero,
    );
    disposals.add(phone.dispose);
    final tv = TvLink(
      catalog: its,
      preferences: tvPreferences,
      client: http.Client(),
      server: url,
    );
    disposals.add(tv.dispose);
    tv.offer();
    await until(() => tv.code != null);
    final invite = parseInvite(tv.invite!)!;
    expect(invite.code, tv.code);

    // Une clé qui n'est pas celle du QR code : rien n'est envoyé.
    await expectLater(
      phone.connect((code: invite.code, key: 'x' * 43)),
      throwsA(isA<LinkException>()),
    );
    expect(phone.count, 0);
    // Un code déjà utilisé ne vaut plus rien.
    await expectLater(
      phone.connect(invite),
      throwsA(
        isA<LinkException>().having(
          (e) => e.message,
          'message',
          contains('code'),
        ),
      ),
    );
    final former = tv.code;
    await until(() => tv.code != null && tv.code != former);
    await phone.connect(parseInvite(tv.invite!)!);
    await until(() => tv.receivedAt != null);

    // La playlist du premier lancement est partie, l'autre source est restée.
    expect(
      [for (final s in its.sources) '${s.url}'],
      [a, b, 'https://tele.invalid/t.m3u'],
    );
    expect(its.channels, hasLength(3));
    expect(its.favoriteChannels().map((c) => c.name), [
      'Chaine a.invalid',
      'Chaine tele.invalid',
    ]);
    expect(its.positionOf(film), const Duration(minutes: 12));

    // Le serveur n'a rien vu de lisible.
    for (final file in Directory(
      '${directory.path}/data/sync',
    ).listSync().whereType<File>()) {
      final stored = file.readAsStringSync();
      expect(stored, isNot(contains('invalid')));
      expect(stored, isNot(contains(base64Url.encode(utf8.encode('secret')))));
    }

    // Un changement du téléphone suit, celui de la télé reste.
    await mine.toggleFavorite(mine.channels.first);
    await mine.toggleFavorite(mine.channels.last);
    await phone.send();
    tv.start();
    await until(() => its.favoriteChannels().first.name != 'Chaine a.invalid');
    expect(its.favoriteChannels().map((c) => c.name), [
      'Chaine b.invalid',
      'Chaine tele.invalid',
    ]);

    await phone.disconnect();
    tv.start();
    await until(() => !tv.isLinked);
    expect(its.sources, hasLength(3));
  });

  test('un téléphone sans adresse ne prive pas la télé de chaînes', () async {
    final (its, _) = await device([a]);
    await its.applyShared(
      const SharedData(sources: [(url: a, label: 'A', enabled: true)]),
      const SharedData(),
    );
    expect(its.sources, hasLength(1));
    expect(its.channels, hasLength(1));
    // La seule source de la télé, désactivée sur le téléphone, y reste active.
    await its.applyShared(
      const SharedData(sources: [(url: a, label: 'A', enabled: true)]),
      const SharedData(sources: [(url: a, label: 'A', enabled: false)]),
    );
    expect(its.sources.single.enabled, isTrue);
  });

  test(
    'ancien serveur ou panne : dit clairement, sans perdre le lien',
    () async {
      final (catalog, preferences) = await device([a]);
      final phone = PhoneLink(
        catalog: catalog,
        preferences: preferences,
        client: MockClient(
          (_) async => http.Response('{"error": "route inconnue"}', 404),
        ),
        server: url,
      );
      disposals.add(phone.dispose);
      await expectLater(
        phone.connect((code: '123456', key: null)),
        throwsA(
          isA<LinkException>().having(
            (e) => e.message,
            'message',
            contains('404'),
          ),
        ),
      );
      await preferences.setString(
        'link.phone',
        jsonEncode({
          'id': 'a' * 32,
          'token': 't',
          'private': 'p',
          'version': 1,
        }),
      );
      final tv = TvLink(
        catalog: catalog,
        preferences: preferences,
        client: MockClient((_) async => http.Response('panne', 502)),
        server: url,
      );
      disposals.add(tv.dispose);
      tv.start();
      await until(() => tv.error != null);
      expect(tv.isLinked, isTrue);
    },
  );

  test('adresses de QR code reconnues', () {
    final key = 'k' * 43;
    expect(
      parseInvite(
        Uri.parse('https://zappio.deloffre.fr/connexion#012345.$key'),
      ),
      (code: '012345', key: key),
    );
    expect(parseInvite(Uri.parse('zappio://connexion#012345')), (
      code: '012345',
      key: null,
    ));
    for (final other in [
      'https://ailleurs.invalid/connexion#012345',
      'https://zappio.deloffre.fr/apk#012345',
      'zappio://connexion',
      'zappio://connexion#12345',
      'zappio://connexion#012345.court',
    ]) {
      expect(parseInvite(Uri.parse(other)), isNull, reason: other);
    }
  });

  test('fusion : les changements passent, le reste ne bouge pas', () {
    expect(mergeLists(['t', 'a'], [], ['b', 'a']), ['b', 'a', 't']);
    // Retiré sur la télé, inchangé sur le téléphone : reste retiré.
    expect(mergeLists(['b'], ['a', 'b'], ['a', 'b', 'c']), ['b', 'c']);
    // Retiré sur le téléphone.
    expect(mergeLists(['a', 'b', 't'], ['a', 'b'], ['b']), ['b', 't']);
    // La télé a avancé un film que le téléphone n'a pas touché.
    expect(mergeMaps({'x': 90, 'y': 5}, {'x': 10, 'y': 5}, {'x': 10, 'z': 7}), {
      'x': 90,
      'z': 7,
    });
    // Le téléphone l'a terminé, mais la télé l'avait repris.
    expect(mergeMaps({'x': 90}, {'x': 10}, <String, int>{}), {'x': 90});
  });
}
