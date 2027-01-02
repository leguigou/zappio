import 'dart:convert';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vlc_player_platform_interface/flutter_vlc_player_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/app.dart';
import 'package:zappio/services/availability.dart';
import 'package:zappio/services/catalog/catalog.dart';
import 'package:zappio/services/sync/device_link.dart';
import 'package:zappio/services/guide/guide.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';
import 'package:zappio/services/updates.dart';
import 'package:zappio/tv/tv_player.dart';
import 'package:zappio/tv/tv_widgets.dart';

import 'fake_vlc.dart';

const _playlist = '''
#EXTM3U
#EXTINF:-1 tvg-id="A.fr" group-title="News",Info TV
https://example.invalid/info.m3u8
#EXTINF:-1 tvg-id="B.de" group-title="Sports",Sport TV
https://example.invalid/sport.m3u8
#EXTINF:5400 group-title="Films",Plage
https://example.invalid/plage.mp4
#EXTINF:5400 group-title="Films",Montagne
https://example.invalid/montagne.mp4
#EXTINF:-1 group-title="Séries",Lune S01E01
https://example.invalid/1.mkv
#EXTINF:-1 group-title="Séries",Lune S01E02
https://example.invalid/2.mkv
''';

/// Tout se fait à la télécommande : aucun appui sur l'écran.
void main() {
  final vlc = FakeVlc();
  VlcPlayerPlatform.instance = vlc;
  late Catalog catalog;
  late Directory directory;
  late SharedPreferences preferences;
  var latest = '';

  /// Ce que la télé a demandé d'écrire, et ce qu'on lui répond.
  final asked = <Map<String, Object?>>[];
  final answers = <String?>[];

  setUp(() async {
    vlc.opened.clear();
    vlc.sought.clear();
    latest = '';
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
    directory = Directory.systemTemp.createTempSync('zappio-tv');
    addTearDown(() => directory.deleteSync(recursive: true));
    preferences = await SharedPreferences.getInstance();
    catalog = Catalog(
      PlaylistRepository(
        directory: directory,
        preferences: preferences,
        client: MockClient(
          (_) async => http.Response.bytes(utf8.encode(_playlist), 200),
        ),
      ),
    );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Remplace le champ de saisie d'Android.
  void answerQuestions(WidgetTester tester) {
    asked.clear();
    answers.clear();
    const channel = MethodChannel('zappio/device');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'ask') return null;
      asked.add((call.arguments as Map).cast<String, Object?>());
      return answers.removeAt(0);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  Future<void> start(WidgetTester tester, {http.Client? linkClient}) async {
    answerQuestions(tester);
    // Une télé en 1080p.
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(
      () => catalog.importUrl('https://example.invalid/list.m3u'),
    );
    final guide = Guide(
      path: '${directory.path}/guide.db',
      preferences: preferences,
      client: MockClient((_) async => http.Response('', 404)),
    );
    final updates = Updates(
      directory: Directory('${directory.path}/updates'),
      installedCode: 1,
      installedName: '0.9.0',
      depot: Updates.tvDepot,
      client: MockClient((_) async {
        return http.Response(latest, latest.isEmpty ? 404 : 200);
      }),
    );
    final availability = Availability(
      preferences: preferences,
      client: MockClient(
        (_) async => http.Response('#EXTM3U\n#EXTINF:2,\na.ts', 200),
      ),
      device: () async => (wifi: true, network: 'Wi-Fi', freeBytes: 0),
    );
    final link = linkClient == null
        ? null
        : TvLink(
            catalog: catalog,
            preferences: preferences,
            client: linkClient,
          );
    if (link != null) addTearDown(link.dispose);
    addTearDown(guide.dispose);
    addTearDown(updates.dispose);
    addTearDown(availability.dispose);
    await tester.pumpWidget(
      ZappioApp(
        catalog: catalog,
        guide: guide,
        updates: updates,
        availability: availability,
        isTv: true,
        tvLink: link,
      ),
    );
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    for (final key in keys) {
      await tester.sendKeyEvent(key);
      await settle(tester);
    }
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  /// Texte de l'élément choisi.
  String focused() {
    final texts = <String>[];
    void visit(Element element) {
      if (element.widget case Text(:final data?)) texts.add(data);
      element.visitChildren(visit);
    }

    final node = FocusManager.instance.primaryFocus!;
    (node.context! as Element).visitChildren(visit);
    return texts.join(' ');
  }

  /// Appuie sur [key] jusqu'à choisir [text], sinon une fois sur [otherwise].
  Future<void> pressUntil(
    WidgetTester tester,
    LogicalKeyboardKey key,
    String text, {
    LogicalKeyboardKey? otherwise,
  }) async {
    for (var i = 0; i < 4 && !focused().contains(text); i++) {
      await press(tester, [key]);
    }
    if (otherwise != null && !focused().contains(text)) {
      await press(tester, [otherwise]);
    }
    expect(focused(), contains(text));
  }

  const up = LogicalKeyboardKey.arrowUp, down = LogicalKeyboardKey.arrowDown;
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;
  const ok = LogicalKeyboardKey.select;

  testWidgets('chaîne : la lancer, zapper, revenir où l’on était', (
    tester,
  ) async {
    await start(tester);
    expect(focused(), 'Direct');
    await press(tester, [right, ok]);
    expect(vlc.opened.last.uri, contains('info.m3u8'));
    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);
    expect(find.text('Pause'), findsOneWidget);

    await press(tester, [down]);
    expect(vlc.opened.last.uri, contains('sport.m3u8'));
    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);
    // Les commandes s'effacent, et OK les rappelle sans couper le direct.
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Pause'), findsNothing);
    await press(tester, [ok]);
    expect(focused(), 'Pause');
    await press(tester, [right, ok]);
    expect(catalog.favoriteChannels().single.name, 'Sport TV');

    // Retour cache les commandes, puis ferme.
    await back(tester);
    expect(find.byType(TvPlayer), findsOneWidget);
    expect(find.text('Pause'), findsNothing);
    await back(tester);
    expect(find.byType(TvPlayer), findsNothing);
    expect(FocusManager.instance.primaryFocus!.context, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('film : fiche, avance de dix secondes, retours', (tester) async {
    await start(tester);
    await press(tester, [down, down]);
    expect(focused(), 'Vidéos');
    await press(tester, [ok, right, right, ok]);
    expect(focused(), 'Regarder');
    expect(find.text('Montagne'), findsWidgets);
    await press(tester, [ok]);
    expect(vlc.opened.last.uri, contains('montagne.mp4'));
    const total = Duration(minutes: 90);
    vlc.emit(VlcMediaEventType.playing, duration: total);
    await settle(tester);
    vlc.emit(
      VlcMediaEventType.timeChanged,
      isPlaying: true,
      position: const Duration(minutes: 10),
      duration: total,
    );
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(right);
    }
    await tester.pump();
    expect(find.text('10:30'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    // Un seul déplacement pour trois appuis.
    expect(vlc.sought, [const Duration(minutes: 10, seconds: 30)]);

    await back(tester);
    expect(focused(), 'Reprendre');
    await back(tester);
    // On retrouve l'affiche d'où l'on venait.
    await press(tester, [ok]);
    expect(find.text('Depuis le début'), findsOneWidget);
    await back(tester);
    await back(tester);
    expect(focused(), 'Vidéos');
    expect(tester.takeException(), isNull);
  });

  testWidgets('vidéos : tout voir d’un seul tenant', (tester) async {
    await start(tester);
    await press(tester, [down, down, ok, right, up]);
    expect(focused(), 'Tout voir');
    await press(tester, [ok]);
    expect(find.text('Toutes les vidéos'), findsOneWidget);
    expect(
      find.byType(TvVideoCard),
      findsNWidgets(catalog.library.itemsOf(catalog.library.videos).length),
    );
    await back(tester);
    expect(focused(), 'Tout voir');
    expect(tester.takeException(), isNull);
  });

  testWidgets('série : choisir un épisode', (tester) async {
    await start(tester);
    await press(tester, [down, down, ok, right, down, ok]);
    expect(focused(), startsWith('Regarder'));
    await pressUntil(tester, down, '2');
    await press(tester, [ok]);
    expect(vlc.opened.last.uri, contains('2.mkv'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('chaînes : filtrer par pays, puis lancer', (tester) async {
    await start(tester);
    await press(tester, [down, ok]);
    expect(focused(), 'Rechercher');
    await press(tester, [right, ok]);
    expect(focused(), 'Tous les pays');
    await press(tester, [down, down, ok]);
    expect(catalog.country, 'de');
    expect(find.text('Info TV'), findsNothing);
    await press(tester, [down, ok]);
    expect(vlc.opened.last.uri, contains('sport.m3u8'));
    await back(tester);
    await press(tester, [up]);
    expect(find.text('1 chaîne'), findsOneWidget);
    await press(tester, [left, left, left]);
    expect(focused(), 'Chaînes');
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche : écrire, puis lancer un film', (tester) async {
    await start(tester);
    await press(tester, [up]);
    expect(focused(), 'Recherche');
    answers.add('plage');
    await press(tester, [ok, ok]);
    expect(asked.single['title'], 'Chaîne, film, émission…');
    expect(focused(), 'plage');
    await press(tester, [down, ok]);
    expect(focused(), 'Regarder');
    await press(tester, [ok]);
    expect(vlc.opened.last.uri, contains('plage.mp4'));
    await back(tester);
    await back(tester);
    expect(find.text('plage'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('réglages : atteints et quittés à la télécommande', (
    tester,
  ) async {
    await start(tester);
    await press(tester, [down, down, down]);
    expect(focused(), 'Réglages');
    await press(tester, [ok]);
    expect(find.text('Réglages'), findsWidgets);
    await press(tester, [down, down, down]);
    expect(FocusManager.instance.primaryFocus!.rect.top, greaterThan(0));
    await back(tester);
    expect(focused(), 'Réglages');
    expect(tester.takeException(), isNull);
  });

  testWidgets('favoris vidéo et réglages d’une source', (tester) async {
    await start(tester);
    await press(tester, [down, down]);
    // La série, mise en favori depuis sa fiche.
    await press(tester, [ok, right, down, ok]);
    expect(focused(), 'Regarder S1 E1');
    // À côté ou dessous, selon la place.
    await pressUntil(tester, right, 'Favori', otherwise: down);
    await press(tester, [ok]);
    expect(focused(), 'Retirer des favoris');
    await back(tester);
    expect(find.text('Mes favoris'), findsOneWidget);
    // On retrouve la vignette d'où l'on venait, malgré la nouvelle rangée.
    await press(tester, [ok]);
    expect(find.text('Retirer des favoris'), findsOneWidget);
    expect(focused(), 'Regarder S1 E1');
    await back(tester);

    // « Voir ses vidéos » n'ouvre que celles de la source.
    await back(tester);
    await press(tester, [down, ok]);
    await tester.tap(find.text('example.invalid'));
    await settle(tester);
    await tester.tap(find.text('Voir ses vidéos'));
    await settle(tester);
    expect(find.text('example.invalid').hitTestable(), findsOneWidget);
    expect(find.text('Montagne').hitTestable(), findsOneWidget);
    await back(tester);
    expect(find.text('example.invalid'), findsNothing);
    expect(find.text('Lune').hitTestable(), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mode diagnostic : accessible depuis le lecteur', (tester) async {
    await start(tester);
    await press(tester, [right, ok]);
    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);
    expect(find.text('Diagnostic'), findsNothing);
    await catalog.saveDebug(true);
    await settle(tester);
    expect(find.text('Diagnostic'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mise à jour proposée sur l’accueil', (tester) async {
    latest = jsonEncode({
      'versionCode': 2,
      'versionName': '1.0.0',
      'size': 60 * 1024 * 1024,
      'sha256': 'a' * 64,
      'apkUrl': 'https://zappio.deloffre.fr/tele/latest.apk',
    });
    await start(tester);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await settle(tester);
    expect(find.text('Installer Zappio 1.0.0'), findsOneWidget);
    await press(tester, [right]);
    await pressUntil(tester, up, 'Installer Zappio 1.0.0');
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu : hors du bord rogné, jamais recouvert par les chaînes', (
    tester,
  ) async {
    await start(tester);
    for (final label in ['Recherche', 'Direct', 'Chaînes', 'Réglages']) {
      expect(tester.getTopLeft(find.text(label).first).dx, greaterThan(40));
    }
    // Les réglages laissent la même marge.
    await tester.tap(find.text('Réglages'));
    await settle(tester);
    expect(
      tester.getTopLeft(find.byTooltip('Retour')).dx,
      greaterThanOrEqualTo(40),
    );
    await back(tester);

    // Une rangée qui a défilé ne change pas un pixel du menu.
    Future<List<int>> menu() async {
      final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final bytes = await tester.runAsync(() async {
        final image = await layer.toImage(const Rect.fromLTWH(0, 0, 270, 1080));
        final data = await image.toByteData();
        image.dispose();
        return data!.buffer.asUint8List();
      });
      return bytes!;
    }

    await press(tester, [right]);
    final before = await menu();
    final rail = find.descendant(
      of: find.byType(TvRail).first,
      matching: find.byType(Scrollable),
    );
    tester.state<ScrollableState>(rail).position.correctBy(150);
    tester.state<ScrollableState>(rail).position.notifyListeners();
    await tester.pump();
    expect(await menu(), before);
  });

  testWidgets('sous-titres : réglage toujours là, même sans piste', (
    tester,
  ) async {
    await start(tester);
    await press(tester, [right, ok]);
    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);
    await press(tester, [ok]);
    await pressUntil(tester, right, 'Sous-titres et langue');
    await press(tester, [ok]);
    expect(find.textContaining('font partie de l’image'), findsOneWidget);
    expect(focused(), 'Fermer');
    await press(tester, [ok]);
    expect(find.text('Fermer'), findsNothing);

    // Une piste arrivée depuis est relue à l'ouverture, et se coupe.
    vlc
      ..subtitles = {3: 'Track 1 - [French]'}
      ..subtitleTrack = 3;
    await press(tester, [ok]);
    expect(find.text('Français'), findsOneWidget);
    await tester.tap(find.text('Aucun'));
    await settle(tester);
    expect(vlc.subtitleTrack, -1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saisies : par Android, jamais par un champ de Flutter', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.text('Réglages'));
    await settle(tester);
    for (var i = 0; i < 40 && catalog.loading; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // Une adresse mal écrite est redemandée ; on renonce ensuite.
    answers.addAll(['bonjour', null]);
    await tester.tap(find.text('Adresse'));
    await settle(tester);
    expect(find.byType(EditableText), findsNothing);
    expect(asked, hasLength(2));
    expect(asked.last['url'], isTrue);
    expect(asked.last['initial'], 'bonjour');
    expect(asked.last['error'], startsWith('Adresse invalide'));
    expect(catalog.sources, hasLength(1));

    answers.add('Salon');
    await tester.tap(find.text('example.invalid'));
    await settle(tester);
    await tester.tap(find.text('Renommer'));
    await settle(tester);
    expect(find.byType(EditableText), findsNothing);
    expect(catalog.sources.single.label, 'Salon');
    expect(tester.takeException(), isNull);
  });

  testWidgets('connecter un téléphone : code et QR code, puis confirmation', (
    tester,
  ) async {
    var claimed = false;
    await start(
      tester,
      linkClient: MockClient(
        (request) async => request.method == 'POST'
            ? http.Response(
                '{"id":"${'a' * 32}","token":"t","code":"012345",'
                '"expiresIn":600}',
                201,
              )
            : claimed
            ? http.Response('{"version":0,"data":null}', 200)
            : http.Response('{"version":0}', 202),
      ),
    );
    await tester.tap(find.text('Réglages'));
    await settle(tester);
    await tester.tap(find.text('Connecter mon téléphone'));
    await settle(tester);
    for (var i = 0; i < 40 && find.text('012 345').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(find.text('012 345'), findsOneWidget);
    expect(focused(), 'Annuler');
    claimed = true;
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(find.text('Téléphone connecté'), findsOneWidget);
    expect(focused(), 'Terminer');
    await press(tester, [ok]);
    expect(find.text('En attente de ses données'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clavier ouvert : la page ne se tasse pas', (tester) async {
    await start(tester);
    final before = tester.getRect(find.text('Réglages'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await settle(tester);
    expect(tester.getRect(find.text('Réglages')), before);
    expect(tester.takeException(), isNull);
  });
}
