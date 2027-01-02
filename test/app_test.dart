import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PictureRecorder;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vlc_player_platform_interface/flutter_vlc_player_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/app.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/screens/settings/settings_screen.dart';
import 'package:zappio/services/availability.dart';
import 'package:zappio/services/catalog/catalog.dart';
import 'package:zappio/services/sync/device_link.dart';
import 'package:zappio/services/player/diagnostics.dart';
import 'package:zappio/services/guide/guide.dart';
import 'package:zappio/services/guide/guide_store.dart';
import 'package:zappio/services/player/player_session.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';
import 'package:zappio/services/updates.dart';
import 'package:zappio/widgets/logo_image.dart';
import 'package:zappio/widgets/video_widgets.dart';
import 'package:zappio/widgets/brand.dart';
import 'package:zappio/widgets/volume_cone.dart';

import 'fake_vlc.dart';

const _playlist = '''
#EXTM3U
#EXTINF:-1 tvg-id="A.fr@SD" group-title="News",Info TV [Geo-blocked]
https://example.invalid/info.m3u8
#EXTINF:-1 tvg-id="B.de@SD" group-title="Sports",Sport TV
#EXTVLCOPT:http-user-agent=Agent/1.0
#EXTVLCOPT:http-referrer=https://ref.invalid/
https://example.invalid/sport.m3u8
''';

const _videos = '''
#EXTM3U
#EXTINF:5400 group-title="Films",Plage
https://example.invalid/plage.mp4
#EXTINF:-1 group-title="Séries",Lune S01E02 - La suite
https://example.invalid/2.mkv
#EXTINF:-1 group-title="Séries",Lune S01E01
https://example.invalid/1.mkv
''';

