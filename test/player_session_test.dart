import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:flutter_vlc_player_platform_interface/flutter_vlc_player_platform_interface.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/player_session.dart';

import 'fake_vlc.dart';

StreamSource _source(int height) => StreamSource(
  name: 'TV $height',
  url: Uri.parse('https://example.invalid/$height'),
  height: height,
);

final _tv = Channel(
  name: 'TV',
  tvgId: 'TV.fr',
  sources: [_source(1080), _source(720), _source(480)],
);
final _other = Channel(
  name: 'Autre',
  tvgId: 'Autre.fr',
  sources: [_source(1081), _source(481)],
);

void main() {
  final vlc = FakeVlc();
  VlcPlayerPlatform.instance = vlc;
  late PlayerSession session;
  late Duration position;

  setUp(() {
    vlc.opened.clear();
    position = Duration.zero;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
  });

  String lastOpened() => vlc.opened.last.uri.split('/').last;

  Future<void> begin(WidgetTester tester, {StreamQuality? quality}) async {
    session = PlayerSession(
      onOpened: (_) {},
      quality: quality ?? StreamQuality.auto,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListenableBuilder(
          listenable: session,
          builder: (_, _) => session.controller == null
              ? const SizedBox()
              : VlcPlayer(
                  key: ObjectKey(session.controller),
                  controller: session.controller!,
                  aspectRatio: 1,
                ),
        ),
      ),
    );
  }

  Future<void> started(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    vlc.emit(VlcMediaEventType.playing);
    await tester.pump();
  }

  /// Lecture fluide, comme VLC sur Android : la position avance.
  Future<void> play(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      position += const Duration(seconds: 1);
      vlc.emit(
        VlcMediaEventType.timeChanged,
        isPlaying: true,
        position: position,
      );
      await tester.pump(const Duration(seconds: 1));
    }
  }

  /// Image figée : VLC se dit toujours en lecture.
  Future<void> freeze(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> finish(WidgetTester tester) async {
    session.close();
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('la qualité choisie vaut pour les chaînes suivantes', (
    tester,
  ) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    expect(lastOpened(), '1080');

    session.setQuality(StreamQuality.low);
    await started(tester);
    expect(lastOpened(), '480');
    expect(vlc.opened.last.options, contains(':adaptive-logic=lowest'));

    session.open(_other);
    await started(tester);
    expect(lastOpened(), '481');
    await finish(tester);
  });

  testWidgets('une version choisie à la main ne vaut que pour la chaîne', (
    tester,
  ) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    session.playSource(_tv.sources.last);
    await started(tester);
    expect(lastOpened(), '480');
    session.open(_other);
    await started(tester);
    expect(lastOpened(), '1081');
    await finish(tester);
  });

  testWidgets('auto : une longue coupure fait baisser la qualité', (
    tester,
  ) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 5);
    await freeze(tester, 3);
    expect(session.isWaiting, isTrue);
    expect(lastOpened(), '1080');
    await freeze(tester, 6);
    await started(tester);
    expect(lastOpened(), '720');
    expect(session.notice, 'Connexion lente : qualité moyenne');

    // La connexion est en cause : la chaîne suivante démarre plus bas aussi.
    session.open(_other);
    await started(tester);
    expect(lastOpened(), '481');
    await finish(tester);
  });

  testWidgets('auto : des coupures répétées font baisser la qualité', (
    tester,
  ) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    for (var i = 0; i < 3; i++) {
      await play(tester, 5);
      await freeze(tester, 3);
    }
    await started(tester);
    expect(lastOpened(), '720');
    await finish(tester);
  });

  testWidgets('auto : propose de remonter, sans l’imposer', (tester) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 3);
    await freeze(tester, 9);
    await started(tester);
    await play(tester, 55);
    expect(session.canUpgrade, isFalse);
    await play(tester, 10);
    expect(session.canUpgrade, isTrue);
    expect(lastOpened(), '720');

    session.upgrade();
    await started(tester);
    expect(lastOpened(), '1080');
    expect(session.canUpgrade, isFalse);
    await finish(tester);
  });

  testWidgets('auto : ne relance pas un flux unique sans autre qualité', (
    tester,
  ) async {
    await begin(tester);
    session.open(
      Channel(name: 'Seule', tvgId: 'Seule.fr', sources: [_source(1080)]),
    );
    await started(tester);
    await play(tester, 5);
    await freeze(tester, 12);
    expect(vlc.opened, hasLength(1));
    expect(session.isWaiting, isTrue);
    await play(tester, 70);
    expect(session.canUpgrade, isFalse);
    await finish(tester);
  });

  testWidgets('une qualité choisie n’est jamais modifiée', (tester) async {
    await begin(tester, quality: StreamQuality.high);
    session.open(_tv);
    await started(tester);
    await play(tester, 3);
    await freeze(tester, 12);
    expect(vlc.opened, hasLength(1));
    await finish(tester);
  });

  testWidgets('la pause n’est pas une coupure', (tester) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 3);
    vlc.emit(VlcMediaEventType.paused);
    await freeze(tester, 60);
    expect(session.isWaiting, isFalse);
    expect(vlc.opened, hasLength(1));
    await finish(tester);
  });

  testWidgets('une version en panne laisse la place à une autre', (
    tester,
  ) async {
    await begin(tester);
    session.open(_other);
    await started(tester);
    vlc.emit(VlcMediaEventType.error);
    await tester.pump();
    await started(tester);
    expect(lastOpened(), '481');
    expect(session.failure, isNull);
    vlc.emit(VlcMediaEventType.error);
    await tester.pump();
    expect(session.failure, isNotNull);
    await finish(tester);
  });
}
