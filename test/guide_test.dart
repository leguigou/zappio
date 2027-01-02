import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/guide/guide.dart';
import 'package:zappio/services/guide/guide_store.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';
import 'package:zappio/services/guide/xmltv_parser.dart';

const _xmltv = '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE tv SYSTEM "xmltv.dtd">
<tv>
  <channel id="France3.fr"><display-name>France 3</display-name></channel>
  <channel id="Arte.fr"><display-name>Arte</display-name></channel>
  <channel id="TF1SeriesFilms.fr">
    <display-name>TF1 Séries-Films</display-name><icon src="x"/>
  </channel>
  <programme start="20261224200000 +0100" stop="20261224210000 +0100" channel="France3.fr">
    <title lang="fr">Journal &amp; météo</title>
    <title lang="en">News</title>
    <desc><![CDATA[Toute l'actu]]></desc>
    <credits><actor>Personne</actor></credits>
  </programme>
  <programme start="20261224210000 +0100" stop="20261224230000 +0100" channel="France3.fr">
    <title>Film</title><sub-title>Partie 1</sub-title><category>Cinéma</category>
    <star-rating><value>4/5</value></star-rating>
    <rating system="CSA"><value>-12</value><icon src="pastille.png"/></rating>
    <icon src="https://a.invalid/film.jpg"/><icon src="https://a.invalid/autre.jpg"/>
    <episode-num system="onscreen">S2</episode-num>
    <episode-num system="xmltv_ns">13.73.</episode-num>
  </programme>
  <programme start="20261224190000 +0000" stop="20261224210000 +0000" channel="Arte.fr">
    <title>Concert</title>
  </programme>
  <programme start="20261224190000 +0000" stop="20261224210000 +0000" channel="TF1SeriesFilms.fr">
    <title>Série</title>
  </programme>
  <programme start="20261224190000 +0000" stop="faux" channel="Arte.fr"><title>Sans fin</title></programme>
  <programme start="20261224190000 +0000" stop="20261224210000 +0000" channel="Arte.fr"><title/></programme>
</tv>
''';

/// Le guide complet : alphabétique, avec des chaînes aux noms voisins.
String _full(String concert) =>
    '''
<tv>
  <channel id="Arte.be"><display-name>Arte</display-name></channel>
  <channel id="Arte.fr"><display-name>Arte</display-name></channel>
  <channel id="Autre.fr"><display-name>Autre</display-name></channel>
  <channel id="France3.fr"><display-name>France 3</display-name></channel>
  <channel id="M64K.fr"><display-name>M6 4K</display-name></channel>
  <channel id="M6.fr"><display-name>M6</display-name></channel>
  <channel id="Mezzo.fr"><display-name>Mezzo</display-name></channel>
  ${[('Arte.be', 'Belge'), ('Arte.fr', concert), ('Autre.fr', 'Autre émission'), ('France3.fr', 'Journal'), ('M6.fr', 'Magazine'), ('Mezzo.fr', 'Opéra')].map((p) => '<programme start="20261224190000 +0000" stop="20261225210000 +0000" channel="${p.$1}"><title>${p.$2}</title></programme>').join('\n')}
</tv>
''';

Channel _channel(String name, [String id = '']) => Channel(
  name: name,
  tvgId: id,
  sources: [
    StreamSource(name: name, url: Uri.parse('https://a.invalid/$name')),
  ],
);

void main() {
  test('dates XMLTV', () {
    final expected = DateTime.utc(2026, 12, 24, 19, 50);
    expect(parseXmltvDate('20261224205000 +0100'), expected);
    expect(parseXmltvDate('20261224142000 -0530'), expected);
    expect(parseXmltvDate('202612241950'), expected);
    expect(parseXmltvDate('demain'), isNull);
    expect(parseXmltvDate(null), isNull);
  });

  test('saison, épisode et âge conseillé', () {
    expect(parseEpisode('13.73.'), (14, 74));
    expect(parseEpisode('0.2/10.0/1'), (1, 3));
    expect(parseEpisode('.4.'), (null, 5));
    expect(parseEpisode(null), (null, null));
    expect(parseMinimumAge('-16'), 16);
    expect(parseMinimumAge('-0'), isNull);
    expect(parseMinimumAge('Tout public'), isNull);
    expect(parseMinimumAge(null), isNull);
  });

  group('guide', () {
    late Directory directory;
    late http.Response Function() answer;
    late DateTime now;
    late Guide guide;
    var downloads = 0;
    var wifi = false;
    final urls = <Uri>[];

    Future<Guide> newGuide() async => Guide(
      path: '${directory.path}/guide.db',
      preferences: await SharedPreferences.getInstance(),
      client: MockClient((request) async {
        downloads++;
        urls.add(request.url);
        return answer();
      }),
      device: () async => (wifi: wifi, network: '', freeBytes: 0),
      now: () => now,
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      directory = Directory.systemTemp.createTempSync('zappio');
      downloads = 0;
      wifi = false;
      urls.clear();
      now = DateTime.utc(2026, 12, 24, 19, 30);
      answer = () => http.Response.bytes(gzip.encode(utf8.encode(_xmltv)), 200);
      guide = await newGuide();
    });

    tearDown(() {
      guide.dispose();
      directory.deleteSync(recursive: true);
    });

    test('émission en cours et suivantes', () async {
      guide.start();
      await guide.refresh();
      final france3 = _channel('France 3', 'France3.fr@National');
      final current = guide.current(france3)!;
      expect(current.title, 'Journal & météo');
      expect(current.description, "Toute l'actu");
      expect(current.progressAt(now), 0.5);
      final [_, film] = guide.upcoming(france3);
      expect(
        (film.image, film.minimumAge, film.season, film.episode),
        ('https://a.invalid/film.jpg', 12, 14, 74),
      );
      expect((current.image, current.minimumAge), (null, null));
      expect(guide.end, film.stop);
      expect(guide.upcoming(france3, limit: 1), hasLength(1));
      expect(guide.upcoming(france3, from: film.start), hasLength(1));
      expect(
        (film.title, film.subtitle, film.category),
        ('Film', 'Partie 1', 'Cinéma'),
      );
    });

    test('reconnaît la chaîne sans confondre régions ni pays', () async {
      guide.start();
      await guide.refresh();
      String? title(String name, [String id = '']) =>
          guide.current(_channel(name, id))?.title;
      expect(title('TF1 Series Films', 'x.fr@SD'), 'Série');
      expect(title('FR | TF1 SERIES FILMS'), 'Série');
      expect(title('arte (France)', 'arte.fr@SD'), 'Concert');
      expect(title('Arte (Germany)', 'arte.de@SD'), isNull);
      expect(title('France 3 Lorraine', 'France3.fr@Lorraine'), isNull);
      expect(title('FR3', 'france3.fr'), 'Journal & météo');
      expect(title('Inconnue'), isNull);
    });

    test('liste les chaînes connues dans l’ordre du guide', () async {
      guide.start();
      await guide.refresh();
      final channels = [
        _channel('Arte'),
        _channel('Autre'),
        _channel('France 3'),
      ];
      expect(guide.covered(channels).map((c) => c.name), ['France 3', 'Arte']);
    });

    test('garde le guide au redémarrage, sans le retélécharger', () async {
      guide.start();
      await guide.refresh();
      expect(downloads, 1);
      guide.dispose();
      guide = await newGuide();
      guide.start();
      expect(guide.current(_channel('Arte'))?.title, 'Concert');
      await pumpEventQueue();
      expect(downloads, 1);

      guide.dispose();
      now = now.add(const Duration(days: 1));
      guide = await newGuide();
      guide.start();
      await guide.refresh();
      expect(downloads, 2);
    });

    test('un téléchargement raté garde l’ancien guide', () async {
      guide.start();
      await guide.refresh();
      for (final bad in [
        http.Response('', 500),
        http.Response('<html>panne', 200),
        http.Response('<tv></tv>', 200),
      ]) {
        answer = () => bad;
        await expectLater(guide.refresh(), throwsA(isA<PlaylistException>()));
      }
      expect(guide.current(_channel('Arte'))?.title, 'Concert');
    });

    group('en Wi-Fi', () {
      final channels = [
        for (final name in ['Mezzo', 'M6', 'Arte', 'France 3']) _channel(name),
      ];
      List<String?> titles() => [
        for (final c in channels) guide.current(c)?.title,
      ];

      setUp(() {
        wifi = true;
        answer = () => http.Response.bytes(utf8.encode(_full('Concert')), 200);
        guide.follow(channels);
      });

      test('prend le guide complet, la TNT en premier', () async {
        guide.start();
        await guide.refresh();
        expect(urls, [Guide.fullSource]);
        expect(guide.isFull, isTrue);
        expect(titles(), ['Opéra', 'Magazine', 'Concert', 'Journal']);
        expect(guide.covered(channels).map((c) => c.name), [
          'France 3',
          'M6',
          'Arte',
          'Mezzo',
        ]);
        // Ni les chaînes absentes de la liste, ni un nouveau téléchargement.
        expect(guide.current(_channel('Autre')), isNull);
        expect(downloads, 1);
      });

      test('une chaîne ajoutée complète le guide', () async {
        guide.start();
        await guide.refresh();
        now = now.add(const Duration(hours: 1));
        guide
          ..stop()
          ..follow([...channels, _channel('Autre')])
          ..start();
        await guide.refresh();
        expect(downloads, 2);
        expect(guide.current(_channel('Autre'))?.title, 'Autre émission');
      });

      test(
        'sans Wi-Fi ensuite, la TNT se met à jour sans rien perdre',
        () async {
          guide.start();
          await guide.refresh();
          wifi = false;
          answer = () => http.Response.bytes(utf8.encode(_xmltv), 200);
          await guide.refresh();
          expect(urls.last, Guide.source);
          expect(titles(), ['Opéra', 'Magazine', 'Concert', 'Journal & météo']);
          expect(guide.upcoming(channels.last), hasLength(2));
        },
      );

      test('en panne, laisse la place à celui de la TNT', () async {
        answer = () => urls.last == Guide.fullSource
            ? http.Response('', 404)
            : http.Response.bytes(utf8.encode(_xmltv), 200);
        guide.start();
        await guide.refresh();
        expect(urls, [Guide.fullSource, Guide.source]);
        expect(guide.isFull, isFalse);
        expect(guide.current(_channel('Arte'))?.title, 'Concert');
        await guide.refresh();
        expect(urls.last, Guide.source);
        expect(urls, hasLength(3));
      });
    });
  });

  test('un caractère coupé entre deux morceaux est bien lu', () {
    final directory = Directory.systemTemp.createTempSync('zappio');
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = GuideStore('${directory.path}/guide.db');
    addTearDown(store.close);
    final long = 'é&amp;' * 20000;
    for (final shift in ['', ' ', '  ', '   ']) {
      store.replaceWith(utf8.encode(_full('$shift$long')));
      final now = DateTime.utc(2026, 12, 24, 20);
      expect(store.airing(now)['Arte.fr']!.title, 'é&' * 20000);
    }
  });

  test('recherche : accents, débuts de mots, sous-titres, à venir', () {
    final directory = Directory.systemTemp.createTempSync('zappio');
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = GuideStore('${directory.path}/guide.db');
    addTearDown(store.close);
    String at(int hour, String title, [String subtitle = '']) =>
        '<programme start="20261224${hour}0000 +0000" '
        'stop="20261224${hour + 1}0000 +0000" channel="A">'
        '<title>$title</title><sub-title>$subtitle</sub-title></programme>';
    final guide =
        '<tv><channel id="A"><display-name>A</display-name></channel>'
        '${at(18, 'Météo passée')}${at(20, 'Météo')}'
        '${at(21, 'Football', 'PSG / OM')}${at(22, 'L’été "indien"')}</tv>';
    store.replaceWith(utf8.encode(guide));
    // Un second import ne laisse pas de doublon.
    store.replaceWith(utf8.encode(guide));
    List<String> find(String query) => [
      for (final (_, p) in store.search(query, DateTime.utc(2026, 12, 24, 20)))
        p.title,
    ];
    expect(find('meteo'), ['Météo']);
    expect(find('MÉT'), ['Météo']);
    expect(find('om psg'), ['Football']);
    expect(find('ete indien'), ['L’été "indien"']);
    expect(find('"* - ( OR'), isEmpty);
    expect(find("l'"), ['L’été "indien"']);
    expect(find('?'), isEmpty);
  });

  test('une base illisible est refaite', () {
    final directory = Directory.systemTemp.createTempSync('zappio');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/guide.db';
    File(path).writeAsStringSync('ceci n’est pas une base' * 100);
    final store = GuideStore(path);
    addTearDown(store.close);
    expect(store.replaceWith(utf8.encode(_xmltv)), 4);
  });
}