void main() {
  // Une seule instance : le plugin mémorise la première qu'il rencontre.
  final vlc = FakeVlc();
  VlcPlayerPlatform.instance = vlc;

  late Catalog catalog;
  late Guide guide;
  late Updates updates;
  late Availability availability;
  var statusCode = 200;
  final tested = <String>[];
  var latest = '';
  var offline = false;
  final requested = <String>[];

  setUp(() async {
    vlc.opened.clear();
    vlc.commands.clear();
    vlc.disposed.clear();
    vlc.volumes.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
    final directory = Directory.systemTemp.createTempSync('zappio');
    addTearDown(() => directory.deleteSync(recursive: true));
    guide = Guide(
      path: '${directory.path}/guide.db',
      preferences: await SharedPreferences.getInstance(),
      client: MockClient((_) async => http.Response('', 404)),
      now: () => DateTime(2026, 12, 24, 20, 30),
    );
    addTearDown(guide.dispose);
    latest = '';
    offline = false;
    requested.clear();
    journal.clear();
    updates = Updates(
      directory: Directory('${directory.path}/updates'),
      installedCode: 5,
      installedName: '0.5.0',
      client: MockClient(
        (_) async => http.Response(latest, latest.isEmpty ? 404 : 200),
      ),
    );
    addTearDown(updates.dispose);
    statusCode = 200;
    tested.clear();
    availability = Availability(
      preferences: await SharedPreferences.getInstance(),
      client: MockClient((request) async {
        tested.add(request.url.pathSegments.last);
        return http.Response('#EXTM3U\n#EXTINF:2,\na.ts', statusCode);
      }),
      device: () async => (wifi: true, network: 'Wi-Fi', freeBytes: 0),
    );
    addTearDown(availability.dispose);
    catalog = Catalog(
      PlaylistRepository(
        directory: directory,
        preferences: await SharedPreferences.getInstance(),
        client: MockClient((request) async {
          requested.add('${request.url}');
          return offline
              ? http.Response('', 503)
              : http.Response.bytes(utf8.encode(_playlist), 200);
        }),
      ),
    );
  });

  /// `pumpAndSettle` n'aboutit pas tant qu'un indicateur d'attente tourne.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// L'écriture sur disque et l'analyse se font hors de l'horloge simulée.
  Future<void> waitUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !(done() && !catalog.loading); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  /// Ouvre l'application avec la playlist déjà importée.
  Future<void> start(WidgetTester tester, {PhoneLink? link}) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => catalog.importUrl('https://example.invalid/list.m3u'),
    );
    await tester.pumpWidget(
      ZappioApp(
        catalog: catalog,
        guide: guide,
        updates: updates,
        availability: availability,
        phoneLink: link,
      ),
    );
    await settle(tester);
  }

  testWidgets(
    'premier lancement : playlist par défaut, filtre par pays, lecture',
    (tester) async {
      await tester.pumpWidget(
        ZappioApp(
          catalog: catalog,
          guide: guide,
          updates: updates,
          availability: availability,
        ),
      );
      // L'écriture sur disque et l'analyse se font hors de l'horloge simulée.
      for (var i = 0; i < 200 && catalog.playlist == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await settle(tester);

      expect(requested, ['https://iptv-org.github.io/iptv/index.m3u']);
      await tap(tester, find.text('Explorer les chaînes'));
      expect(find.text('2 chaînes'), findsOneWidget);
      await tap(tester, find.text('Pays'));
      await tap(tester, find.text('Allemagne'));
      expect(find.text('Info TV'), findsNothing);

      await tap(tester, find.text('Sport TV').last);
      expect(vlc.opened.single.uri, 'https://example.invalid/sport.m3u8');
      expect(
        vlc.opened.single.options,
        containsAll([
          ':http-user-agent=Agent/1.0',
          ':http-referrer=https://ref.invalid/',
        ]),
      );
      expect(catalog.recents.single.name, 'Sport TV');
    },
  );

  testWidgets('la lecture survit au mini-lecteur et au plein écran', (
    tester,
  ) async {
    await start(tester);
    await catalog.toggleFavorite(catalog.visible.first);
    await settle(tester);
    await tap(tester, find.text('Info TV').first);
    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);

    await tap(tester, find.byTooltip('Couper le son'));
    expect(vlc.volumes, [0]);

    await tap(tester, find.byTooltip('Plein écran'));
    expect(find.byType(NavigationBar), findsNothing);
    // Retour système : plein écran, page, puis mini-lecteur.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byTooltip('Arrêter'), findsOneWidget);

    expect(vlc.opened, hasLength(1));
    expect(vlc.disposed, isEmpty);

    await tap(tester, find.byTooltip('Arrêter'));
    expect(find.byTooltip('Arrêter'), findsNothing);
    expect(vlc.disposed, hasLength(1));
  });

  testWidgets('chaîne en erreur : message, puis nouvel essai', (tester) async {
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    vlc.emit(VlcMediaEventType.error);
    await settle(tester);
    expect(find.text('Cette chaîne est indisponible.'), findsOneWidget);
    expect(find.text('Bloquée selon le pays'), findsOneWidget);

    await tap(tester, find.text('Réessayer'));
    expect(vlc.opened, hasLength(2));
    expect(vlc.disposed, hasLength(1));

    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // Une chaîne démarrée ne doit plus être déclarée muette.
    await tester.pump(PlayerSession.startTimeout * 2);
    expect(find.text('La chaîne ne répond pas.'), findsNothing);
  });

  testWidgets('une chaîne muette finit par être signalée', (tester) async {
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    await tester.pump(PlayerSession.startTimeout);
    await tester.pump();
    expect(find.text('La chaîne ne répond pas.'), findsOneWidget);
  });

  testWidgets('fermer avant la création de la vue native', (tester) async {
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tester.tap(find.text('Info TV').last);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(PlayerSession.startTimeout);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche unique : chaînes, vidéos et émissions', (
    tester,
  ) async {
    final store = GuideStore(guide.path)
      ..replaceWith(
        utf8.encode(
          '''
<tv><channel id="Info"><display-name>Info TV</display-name></channel>
<programme start="20261224200000" stop="20261224210000" channel="Info"><title>Le journal</title><desc>Les titres du soir</desc></programme>
<programme start="20261224210000" stop="20261224220000" channel="Info"><title>Info mer</title></programme></tv>
'''
              .replaceAllMapped(RegExp(r'"(\d{8})(\d\d)0000"'), (m) {
                // Heure locale de la machine de test, quelle qu'elle soit.
                final utc = DateTime(2026, 12, 24, int.parse(m[2]!)).toUtc();
                final text = utc.toIso8601String().replaceAll(
                  RegExp('[^0-9]'),
                  '',
                );
                return '"${text.substring(0, 14)}"';
              }),
        ),
      );
    store.close();
    await tester.runAsync(
      () => catalog.importFile(
        'v.m3u',
        utf8.encode(
          '$_videos#EXTINF:60 group-title="Films",Info ou intox\n'
          'https://example.invalid/intox.mp4\n',
        ),
      ),
    );
    await start(tester);
    await tap(tester, find.byTooltip('Rechercher').first);
    Future<void> search(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await settle(tester);
    }

    await search('info');
    expect(find.text('Chaînes'), findsNWidgets(2));
    expect(find.text('Info TV'), findsWidgets);
    expect(find.text('Info ou intox'), findsWidgets);
    expect(find.text('Info mer'), findsOneWidget);
    await search('zzz');
    expect(find.text('Rien ne correspond à « zzz ».'), findsOneWidget);
    await search('jour');
    expect(find.text('En ce moment, jusqu’à 21:00'), findsOneWidget);

    // Le retour depuis une fiche ramène aux résultats, puis à l'accueil.
    await search('plage');
    await tap(tester, find.text('Plage').last);
    expect(find.text('Films · 1 h 30'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(TextField), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Mes favoris'), findsOneWidget);

    await tap(tester, find.byTooltip('Rechercher').first);
    await search('sport');
    await tap(tester, find.text('Sport TV').last);
    expect(vlc.opened.single.uri, contains('sport.m3u8'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('guide TV : accueil, page de lecture et suite', (tester) async {
    final store = GuideStore(guide.path)
      ..replaceWith(
        utf8.encode(
          '''
<tv><channel id="Info"><display-name>Info TV</display-name></channel>
<programme start="20261224200000" stop="20261224210000" channel="Info"><title>Le journal</title><desc>Les titres du soir</desc></programme>
<programme start="20261224210000" stop="20261224220000" channel="Info"><title>Le débat</title></programme></tv>
'''
              .replaceAllMapped(RegExp(r'"(\d{8})(\d\d)0000"'), (m) {
                // Heure locale de la machine de test, quelle qu'elle soit.
                final utc = DateTime(2026, 12, 24, int.parse(m[2]!)).toUtc();
                final text = utc.toIso8601String().replaceAll(
                  RegExp('[^0-9]'),
                  '',
                );
                return '"${text.substring(0, 14)}"';
              }),
        ),
      );
    store.close();
    await start(tester);
    expect(find.text('En ce moment'), findsOneWidget);
    expect(find.text('Le journal'), findsOneWidget);

    await tap(tester, find.text('Le journal'));
    expect(find.text('20:00 – 21:00'), findsOneWidget);
    await tap(tester, find.text('À 21:00 : Le débat'));
    expect(find.text('Les titres du soir'), findsOneWidget);
    expect(find.text('Le débat'), findsOneWidget);
  });

  testWidgets('grille du programme TV : jours, détail et lecture', (
    tester,
  ) async {
    String date(int day, int hour, [int minute = 0]) {
      final utc = DateTime(2026, 12, day, hour, minute).toUtc();
      return utc
          .toIso8601String()
          .replaceAll(RegExp('[^0-9]'), '')
          .substring(0, 14);
    }

    GuideStore(guide.path)
      ..replaceWith(
        utf8.encode('''
<tv><channel id="Info"><display-name>Info TV</display-name></channel>
<programme start="${date(24, 20)}" stop="${date(24, 21)}" channel="Info"><title>Le journal</title><desc>Les titres du soir</desc></programme>
<programme start="${date(24, 21)}" stop="${date(24, 23)}" channel="Info"><title>Le débat</title></programme>
<programme start="${date(25, 20)}" stop="${date(25, 22)}" channel="Info"><title>Le film de Noël</title><episode-num system="xmltv_ns">0.1.</episode-num><rating><value>-10</value></rating></programme>
<programme start="${date(26, 7)}" stop="${date(26, 9)}" channel="Info"><title>Dessins animés</title></programme></tv>
'''),
      )
      ..close();
    await start(tester);
    await tap(tester, find.text('Guide'));
    // Ouvert sur l'heure actuelle, 20:30, titre visible malgré le bord.
    expect(tester.getTopLeft(find.text('Le journal').last).dx, lessThan(120));
    expect(find.text('Le film de Noël'), findsNothing);

    await tap(tester, find.text('Demain'));
    expect(find.text('Le film de Noël'), findsOneWidget);
    await tap(tester, find.text('Le film de Noël'));
    expect(find.text('Info TV · Demain · 20:00 – 22:00'), findsOneWidget);
    expect(find.text('Saison 1, épisode 2'), findsOneWidget);
    expect(find.text('-10'), findsOneWidget);
    expect(find.text('Regarder'), findsNothing);
    await tester.binding.handlePopRoute();
    await settle(tester);

    for (final label in ['Sam. 26', 'Matin']) {
      await tester.ensureVisible(find.text(label));
      await tap(tester, find.text(label));
    }
    expect(find.text('Dessins animés'), findsOneWidget);

    await tester.ensureVisible(find.text('Maintenant'));
    await tap(tester, find.text('Maintenant'));
    await tap(tester, find.text('Le journal').last);
    expect(find.text('Les titres du soir'), findsOneWidget);
    await tap(tester, find.text('Regarder'));
    expect(vlc.opened.single.uri, 'https://example.invalid/info.m3u8');
    expect(tester.takeException(), isNull);
  });

  testWidgets('chaînes indisponibles : grisées, puis masquées', (tester) async {
    await start(tester);
    // Un onglet caché ne teste rien.
    await tester.pump(const Duration(seconds: 1));
    expect(tested, isEmpty);

    statusCode = 403;
    await tap(tester, find.text('Chaînes'));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(tested, unorderedEquals(['info.m3u8', 'sport.m3u8']));
    expect(find.text('Accès bloqué'), findsNWidgets(2));

    // Une chaîne qui se lit finalement n'est plus grisée.
    await tap(tester, find.text('Sport TV').last);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true);
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.ensureVisible(find.text('Disponibles'));
    await tap(tester, find.text('Disponibles'));
    expect(find.text('1 chaîne'), findsOneWidget);
    expect(find.text('Info TV'), findsNothing);
    await tap(tester, find.text('Disponibles'));
    expect(find.text('2 chaînes'), findsOneWidget);
    expect(tested, hasLength(2));
  });

  testWidgets('programme TV sans guide : proposer de le télécharger', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Guide'));
    expect(find.text('Télécharger le guide'), findsOneWidget);
  });

  testWidgets('choisir la qualité depuis le lecteur', (tester) async {
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    await tap(tester, find.byTooltip('Qualité'));
    await tap(tester, find.text('Basse'));
    expect(catalog.user.quality, StreamQuality.low);
    expect(vlc.opened.last.options, contains(':adaptive-logic=lowest'));
  });

  testWidgets('propose une mise à jour, que l’on peut remettre', (
    tester,
  ) async {
    latest = jsonEncode({
      'versionCode': 6,
      'versionName': '0.6.0',
      'size': 65 * 1024 * 1024,
      'sha256': 'a' * 64,
      'apkUrl': 'https://zappio.deloffre.fr/apk/latest.apk',
    });
    await tester.runAsync(updates.check);
    await start(tester);
    expect(find.text('Zappio 0.6.0 est disponible'), findsOneWidget);
    expect(find.text('65 Mo à télécharger'), findsOneWidget);
    await tap(tester, find.byTooltip('Plus tard'));
    expect(find.text('Zappio 0.6.0 est disponible'), findsNothing);
  });

  testWidgets('premier lancement sans réseau : import à la main', (
    tester,
  ) async {
    offline = true;
    await tester.pumpWidget(
      ZappioApp(
        catalog: catalog,
        guide: guide,
        updates: updates,
        availability: availability,
      ),
    );
    await settle(tester);
    expect(find.text('Importer une adresse'), findsOneWidget);
    expect(find.textContaining('code 503'), findsOneWidget);
  });

  testWidgets('fiche d’une source : adresse complète, à copier', (
    tester,
  ) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    const url =
        'https://exemple.invalid/get.php?type=m3u_plus&output=ts&liste=1';
    await tester.runAsync(() => catalog.importUrl(url));
    await start(tester);
    await tap(tester, find.byTooltip('Réglages'));
    await tap(tester, find.text('exemple.invalid'));
    expect(find.text(url), findsOneWidget);
    await tap(tester, find.byTooltip('Copier l’adresse'));
    expect(copied, url);
    expect(find.byTooltip('Adresse copiée'), findsOneWidget);
  });

  testWidgets('réglages : tout reste atteignable au-dessus des barres', (
    tester,
  ) async {
    await start(tester);
    // Petit écran, avec les barres d'Android en haut et en bas.
    tester.view.physicalSize = const Size(360, 640);
    tester.view.padding = const FakeViewPadding(top: 30, bottom: 48);
    await settle(tester);
    await tap(tester, find.byTooltip('Réglages'));
    expect(find.textContaining('2  chaînes'), findsOneWidget);
    // La lecture du disque se fait hors de l'horloge simulée.
    Future<void> loaded() async {
      for (var i = 0; i < 200 && catalog.loading; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await settle(tester);
    }

    await loaded();
    await tap(tester, find.text('Actualiser'));
    await loaded();
    expect(requested, hasLength(2));

    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await settle(tester);
    expect(tester.getBottomLeft(find.text('Licences')).dy, lessThan(640 - 48));
    await tap(tester, find.text('Mode diagnostic'));
    expect(catalog.debug, isTrue);
    await tester.scrollUntilVisible(
      find.byTooltip('Actualiser le guide TV'),
      -80,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tap(tester, find.byTooltip('Actualiser le guide TV'));
    await tester.drag(find.byType(ListView).last, const Offset(0, 1200));
    await settle(tester);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Mes favoris'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('réglages : renommer, désactiver et supprimer une source', (
    tester,
  ) async {
    Future<void> wait() async {
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    Future<void> act(Finder finder) async {
      await tester.ensureVisible(finder);
      await settle(tester);
      await tester.tap(finder);
      await wait();
    }

    await start(tester);
    // Petit écran, avec les barres d'Android en haut et en bas.
    tester.view.physicalSize = const Size(360, 640);
    tester.view.padding = const FakeViewPadding(top: 30, bottom: 48);
    catalog
        .importFile(
          'perso.m3u',
          utf8.encode('#EXTM3U\n#EXTINF:-1,Perso\nhttps://perso.invalid/2\n'),
        )
        .ignore();
    await wait();
    await tap(tester, find.byTooltip('Réglages'));
    expect(find.text('2 sources réunies, sans doublon'), findsOneWidget);
    await act(find.text('perso.m3u'));
    // Le menu s'ouvre en entier, au-dessus de la barre d'Android.
    expect(find.text('Voir ses chaînes').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(find.text('Supprimer')).dy, lessThan(640 - 48));
    await act(find.text('Renommer'));
    await tester.enterText(find.byType(TextField), 'Ma liste');
    await act(find.text('Enregistrer'));
    expect(find.text('Ma liste'), findsOneWidget);

    await act(find.byType(Switch).first);
    expect(catalog.visible.single.name, 'Perso');
    // La dernière source active reste.
    await act(find.text('Ma liste'));
    await act(find.text('Supprimer'));
    await act(find.widgetWithText(FilledButton, 'Supprimer'));
    expect(find.textContaining('au moins une source'), findsOneWidget);
    expect(catalog.sources, hasLength(2));

    // L'autre, elle, s'enlève, sauf si l'on renonce.
    for (final answer in ['Annuler', 'Supprimer']) {
      await act(find.text('example.invalid'));
      expect(find.text('https://example.invalid/list.m3u'), findsOneWidget);
      await act(find.text('Supprimer'));
      expect(catalog.sources, hasLength(2));
      await act(find.text(answer).last);
    }
    expect(catalog.sources.single.label, 'Ma liste');

    await act(find.text('Ma liste'));
    await act(find.text('Voir ses chaînes'));
    expect(find.text('Chaînes'), findsNWidgets(2));
    expect(find.text('1 chaîne'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les commandes disparaissent après 3 secondes de lecture', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    final controls = find.byTooltip('Plein écran');
    Future<void> wait(int milliseconds) async {
      await tester.pump(Duration(milliseconds: milliseconds));
      await settle(tester);
    }

    // Rien ne disparaît avant l'image.
    await wait(5000);
    expect(controls, findsOneWidget);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true);
    await settle(tester);
    await wait(1500);
    expect(controls, findsOneWidget);
    await wait(1500);
    expect(controls, findsNothing);

    // Toucher l'image les ramène, se servir d'un bouton les garde.
    await tester.tapAt(const Offset(200, 112));
    await settle(tester);
    expect(controls, findsOneWidget);
    expect(vlc.commands, isEmpty, reason: 'une chaîne ne se met pas en pause');
    await wait(1500);
    await tap(tester, find.byTooltip('Couper le son'));
    await wait(1500);
    expect(controls, findsOneWidget);
    await wait(1500);
    expect(controls, findsNothing);

    // En pause, elles restent.
    await tester.tapAt(const Offset(200, 112));
    await settle(tester);
    await tester.tap(find.byTooltip('Pause'));
    vlc.emit(VlcMediaEventType.paused);
    await settle(tester);
    await wait(5000);
    expect(controls, findsOneWidget);
    expect(vlc.opened, hasLength(1));
  });

  testWidgets('glisser sur la vidéo règle le volume du téléphone', (
    tester,
  ) async {
    const channel = MethodChannel('zappio/volume');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var volume = 0.5;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'get') return volume;
      volume = call.arguments as double;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    // Au centre de la vidéo : 400 × 225, en haut de l'écran.
    Future<void> drag(double dy, {double dx = 0}) async {
      final gesture = await tester.startGesture(const Offset(200, 112));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(dx / 10, dy / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump();
    }

    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true);
    await settle(tester);

    // Un glissé de gauche à droite dévie toujours un peu : sans effet.
    await drag(-60, dx: 180);
    await drag(60, dx: -180);
    expect(volume, 0.5);
    expect(find.byType(VolumeCone), findsNothing);

    await drag(-80, dx: 20);
    expect(volume, inExclusiveRange(0.6, 0.9));
    expect(find.text('${(volume * 100).round()} %'), findsOneWidget);
    // À droite de la vidéo, à la place des commandes.
    expect(tester.getCenter(find.byType(VolumeCone)).dy, lessThan(225));
    expect(
      tester.getCenter(find.text('${(volume * 100).round()} %')).dx,
      greaterThan(300),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining(' %'), findsNothing);

    await tap(tester, find.byTooltip('Couper le son'));
    await drag(300);
    expect(volume, 0);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byTooltip('Remettre le son'), findsOneWidget);
    // Monter le volume remet le son.
    await drag(-80);
    expect(volume, greaterThan(0));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.byTooltip('Couper le son'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(vlc.opened, hasLength(1));
  });

  testWidgets('pause du direct : retard affiché et retour au direct', (
    tester,
  ) async {
    const channel = MethodChannel('zappio/device');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'wifi': false, 'network': 'mobile', 'free': 5000000000},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true);
    await settle(tester);
    await tester.tap(find.byTooltip('Pause'));
    vlc.emit(VlcMediaEventType.paused);
    // En 4G, rien n'est enregistré.
    for (var i = 0; i < 65; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.textContaining('Wi-Fi seulement'), findsOneWidget);
    expect(find.textContaining('Direct (−1:0'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tap(tester, find.textContaining('Direct (−'));
    expect(vlc.opened, hasLength(2));
    expect(find.textContaining('Direct (−'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('fenêtre flottante : la vidéo seule, puis tout revient', (
    tester,
  ) async {
    const channel = MethodChannel('zappio/pip');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> changed(bool active) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('changed', active)),
        (_) {},
      );
      await settle(tester);
    }

    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true);
    await settle(tester);
    expect((calls.last.arguments as Map)['allowed'], isTrue);
    await tap(tester, find.byTooltip('Fenêtre flottante'));
    expect(calls.last.method, 'enter');

    await changed(true);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byTooltip('Plein écran'), findsNothing);
    await changed(false);
    expect(find.byTooltip('Plein écran'), findsOneWidget);
    // La lecture n'a pas été relancée.
    expect(vlc.opened, hasLength(1));
  });

  testWidgets('diagnostic proposé pendant l’attente', (tester) async {
    await start(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').last);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('La chaîne tarde à répondre…'), findsOneWidget);
    await tester.tap(find.byTooltip('Diagnostic'));
    await settle(tester);
    expect(find.text('Lecteur'), findsOneWidget);
    expect(find.textContaining('Ouverture : Info TV'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('bibliothèque : les affiches passent en hauteur', (tester) async {
    Future<void> image(String url, int width, int height) async {
      final picture = PictureRecorder();
      Canvas(picture).drawColor(Colors.red, BlendMode.src);
      final image = await picture.endRecording().toImage(width, height);
      for (var size = 100; size <= 2000; size += 100) {
        PaintingBinding.instance.imageCache.putIfAbsent(
          LogoImage(url, maxSize: size, photo: true),
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: image.clone())),
          ),
        );
      }
    }

    addTearDown(PaintingBinding.instance.imageCache.clear);
    await tester.runAsync(() async {
      await image('https://i.invalid/a.jpg', 20, 30);
      await image('https://i.invalid/p.jpg', 32, 18);
      final list = StringBuffer('#EXTM3U\n');
      for (final (name, group, logo) in [
        ('F1', 'Films', 'a'),
        ('F2', 'Films', 'a'),
        ('F3', 'Films', 'p'),
        ('V1', 'Vacances', 'p'),
      ]) {
        list.write(
          '#EXTINF:-1 tvg-logo="https://i.invalid/$logo.jpg" '
          'group-title="$group",$name\nhttps://v.invalid/$name.mp4\n',
        );
      }
      await catalog.importFile('films.m3u', utf8.encode('$list'));
    });
    await start(tester);
    await tap(tester, find.text('Vidéos'));
    double ratio(String name) => tester
        .widget<AspectRatio>(
          find.descendant(
            of: find.ancestor(
              of: find.text(name).last,
              matching: find.byType(VideoCard),
            ),
            matching: find.byType(AspectRatio),
          ),
        )
        .aspectRatio;
    expect([ratio('F1'), ratio('F3')], [2 / 3, 2 / 3]);
    expect(ratio('V1'), 16 / 9);

    // Une vidéo commencée garde aussi son affiche en hauteur.
    final film = catalog.library.videos.first;
    await catalog.saveDuration(film, const Duration(minutes: 90));
    await catalog.savePosition(film, const Duration(minutes: 30));
    await settle(tester);
    expect(find.text('Reprendre'), findsOneWidget);
    expect(tester.widget<VideoCard>(find.byType(VideoCard).first).resume, true);
    expect(tester.widget<VideoCard>(find.byType(VideoCard).first).poster, true);

    // Toutes les catégories d'un seul tenant.
    await tap(tester, find.widgetWithText(PillChip, 'Tout'));
    expect(find.text('Toutes les vidéos'), findsOneWidget);
    expect(find.text('4 vidéos'), findsOneWidget);
    for (final name in ['F1', 'F2', 'F3', 'V1']) {
      expect(find.text(name).hitTestable(), findsOneWidget);
    }
    await tap(tester, find.byTooltip('Retour').hitTestable());
    await catalog.savePosition(film, null);
    await settle(tester);
    await tap(tester, find.widgetWithText(PillChip, 'Films'));
    final tops = {
      for (final name in ['F1', 'F2', 'F3'])
        tester.getTopLeft(find.text(name).last).dy,
    };
    expect(tops, hasLength(1), reason: 'trois affiches par ligne');
    await tap(tester, find.text('F1').last);
    expect(find.text('Regarder').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Sous le lecteur, la liste suit le même format, sans bandes sur les côtés.
    await tap(tester, find.text('Regarder'));
    Size thumbnail(String name) => tester.getSize(
      find.descendant(
        of: find.widgetWithText(VideoRow, name),
        matching: find.byType(VideoImage),
      ),
    );
    expect(thumbnail('F2').aspectRatio, 2 / 3);
    expect(thumbnail('F3'), thumbnail('F2'));
    expect(tester.takeException(), isNull);

    // Retenu au prochain lancement.
    final again = Catalog(
      PlaylistRepository(
        directory: Directory.systemTemp,
        preferences: await SharedPreferences.getInstance(),
      ),
    );
    final films = catalog.library.shelves.first.items;
    expect(again.usesPosters(films), isTrue);
  });

  testWidgets('bibliothèque : fiche, série, enchaînement et récentes', (
    tester,
  ) async {
    await start(tester);
    // Sans vidéo, pas d'onglet.
    expect(find.text('Vidéos'), findsNothing);
    catalog.importFile('films.m3u', utf8.encode(_videos)).ignore();
    for (var i = 0; i < 200 && catalog.library.videos.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settle(tester);

    await tap(tester, find.text('Vidéos'));
    expect(find.text('Plage'), findsOneWidget);
    expect(find.text('Lune'), findsOneWidget);
    expect(find.text('2 épisodes'), findsOneWidget);

    // Une catégorie, puis une fiche ; le bouton retour remonte pas à pas.
    await tap(tester, find.widgetWithText(PillChip, 'Films'));
    expect(find.text('Ordre de la liste'), findsOneWidget);
    await tap(tester, find.text('Plage').last);
    expect(find.text('Films · 1 h 30'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Ordre de la liste'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);

    await tap(tester, find.byTooltip('Rechercher').last);
    await tester.enterText(find.byType(TextField).last, 'suite');
    await settle(tester);
    await tap(tester, find.text('Lune').last);
    expect(find.text('1 saison · 2 épisodes'), findsOneWidget);
    expect(find.text('2. La suite'), findsOneWidget);
    await tap(tester, find.text('Regarder S1 E1'));
    expect(vlc.opened.single.uri, 'https://example.invalid/1.mkv');

    Future<void> at(int seconds) async {
      vlc.emit(
        VlcMediaEventType.timeChanged,
        isPlaying: true,
        position: Duration(seconds: seconds),
        duration: const Duration(minutes: 40),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    vlc.emit(VlcMediaEventType.playing, duration: const Duration(minutes: 40));
    await settle(tester);
    await at(600);
    expect(find.textContaining('Épisode suivant'), findsNothing);
    await at(2392);
    expect(find.text('Épisode suivant dans 8 s'), findsOneWidget);
    expect(find.text('S1 E2 · La suite'), findsOneWidget);
    expect(tester.takeException(), isNull);
    vlc.emit(VlcMediaEventType.ended);
    await settle(tester);
    expect(vlc.opened.last.uri, 'https://example.invalid/2.mkv');

    // Une vidéo n'est pas une chaîne récente ; une chaîne, si.
    await tap(tester, find.byTooltip('Réduire'));
    await tap(tester, find.byTooltip('Arrêter'));
    expect(catalog.recents, isEmpty);
    expect(find.text('Reprendre S1 E2'), findsOneWidget);
    await tap(tester, find.text('Direct'));
    expect(find.text('Récentes'), findsNothing);
    await catalog.addRecent(catalog.visible.first);
    await settle(tester);
    await tap(tester, find.text('Tout voir'));
    expect(find.text('Effacer'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Mes favoris'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('créer un groupe et y ranger un favori', (tester) async {
    await start(tester);
    await catalog.toggleFavorite(catalog.visible.first);
    await catalog.toggleFavorite(catalog.visible.last);
    await settle(tester);

    await tap(tester, find.byTooltip('Nouveau groupe'));
    await tester.enterText(find.byType(TextField).last, 'Famille');
    await tap(tester, find.text('Créer'));
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Sport TV'));
    await tap(tester, find.text('Terminé'));

    // Le nouveau groupe est affiché aussitôt.
    expect(find.text('Sport TV').hitTestable(), findsWidgets);
    expect(find.text('Info TV').hitTestable(), findsNothing);
  });

  /// Ajoute les vidéos à la playlist de départ.
  Future<void> addVideos(WidgetTester tester) async {
    catalog.importFile('films.m3u', utf8.encode(_videos)).ignore();
    await waitUntil(tester, () => catalog.library.videos.isNotEmpty);
  }

  testWidgets('une série favorite reste une série partout', (tester) async {
    await start(tester);
    await addVideos(tester);
    final library = catalog.library;
    final show = library.showNamed('Lune')!;
    // Le cœur d'un épisode est celui de sa série.
    await catalog.toggleFavorite(show.episodes.last.video);
    await catalog.toggleFavorite(
      library.videos.firstWhere((v) => v.name == 'Plage'),
    );
    await settle(tester);
    expect(catalog.isFavorite(show.episodes.first.video), isTrue);

    await tap(tester, find.text('Favoris'));
    expect(find.text('Lune S01E01').hitTestable(), findsNothing);
    expect(find.text('2 épisodes').hitTestable(), findsOneWidget);
    await tap(tester, find.text('Lune').hitTestable().first);
    // La fiche s'ouvre, sans lancer un épisode au hasard.
    expect(find.text('1 saison · 2 épisodes'), findsOneWidget);
    expect(vlc.opened, isEmpty);
    await tap(tester, find.byTooltip('Retirer des favoris').hitTestable());
    expect(catalog.favoriteVideos.single.name, 'Plage');

    // Le mini-lecteur porte le nom de la série, puis l'épisode.
    await tap(tester, find.text('Regarder S1 E1'));
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('S1 E1').hitTestable(), findsOneWidget);
    expect(find.text('Lune S01E01').hitTestable(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la loupe du lecteur cherche aussi les vidéos', (tester) async {
    await start(tester);
    await addVideos(tester);
    await tap(tester, find.text('Chaînes'));
    await tap(tester, find.text('Info TV').hitTestable().first);
    await tap(tester, find.byTooltip('Rechercher').hitTestable());
    await tester.enterText(find.byType(TextField).hitTestable(), 'plage');
    await settle(tester);
    await tap(tester, find.text('Plage').hitTestable().first);
    expect(find.text('Films · 1 h 30').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('des sources sans aucune chaîne', (tester) async {
    await start(tester);
    await addVideos(tester);
    catalog.enableSource(catalog.sources.first, false).ignore();
    await waitUntil(tester, () => catalog.channels.isEmpty);
    await tap(tester, find.byTooltip('Réglages'));
    expect(
      find.textContaining('3  vidéos', findRichText: true),
      findsOneWidget,
    );
    await tap(tester, find.byTooltip('Retour').hitTestable());
    // La page des réglages finit de se refermer.
    await settle(tester);
    await tap(tester, find.text('Voir les vidéos'));
    expect(find.text('Plage').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('supprimer un groupe demande confirmation', (tester) async {
    await start(tester);
    await catalog.toggleFavorite(catalog.visible.first);
    await catalog.createGroup('Famille');
    await settle(tester);
    await tap(tester, find.text('Favoris'));
    await tap(tester, find.text('Famille').hitTestable());
    await tap(tester, find.byTooltip('Supprimer le groupe'));
    await tap(tester, find.text('Annuler'));
    expect(catalog.groups, ['Famille']);
    await tap(tester, find.byTooltip('Supprimer le groupe'));
    await tap(tester, find.text('Supprimer'));
    expect(catalog.groups, isEmpty);
    expect(find.byTooltip('Supprimer le groupe'), findsNothing);
    expect(catalog.favorites(), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('connecter une télé : par le code, ou son QR code', (
    tester,
  ) async {
    final asked = <(String, String)>[];
    final link = PhoneLink(
      catalog: catalog,
      preferences: await SharedPreferences.getInstance(),
      client: MockClient((request) async {
        asked.add((request.method, request.body));
        if (request.body.contains('111111')) {
          return http.Response('{"error":"code inconnu"}', 404);
        }
        return http.Response(
          '{"id":"${'a' * 32}","token":"t","key":"${'k' * 43}","version":1}',
          200,
        );
      }),
    );
    await start(tester, link: link);
    await tap(tester, find.byTooltip('Réglages'));
    await tester.scrollUntilVisible(
      find.text('Connecter une télé'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tap(tester, find.text('Connecter une télé'));
    await tester.enterText(find.byType(TextField), '12');
    await tap(tester, find.text('Connecter'));
    expect(find.text('Le code a six chiffres.'), findsOneWidget);
    expect(asked, isEmpty);
    await tester.enterText(find.byType(TextField), '111111');
    await tap(tester, find.text('Connecter'));
    expect(find.textContaining('n’est pas ou plus valable'), findsOneWidget);
    expect(link.count, 0);
    await tap(tester, find.text('Annuler'));
    await tester.binding.handlePopRoute();
    await settle(tester);

    // Le QR code ouvre Zappio, qui demande toujours l'accord.
    asked.clear();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'zappio/link',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('open', 'zappio://connexion#222222.${'k' * 43}'),
      ),
      (_) {},
    );
    await settle(tester);
    expect(find.text('Connecter cette télé ?'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(asked, isEmpty);
    await tap(tester, find.text('Annuler'));
    expect(asked, isEmpty);
    expect(link.count, 0);
    expect(tester.takeException(), isNull);
    link.dispose();
  });

  testWidgets('toucher une vidéo la met en pause, puis la reprend', (
    tester,
  ) async {
    await tester.runAsync(
      () => catalog.importFile(
        'films.m3u',
        utf8.encode(
          '#EXTM3U\n#EXTINF:-1 group-title="Films",F1\n'
          'https://v.invalid/F1.mp4\n',
        ),
      ),
    );
    await start(tester);
    await tap(tester, find.text('Vidéos'));
    await tap(tester, find.text('F1').last);
    await tap(tester, find.text('Regarder'));
    const film = Duration(minutes: 40), image = Offset(200, 60);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true, duration: film);
    await settle(tester);
    // Même quand les commandes sont cachées.
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.byTooltip('Plein écran'), findsNothing);

    await tester.tapAt(image);
    expect(vlc.commands, ['pause']);
    vlc.emit(VlcMediaEventType.paused);
    await settle(tester);
    expect(find.byTooltip('Lecture'), findsOneWidget);

    await tester.tapAt(image);
    expect(vlc.commands, ['pause', 'play']);
    vlc.emit(VlcMediaEventType.playing, isPlaying: true, duration: film);
    await settle(tester);
    expect(find.byTooltip('Pause'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
