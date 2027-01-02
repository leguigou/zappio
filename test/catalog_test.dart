import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/services/catalog/catalog.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';

const _playlist = '''
#EXTM3U
#EXTINF:-1 tvg-id="Tele.fr@SD" group-title="News",Télé Infos
https://example.invalid/1
#EXTINF:-1 tvg-id="Kids.fr@SD" group-title="Kids;News",Junior
https://example.invalid/2
#EXTINF:-1 tvg-id="Sport.uk@SD" group-title="Sports",Sport TV
https://example.invalid/3
''';

void main() {
  late Directory directory;
  late http.Response Function() answer;
  var requests = 0;
  var now = DateTime(2026, 12, 25, 20);

  Future<Catalog> newCatalog() async => Catalog(
    PlaylistRepository(
      directory: directory,
      preferences: await SharedPreferences.getInstance(),
      now: () => now,
      client: MockClient((_) async {
        requests++;
        return answer();
      }),
    ),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests = 0;
    now = DateTime(2026, 12, 25, 20);
    directory = Directory.systemTemp.createTempSync('zappio');
    answer = () => http.Response.bytes(utf8.encode(_playlist), 200);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  List<String> names(Catalog c) => [for (final v in c.visible) v.name];

  test('recherche sans accents et cumule les filtres', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('example.invalid/list.m3u');
    expect(names(catalog), ['Télé Infos', 'Junior', 'Sport TV']);

    catalog.search('infos TELE');
    expect(names(catalog), ['Télé Infos']);

    catalog
      ..clearFilters()
      ..selectCountry('fr')
      ..selectCategory('Kids');
    expect(names(catalog), ['Junior']);
    expect(catalog.countries.map((c) => (c.label, c.count)), [
      ('France', 2),
      ('Royaume-Uni', 1),
    ]);
    expect(catalog.categories.map((c) => (c.label, c.count)), [
      ('Enfants', 1),
      ('Infos', 2),
      ('Sport', 1),
    ]);
  });

  test('retrouve playlist et favoris au redémarrage, sans réseau', () async {
    final first = await newCatalog();
    await first.importUrl('https://example.invalid/list.m3u');
    await first.toggleFavorite(first.visible.last);

    answer = () => throw const SocketException('hors ligne');
    final second = await newCatalog();
    await second.restore();
    expect(second.visible, hasLength(3));
    expect([for (final c in second.favorites()) c.name], ['Sport TV']);
  });

  test('actualise la playlist une fois par jour, en arrière-plan', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    catalog.selectCountry('fr');
    await catalog.refreshIfOld();
    expect(requests, 1);

    // Le site est en panne : l'ancienne liste reste, sans insister.
    now = now.add(const Duration(days: 1));
    answer = () => http.Response('', 503);
    await catalog.refreshIfOld();
    await catalog.refreshIfOld();
    expect(requests, 2);
    expect(names(catalog), ['Télé Infos', 'Junior']);

    now = now.add(const Duration(minutes: 20));
    answer = () => http.Response.bytes(
      utf8.encode(_playlist.replaceAll('Junior', 'Junior 2')),
      200,
    );
    await catalog.refreshIfOld();
    expect(names(catalog), ['Télé Infos', 'Junior 2']);
    expect(catalog.sources.single.updatedAt, now);
    expect(catalog.loading, isFalse);

    final next = await newCatalog();
    await next.restore();
    await next.refreshIfOld();
    expect(names(next), contains('Junior 2'));
    expect(requests, 3);
  });

  test('réunit les sources, une seule fois chaque chaîne', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    await catalog.toggleFavorite(catalog.visible.first);
    await catalog.importFile(
      'perso.m3u',
      utf8.encode(
        '#EXTM3U\n#EXTINF:-1 tvg-id="Tele.fr@SD",Télé Infos\n'
        'https://perso.invalid/1\n'
        '#EXTINF:-1,Perso\nhttps://perso.invalid/2\n',
      ),
    );
    List<String> hosts() => [
      for (final s in catalog.favorites().single.sources) s.url.host,
    ];
    expect(names(catalog), ['Télé Infos', 'Junior', 'Sport TV', 'Perso']);
    expect(catalog.sources.map((s) => s.count), [3, 2]);
    expect(hosts(), ['example.invalid', 'perso.invalid']);

    // L'ordre des sources décide, et survit au redémarrage.
    await catalog.preferSource(catalog.sources.last);
    expect(hosts(), ['perso.invalid', 'example.invalid']);
    final restarted = await newCatalog();
    await restarted.restore();
    expect(names(restarted), names(catalog));

    // On peut n'en voir qu'une ; une chaîne commune est dans les deux.
    catalog.search('sport');
    catalog.showSource(catalog.sources.first);
    expect(names(catalog), ['Télé Infos', 'Perso']);
    expect(catalog.hasFilters, isTrue);
    catalog.selectOrigin('${catalog.sources.last.id}');
    expect(names(catalog), ['Télé Infos', 'Junior', 'Sport TV']);
    catalog.showSource(catalog.sources.first);

    // Désactivée ou supprimée, elle disparaît ; jamais la dernière.
    await catalog.enableSource(catalog.sources.first, false);
    expect(hosts(), ['example.invalid']);
    expect(catalog.hasFilters, isFalse);
    await expectLater(
      catalog.removeSource(catalog.sources.last),
      throwsA(isA<PlaylistException>()),
    );
    expect(catalog.visible, hasLength(3));
    await catalog.removeSource(catalog.sources.first);
    expect(catalog.sources.single.label, 'example.invalid');
    expect(Directory('${directory.path}/sources').listSync(), hasLength(1));
  });

  test('une source en panne garde sa copie, les autres avancent', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    answer = () =>
        http.Response('#EXTM3U\n#EXTINF:-1,B\nhttp://b.invalid/', 200);
    await catalog.importUrl('https://example.invalid/b.m3u');
    expect(catalog.sources.last.label, 'example.invalid · b.m3u');
    // La même adresse actualise, sans doublon.
    await catalog.importUrl('https://example.invalid/b.m3u');
    expect(catalog.sources, hasLength(2));

    var first = true;
    answer = () {
      if (first) {
        first = false;
        return http.Response('', 503);
      }
      return http.Response('#EXTM3U\n#EXTINF:-1,C\nhttp://c.invalid/', 200);
    };
    await expectLater(
      catalog.refresh(),
      throwsA(
        isA<PlaylistException>().having(
          (e) => e.message,
          'message',
          contains('code 503'),
        ),
      ),
    );
    expect(names(catalog), ['Télé Infos', 'Junior', 'Sport TV', 'C']);
    expect(catalog.isUnreachable(catalog.sources.first), isTrue);
    expect(catalog.isUnreachable(catalog.sources.last), isFalse);
    expect(catalog.loading, isFalse);
  });

  test('la playlist de la 0.5 devient la première source', () async {
    File('${directory.path}/playlist.m3u').writeAsStringSync(_playlist);
    SharedPreferences.setMockInitialValues({
      'playlist.label': 'iptv-org.github.io',
      'playlist.url': defaultPlaylist,
      'playlist.date': now.millisecondsSinceEpoch,
      'favorites': ['Sport.uk@SD'],
    });
    final catalog = await newCatalog();
    await catalog.restore();
    expect(catalog.visible, hasLength(3));
    expect('${catalog.sources.single.url}', defaultPlaylist);
    expect(catalog.sources.single.updatedAt, now);
    expect(catalog.favorites().single.name, 'Sport TV');
    expect(requests, 0);

    final next = await newCatalog();
    await next.restore();
    expect(next.visible, hasLength(3));
  });

  test('range, ordonne et retire les favoris', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    final [info, kids, sport] = catalog.visible;
    for (final channel in [info, kids, sport]) {
      await catalog.toggleFavorite(channel);
    }
    await catalog.moveFavorite(sport, before: info);
    await catalog.createGroup('Famille');
    await catalog.toggleInGroup('Famille', kids);
    await catalog.toggleInGroup('Famille', info);

    final restarted = await newCatalog();
    await restarted.restore();
    expect(restarted.favorites(), hasLength(3));
    expect(restarted.favorites().first.name, 'Sport TV');
    expect(
      [for (final c in restarted.favorites(group: 'Famille')) c.name],
      ['Télé Infos', 'Junior'],
    );

    // Un favori retiré puis remis ne revient pas dans ses anciens groupes.
    await catalog.toggleFavorite(kids);
    await catalog.toggleFavorite(kids);
    expect(catalog.isInGroup('Famille', kids), isFalse);
  });

  test('un fichier renommé est remplacé, pas ajouté en double', () async {
    final catalog = await newCatalog();
    final bytes = utf8.encode('#EXTM3U\n#EXTINF:-1,Une\nhttps://a.invalid/1');
    await catalog.importFile('liste.m3u', bytes);
    await catalog.renameSource(catalog.sources.single, 'Ma liste');
    await catalog.importFile('liste.m3u', bytes);
    expect(catalog.sources.single.label, 'Ma liste');
  });

  test('un favori d’avant le regroupement est conservé', () async {
    SharedPreferences.setMockInitialValues({
      'favorites': ['M6.fr@HD', 'M6.fr@SD', 'Absente.fr'],
      'favorites.groups': '{"Actu":["M6.fr@HD"]}',
    });
    answer = () => http.Response(
      '#EXTINF:-1 tvg-id="M6.fr@SD",M6 SD\nhttp://a.invalid/1\n'
      '#EXTINF:-1 tvg-id="M6.fr@HD",M6 HD\nhttp://a.invalid/2\n',
      200,
    );
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    expect(catalog.favorites().single.name, 'M6');
    expect(catalog.favorites(group: 'Actu').single.name, 'M6');
    catalog.search('m6 hd');
    expect(names(catalog), ['M6']);
  });

  test('récents : le dernier en tête, sans doublon', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    final [info, kids, _] = catalog.visible;
    await catalog.addRecent(info);
    await catalog.addRecent(kids);
    await catalog.addRecent(info);
    expect(catalog.recents, [info, kids]);
  });

  test('sépare les vidéos des chaînes et suit leur avancement', () async {
    answer = () => http.Response.bytes(
      utf8.encode('''
#EXTM3U
#EXTINF:-1 tvg-id="Tele.fr" ,Télé
https://example.invalid/1.m3u8
#EXTINF:-1 tvg-id="Boucle.fr",Boucle
https://example.invalid/boucle.mp4
#EXTINF:600 group-title="Films",Télé
https://example.invalid/film.mp4
#EXTINF:-1 type="video" group-title="Films",Clip
https://example.invalid/clip.m3u8
#EXTINF:-1 type="live",Webcam
https://example.invalid/webcam.mp4
#EXTINF:-1,Mystère
https://example.invalid/mystere.m3u8
'''),
      200,
    );
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    List<String> videos(Catalog c) => [
      for (final v in c.library.videos) v.name,
    ];
    expect(names(catalog), ['Télé', 'Boucle', 'Webcam', 'Mystère']);
    expect(videos(catalog), ['Télé', 'Clip']);
    expect(catalog.sources.single.count, 4);
    expect(catalog.sources.single.videos, 2);

    final [film, clip] = catalog.library.videos;
    expect(catalog.durationOf(film), const Duration(minutes: 10));
    await catalog.savePosition(film, const Duration(minutes: 5));
    expect(catalog.progressOf(film), 0.5);
    await catalog.addRecent(film);
    expect(catalog.recents, isEmpty);
    await catalog.savePosition(clip, const Duration(minutes: 1));
    expect(catalog.inProgress, [clip, film]);
    await catalog.savePosition(clip, null);
    await catalog.addWatched(clip);

    // La lecture révèle une vidéo ; une chaîne identifiée reste une chaîne.
    await catalog.saveDuration(
      catalog.visible.last,
      const Duration(minutes: 3),
    );
    await catalog.saveDuration(
      catalog.visible.first,
      const Duration(minutes: 3),
    );
    expect(names(catalog), ['Télé', 'Boucle', 'Webcam']);
    expect(videos(catalog), ['Télé', 'Clip', 'Mystère']);

    final restarted = await newCatalog();
    await restarted.restore();
    expect(videos(restarted), ['Télé', 'Clip', 'Mystère']);
    expect(restarted.inProgress.single.name, 'Télé');
    expect(restarted.isWatched(restarted.library.videos[1]), isTrue);
  });

  test('un import raté garde la playlist précédente', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');

    for (final bad in [
      () => http.Response('absent', 404),
      () => http.Response('<html></html>', 200),
      () => throw const SocketException('hors ligne'),
    ]) {
      answer = bad;
      await expectLater(
        catalog.importUrl('https://example.invalid/autre.m3u'),
        throwsA(isA<PlaylistException>()),
      );
      expect(catalog.loading, isFalse);
      expect(catalog.visible, hasLength(3));
    }
    final restarted = await newCatalog();
    await restarted.restore();
    expect(restarted.visible, hasLength(3));
  });

  test('l’actualisation garde les filtres', () async {
    final catalog = await newCatalog();
    await catalog.importUrl('https://example.invalid/list.m3u');
    catalog.selectCountry('fr');
    await catalog.refresh();
    expect(names(catalog), ['Télé Infos', 'Junior']);
  });

  test('refuse les adresses inutilisables', () {
    for (final bad in ['', 'bonjour', 'ftp://a.fr/x', 'file:///etc/passwd']) {
      expect(() => parseUserUrl(bad), throwsA(isA<PlaylistException>()));
    }
    expect(parseUserUrl(' a.fr/x.m3u ').toString(), 'https://a.fr/x.m3u');
  });
}
