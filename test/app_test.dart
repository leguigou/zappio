import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vlc_player_platform_interface/flutter_vlc_player_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/app.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/screens/player_screen.dart';
import 'package:zappio/services/catalog.dart';
import 'package:zappio/services/playlist_repository.dart';

import 'fake_vlc.dart';

const _playlist = '''
#EXTM3U
#EXTINF:-1 tvg-id="A.fr@SD" group-title="News",Info TV
https://example.invalid/info.m3u8
#EXTINF:-1 tvg-id="B.de@SD" group-title="Sports",Sport TV
#EXTVLCOPT:http-user-agent=Agent/1.0
#EXTVLCOPT:http-referrer=https://ref.invalid/
https://example.invalid/sport.m3u8
''';

void main() {
  // Une seule instance : le plugin mémorise la première qu'il rencontre.
  final vlc = FakeVlc();
  VlcPlayerPlatform.instance = vlc;

  setUp(() {
    vlc.opened.clear();
    vlc.disposed.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
  });

  Future<void> openPlayer(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PlayerScreen(
                  channel: Channel(
                    name: 'Info TV',
                    url: Uri.parse('https://example.invalid/info.m3u8'),
                    notes: const ['Geo-blocked'],
                  ),
                ),
              ),
            ),
            child: const Text('ouvrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('ouvrir'));
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('importer, filtrer, puis lire une chaîne', (tester) async {
    final directory = Directory.systemTemp.createTempSync('zappio');
    addTearDown(() => directory.deleteSync(recursive: true));
    final catalog = Catalog(
      PlaylistRepository(
        directory: directory,
        preferences: await SharedPreferences.getInstance(),
        client: MockClient(
          (_) async => http.Response.bytes(utf8.encode(_playlist), 200),
        ),
      ),
    );
    await tester.pumpWidget(ZappioApp(catalog: catalog));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Importer une adresse'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importer'));
    // L'écriture sur disque et l'analyse se font hors de l'horloge simulée.
    for (var i = 0; i < 200 && catalog.playlist == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('2 chaînes · iptv-org.github.io'), findsOneWidget);

    await tester.tap(find.text('Pays'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allemagne'));
    await tester.pumpAndSettle();
    expect(find.text('Info TV'), findsNothing);

    await tester.tap(find.text('Sport TV'));
    await settle(tester);
    expect(vlc.opened.single.uri, 'https://example.invalid/sport.m3u8');
    expect(
      vlc.opened.single.options,
      containsAll([
        ':http-user-agent=Agent/1.0',
        ':http-referrer=https://ref.invalid/',
      ]),
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(vlc.disposed, hasLength(1));
  });

  testWidgets('chaîne en erreur : message, puis nouvel essai', (tester) async {
    await openPlayer(tester);
    await settle(tester);
    vlc.emit(VlcMediaEventType.error);
    await settle(tester);
    expect(find.text('Cette chaîne est indisponible.'), findsOneWidget);
    expect(find.text('Bloquée selon le pays'), findsOneWidget);

    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(vlc.opened, hasLength(2));
    expect(vlc.disposed, hasLength(1));

    vlc.emit(VlcMediaEventType.playing);
    await settle(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // Une chaîne démarrée ne doit plus être déclarée muette.
    await tester.pump(PlayerScreen.startTimeout * 2);
    expect(find.text('La chaîne ne répond pas.'), findsNothing);
  });

  testWidgets('une chaîne muette finit par être signalée', (tester) async {
    await openPlayer(tester);
    await settle(tester);
    await tester.pump(PlayerScreen.startTimeout);
    expect(find.text('La chaîne ne répond pas.'), findsOneWidget);
  });

  testWidgets('retour avant la création de la vue native', (tester) async {
    await openPlayer(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(PlayerScreen.startTimeout);
    expect(tester.takeException(), isNull);
  });
}
