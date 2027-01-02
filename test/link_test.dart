import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/services/catalog/catalog.dart';
import 'package:zappio/services/sync/device_link.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';
import 'package:zappio/services/sync/shared_data.dart';
import 'package:zappio/services/sync/sync_journal.dart';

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

    // Ce qui est fait sur la télé revient, sauf ses sources.
    for (var i = 0; mine.positionOf(film)?.inMinutes != 40; i++) {
      if (i > 50) fail('La position n’est pas revenue');
      await its.savePosition(film, const Duration(minutes: 40));
      tv.start();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await phone.send();
    }
    expect([for (final s in mine.sources) '${s.url}'], [a, b]);
    // Le favori de la télé, dont le téléphone n'a pas la source, l'attend.
    expect(mine.shared.favorites, contains('https://tele.invalid/live.m3u8'));

    // Retiré sur la télé, puis sur le téléphone : ne revient pas.
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        tv.start();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await phone.send();
      }
    }

    await its.toggleFavorite(its.favoriteChannels().first);
    await settle();
    expect(mine.favoriteChannels(), isEmpty);
    await mine.toggleFavorite(mine.channels.first);
    await settle();
    // Dans l'ordre du téléphone.
    expect(its.favoriteChannels().map((c) => c.name), [
      'Chaine tele.invalid',
      'Chaine a.invalid',
    ]);
    await mine.toggleFavorite(mine.channels.first);
    await its.savePosition(film, const Duration(minutes: 50));
    await settle();
    expect(its.favoriteChannels().map((c) => c.name), ['Chaine tele.invalid']);
    expect(mine.favoriteChannels(), isEmpty);
    expect(mine.positionOf(film), const Duration(minutes: 50));
    // Terminé sur la télé.
    await its.savePosition(film, null);
    await its.addWatched(film);
    await settle();
    expect(mine.positionOf(film), isNull);
    expect(mine.isWatched(film), isTrue);

    // Plus rien à dire : les échanges s'arrêtent là.
    final stored = Directory('${directory.path}/data/sync')
        .listSync()
        .whereType<File>()
        .map((file) => jsonDecode(file.readAsStringSync()) as Map)
        .firstWhere((link) => link['backData'] != null);
    await settle();
    final after = Directory('${directory.path}/data/sync')
        .listSync()
        .whereType<File>()
        .map((file) => jsonDecode(file.readAsStringSync()) as Map)
        .firstWhere((link) => link['backData'] != null);
    expect(after['version'], stored['version']);
    expect(after['back'], stored['back']);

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

  test('lien d’avant les retours : rien ne recule ni ne se perd', () async {
    final (mine, phonePreferences) = await device([a]);
    final (its, tvPreferences) = await device([a]);
    final film = mine.library.videos.first;
    await mine.toggleFavorite(mine.channels.first);
    await mine.savePosition(film, const Duration(minutes: 10));
    var phone = PhoneLink(
      catalog: mine,
      preferences: phonePreferences,
      client: http.Client(),
      server: url,
    );
    var tv = TvLink(
      catalog: its,
      preferences: tvPreferences,
      client: http.Client(),
      server: url,
    )..offer();
    await until(() => tv.code != null);
    await phone.connect(parseInvite(tv.invite!)!);
    await until(() => tv.receivedAt != null);
    phone.dispose();
    tv.dispose();

    // Ce qu'une version 0.10 aurait gardé.
    final state = jsonDecode(tvPreferences.getString('link.phone')!) as Map
      ..remove('journal')
      ..remove('phone')
      ..remove('sent');
    await tvPreferences.setString('link.phone', jsonEncode(state));
    final links = jsonDecode(phonePreferences.getString('link.tvs')!) as List;
    (links.single as Map)
      ..remove('private')
      ..remove('reply')
      ..remove('back');
    await phonePreferences.setString('link.tvs', jsonEncode(links));
    await phonePreferences.remove('link.journal');
    // La télé a avancé le film, et le téléphone a retiré son favori.
    await its.savePosition(film, const Duration(minutes: 33));
    await mine.toggleFavorite(mine.channels.first);

    phone = PhoneLink(
      catalog: mine,
      preferences: phonePreferences,
      client: http.Client(),
      server: url,
    );
    disposals.add(phone.dispose);
    tv = TvLink(
      catalog: its,
      preferences: tvPreferences,
      client: http.Client(),
      server: url,
    );
    disposals.add(tv.dispose);
    for (var i = 0; i < 4; i++) {
      await phone.send();
      tv.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    for (final catalog in [mine, its]) {
      expect(catalog.positionOf(film), const Duration(minutes: 33));
      expect(catalog.favoriteChannels(), isEmpty);
    }
  });

  test('serveur pas encore à jour : la télé ne perd pas son lien', () async {
    final (mine, phonePreferences) = await device([a]);
    final (its, tvPreferences) = await device([a]);
    // L'ancien serveur : il refuse la télé qui envoie et le téléphone qui lit.
    final asked = <String>[];
    String? sent;
    late String key;
    final old = MockClient((request) async {
      final role = request.headers['X-Sync-Token'];
      asked.add('$role ${request.method} ${request.url.pathSegments.last}');
      final body = request.body.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(request.body) as Map<String, dynamic>;
      http.Response reply(Object json) => http.Response(jsonEncode(json), 200);
      switch (request.url.pathSegments.last) {
        case 'start':
          key = body['key'] as String;
          return reply({
            'id': 'lien',
            'code': '123456',
            'token': 'tele',
            'expiresIn': 600,
          });
        case 'claim':
          return reply({'id': 'lien', 'token': 'telephone', 'key': key});
      }
      if (request.method == 'POST' && role == 'telephone') {
        sent = body['data'] as String;
        return reply({'version': 1});
      }
      if (request.method == 'GET' && role == 'tele') {
        return sent == null
            ? http.Response('{"version": 0}', 202)
            : reply({'version': 1, 'data': sent});
      }
      return http.Response('{"error": "lien rompu"}', 404);
    });
    final tv = TvLink(catalog: its, preferences: tvPreferences, client: old);
    disposals.add(tv.dispose);
    final phone = PhoneLink(
      catalog: mine,
      preferences: phonePreferences,
      client: old,
    );
    disposals.add(phone.dispose);
    tv.offer();
    await until(() => tv.code != null);
    await phone.connect(parseInvite(tv.invite!)!);
    tv.start();
    await until(() => tv.receivedAt != null);
    await its.toggleFavorite(its.channels.first);
    tv.start();
    await phone.send();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(tv.isLinked, isTrue);
    expect(tv.error, isNull);
    expect(phone.count, 1);
    expect(asked, isNot(contains('tele POST lien')));
    expect(asked, isNot(contains('telephone GET lien')));
  });

  group('journal', () {
    Set<String> same(String key) => {key};
    DateTime at(int minute) => DateTime(2026, 1, 1, 12, minute);
    SyncJournal copy(SyncJournal journal) => SyncJournal.fromJson(
      jsonDecode(jsonEncode(journal.toJson())) as Map<String, dynamic>,
    );

    test('le dernier choix l’emporte, dans tous les ordres', () {
      final phone = SyncJournal()
        ..record(
          const SharedData(favorites: ['x', 'y'], positions: {'film': 10}),
          same,
          at: at(0),
        );
      final tv = copy(phone)
        ..record(
          const SharedData(favorites: ['y'], positions: {'film': 20}),
          same,
          at: at(1),
        );
      phone.record(
        const SharedData(favorites: ['x', 'y', 'z'], positions: {'film': 30}),
        same,
        at: at(2),
      );
      final a = copy(phone)..merge(tv), b = copy(tv)..merge(phone);
      for (final merged in [a, b]) {
        final data = merged.applyTo(const SharedData(), same);
        expect(data.favorites.toSet(), {'y', 'z'});
        expect(data.positions, {'film': 30});
      }
      // Un ancien envoi relu ne change plus rien.
      expect(a.merge(tv), isFalse);
    });

    test('une horloge en retard ne fait pas perdre un choix', () {
      final phone = SyncJournal()
        ..record(const SharedData(favorites: ['x']), same, at: at(30));
      final tv = copy(phone)..record(const SharedData(), same, at: at(0));
      expect(phone.merge(tv), isTrue);
      expect(phone.applyTo(const SharedData(), same).favorites, isEmpty);
    });

    test('une chaîne nommée autrement ici n’est ni retirée ni ajoutée', () {
      final phone = SyncJournal()
        ..record(
          const SharedData(
            favorites: ['M6.fr'],
            groups: {
              'A': ['M6.fr'],
            },
          ),
          same,
          at: at(0),
        );
      final sent = jsonEncode(phone.toJson());
      Set<String> renamed(String key) => {key, if (key == 'M6.fr') 'groupe'};
      const here = SharedData(
        favorites: ['groupe'],
        groups: {
          'A': ['groupe'],
        },
      );
      var tv = copy(phone)..record(here, renamed, at: at(1));
      expect(jsonEncode(tv.toJson()), sent);
      expect(tv.applyTo(here, renamed).favorites, ['groupe']);
      expect(tv.applyTo(here, renamed).groups, {
        'A': ['groupe'],
      });
      // Même quand la source qui l'expliquait a disparu.
      tv = SyncJournal.fromJson(tv.toJson(withNames: true))
        ..record(here, same, at: at(2));
      expect(jsonEncode(tv.toJson()), sent);
      // Retirée ici, puis remise : le téléphone reconnaît la sienne.
      tv.record(const SharedData(), renamed, at: at(3));
      expect(phone.merge(tv), isTrue);
      expect(phone.applyTo(const SharedData(), same).favorites, isEmpty);
      tv.record(here, renamed, at: at(4));
      expect(phone.merge(tv), isTrue);
      final back = phone.applyTo(const SharedData(), same);
      expect(back.favorites, ['M6.fr']);
      expect(back.groups, {
        'A': ['M6.fr'],
      });
    });

    test('un vieux retrait est oublié', () {
      final journal = SyncJournal()
        ..record(const SharedData(watched: ['x']), same, at: at(0))
        ..record(const SharedData(), same, at: at(1));
      expect(journal.toJson(), hasLength(1));
      journal.record(const SharedData(), same, at: DateTime(2026, 9));
      expect(journal.toJson(), isEmpty);
    });
  });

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
