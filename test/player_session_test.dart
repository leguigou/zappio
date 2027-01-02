import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:flutter_vlc_player_platform_interface/flutter_vlc_player_platform_interface.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/player/picture_check.dart';
import 'package:zappio/services/player/player_session.dart';
import 'package:zappio/services/player/track_selection.dart';
import 'package:zappio/services/player/time_shift.dart';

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

class _FakeShift extends ChangeNotifier implements TimeShift {
  @override
  bool ready = false;
  @override
  String? stopped;
  @override
  Uri get url => Uri.parse('http://127.0.0.1:1/copie.ts');
  bool disposed = false;

  void set({bool? ready, String? stopped}) {
    this.ready = ready ?? this.ready;
    this.stopped = stopped;
    notifyListeners();
  }

  @override
  Future<void> start() async {}

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final vlc = FakeVlc();
  VlcPlayerPlatform.instance = vlc;
  late PlayerSession session;
  late Duration position;
  late _FakeShift shift;
  final positions = <Duration?>[];
  final chosen = <(String?, String?)>[];

  setUp(() {
    vlc.opened.clear();
    vlc.sought.clear();
    vlc.seekable = true;
    positions.clear();
    chosen.clear();
    vlc
      ..audio = {}
      ..subtitles = {}
      ..audioTrack = 1
      ..subtitleTrack = -1;
    position = Duration.zero;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async => const StandardMessageCodec().encodeMessage([null]),
        );
  });

  String lastOpened() => vlc.opened.last.uri.split('/').last;

  Future<void> begin(
    WidgetTester tester, {
    StreamQuality? quality,
    Future<Uri?> Function(StreamSource, StreamQuality)? findPicture,
    bool recorded = false,
    Duration? saved,
    String? savedAudio,
    String? savedSubtitles,
  }) async {
    session = PlayerSession(
      onOpened: (_) {},
      quality: quality ?? StreamQuality.auto,
      findPicture: findPicture,
      isRecorded: (_) async => recorded,
      savedPosition: (_) => saved,
      onPosition: (_, position) => positions.add(position),
      savedAudio: savedAudio,
      savedSubtitles: savedSubtitles,
      onTracksChosen: (audio, subtitles) => chosen.add((audio, subtitles)),
      newTimeShift: (_, _) => shift = _FakeShift(),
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

  testWidgets('langue et sous-titres : choisis, puis retrouvés', (
    tester,
  ) async {
    vlc.audio = {1: 'Track 1 - [English]', 2: 'Track 2 - [French]'};
    await begin(tester);
    session.open(_tv);
    await started(tester);
    expect(session.tracks.audioTracks.map((t) => t.label), [
      'Anglais',
      'Français',
    ]);
    expect(session.tracks.audioTrack, 1);
    session.tracks.selectAudio(session.tracks.audioTracks.last);
    expect(vlc.audioTrack, 2);

    // Des sous-titres découverts en cours de lecture.
    vlc.subtitles = {4: 'Track 1 - [French]'};
    await play(tester, 7);
    session.tracks.selectSubtitles(session.tracks.subtitleTracks.single);
    expect(vlc.subtitleTrack, 4);
    expect(chosen.last, ('Français', 'Français'));

    // Chaîne suivante, dont les numéros diffèrent.
    vlc
      ..audio = {7: 'Track 1 - [English]', 8: 'VFF - [French]'}
      ..subtitles = {9: 'Forced - [French]', 10: 'Track 2 - [French]'}
      ..audioTrack = 7
      ..subtitleTrack = -1;
    session.open(_other);
    await started(tester);
    await tester.pump();
    expect(vlc.audioTrack, 8);
    expect(vlc.subtitleTrack, 10);

    // « Aucun » est retenu aussi, et rien ne le contredit ensuite.
    session.tracks.selectSubtitles(null);
    await play(tester, 7);
    expect(vlc.subtitleTrack, -1);
    expect(chosen.last.$2, TrackSelection.none);
    await finish(tester);
  });

  testWidgets('langue enregistrée : appliquée au lancement, sinon laissée', (
    tester,
  ) async {
    vlc.audio = {1: 'Track 1 - [English]', 2: 'Track 2 - [French]'};
    await begin(tester, savedAudio: 'Français', savedSubtitles: 'Allemand');
    session.open(_tv);
    await started(tester);
    await tester.pump();
    expect(vlc.audioTrack, 2);
    expect(vlc.subtitleTrack, -1);
    vlc
      ..audio = {1: 'Track 1'}
      ..audioTrack = 1;
    session.open(_other);
    await started(tester);
    await tester.pump();
    expect(vlc.audioTrack, 1);
    expect(session.tracks.audioTracks, hasLength(1));
    expect(session.tracks.subtitleTracks, isEmpty);
    await finish(tester);
  });

  testWidgets('image illisible : une autre qualité, ou le dire', (
    tester,
  ) async {
    final hls = Channel(
      name: 'M6',
      sources: [
        StreamSource(name: 'M6', url: Uri.parse('https://a.invalid/m.m3u8')),
      ],
    );
    var answer = Completer<Uri?>();
    await begin(tester, findPicture: (_, _) => answer.future);
    session.open(hls);
    await started(tester);
    expect(vlc.opened, hasLength(1));
    answer.complete(Uri.parse('https://a.invalid/540.m3u8'));
    await started(tester);
    expect(lastOpened(), '540.m3u8');
    expect(vlc.opened, hasLength(2));
    expect(session.notice, startsWith('Image absente'));

    // Une réponse arrivée après un changement de chaîne ne compte plus.
    answer = Completer();
    session.retry();
    await started(tester);
    session.open(_tv);
    answer.complete(Uri.parse('https://a.invalid/540.m3u8'));
    await started(tester);
    expect(lastOpened(), '1080');

    answer = Completer()..completeError(const NoPicture());
    session.open(hls);
    await started(tester);
    expect(session.failure, 'Cette chaîne n’envoie pas d’image.');
    await finish(tester);
  });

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

  test('VLC part de la meilleure image permise, sauf en qualité basse', () {
    const best = ':adaptive-logic=highest';
    expect(StreamQuality.auto.vlcOptions, [best]);
    expect(StreamQuality.high.vlcOptions, [best]);
    expect(StreamQuality.medium.vlcOptions, [best, ':adaptive-maxheight=720']);
    expect(StreamQuality.low.vlcOptions, [':adaptive-logic=lowest']);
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

  /// VLC annonce la position et la durée d'une vidéo de dix minutes.
  Future<void> watch(WidgetTester tester, int from, int seconds) async {
    for (var i = 1; i <= seconds; i++) {
      vlc.emit(
        VlcMediaEventType.timeChanged,
        isPlaying: true,
        position: Duration(seconds: from + i),
        duration: const Duration(minutes: 10),
      );
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('vidéo : se déplacer, faire une pause, aller au bout', (
    tester,
  ) async {
    await begin(tester, recorded: true);
    session.open(_other);
    await started(tester);
    expect(session.isVideo, isFalse);
    await watch(tester, 0, 60);
    expect(session.isVideo && session.canSeek, isTrue);

    session.seekBy(const Duration(seconds: 10));
    session.seekBy(const Duration(seconds: 10));
    session.seek(const Duration(hours: 1));
    session.seek(const Duration(seconds: 300));
    expect(vlc.sought.map((d) => d.inSeconds), [70, 80, 600, 300]);
    await watch(tester, 300, 3);

    // Une pause ordinaire, sans copie ni retard sur le direct.
    session.togglePlay();
    vlc.emit(VlcMediaEventType.paused);
    await tester.pump(const Duration(seconds: 40));
    expect(session.isPaused, isFalse);
    expect(session.behind, isNull);
    expect(positions.last, const Duration(seconds: 303));
    session.togglePlay();
    expect(vlc.opened, hasLength(1));

    // Changer de qualité garde l'endroit.
    session.setQuality(StreamQuality.low);
    expect(session.isFinished, isFalse);
    await started(tester);
    expect(vlc.opened.last.options, contains(':start-time=303'));

    await watch(tester, 590, 5);
    vlc.emit(VlcMediaEventType.ended);
    await tester.pump();
    expect(session.isFinished, isTrue);
    expect(session.failure, isNull);
    expect(session.isWaiting, isFalse);
    expect(positions.last, isNull);

    session.togglePlay();
    await started(tester);
    expect(session.isFinished, isFalse);
    expect(vlc.opened.last.options.join(), isNot(contains('start-time')));
  });

  testWidgets('vidéo : reprend où elle s’était arrêtée', (tester) async {
    await begin(tester, recorded: true, saved: const Duration(seconds: 200));
    vlc.seekable = false;
    session.open(_other);
    await started(tester);
    expect(vlc.opened.last.options, contains(':start-time=200'));
    expect(session.notice, 'Reprise à 3:20');
    await watch(tester, 200, 5);
    // Le serveur ne permet pas de se déplacer.
    expect(session.isVideo, isTrue);
    expect(session.canSeek, isFalse);

    // Coupée en route : ce n'est pas la fin.
    vlc.emit(VlcMediaEventType.ended);
    await tester.pump();
    expect(session.isFinished, isFalse);
    session.close();
    expect(session.channel, isNull);
  });

  testWidgets('un direct qui annonce une durée reste un direct', (
    tester,
  ) async {
    await begin(tester);
    session.open(_other);
    await started(tester);
    await watch(tester, 0, 60);
    expect(session.isVideo, isFalse);
    session.seekBy(const Duration(seconds: 10));
    expect(vlc.sought, isEmpty);
    expect(positions, isEmpty);
    session.setQuality(StreamQuality.low);
    await started(tester);
    expect(vlc.opened.last.options.join(), isNot(contains('start-time')));
    await watch(tester, 0, 2);
    session.togglePlay();
    vlc.emit(VlcMediaEventType.paused);
    await tester.pump();
    expect(session.isPaused, isTrue);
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

  /// Met en pause depuis le lecteur, puis attend.
  Future<void> pause(WidgetTester tester, int seconds) async {
    session.togglePlay();
    vlc.emit(VlcMediaEventType.paused);
    await tester.pump();
    await freeze(tester, seconds);
  }

  testWidgets('longue pause : reprend dans la copie, puis au direct', (
    tester,
  ) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 3);
    await pause(tester, 90);
    shift.set(ready: true);
    expect(session.isPaused, isTrue);
    expect(session.pauseStatus, contains('gardée'));
    expect(session.behind, const Duration(seconds: 90));
    // VLC perd le direct pendant ce temps : sans importance.
    vlc.emit(VlcMediaEventType.error);
    await tester.pump();
    expect(session.failure, isNull);

    session.togglePlay();
    await started(tester);
    expect(lastOpened(), 'copie.ts');
    expect(session.isPaused, isFalse);
    await play(tester, 70);
    // Le retard reste le même, et une image figée ne relance pas le direct.
    expect(session.behind!.inSeconds, inInclusiveRange(90, 92));
    expect(session.canUpgrade, isFalse);
    await freeze(tester, 10);
    expect(lastOpened(), 'copie.ts');
    // Une deuxième pause garde la même copie.
    await play(tester, 1);
    final first = shift;
    await pause(tester, 30);
    session.togglePlay();
    expect(identical(shift, first), isTrue);
    vlc.emit(VlcMediaEventType.playing);
    await play(tester, 1);
    expect(session.behind!.inSeconds, greaterThan(115));

    // Copie épuisée : retour au direct, sans message d'erreur.
    vlc.emit(VlcMediaEventType.ended);
    await tester.pump();
    await started(tester);
    expect(lastOpened(), isNot('copie.ts'));
    expect(session.failure, isNull);
    expect(session.behind, isNull);
    expect(first.disposed, isTrue);
    await finish(tester);
  });

  testWidgets('courte pause : VLC reprend seul', (tester) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 3);
    await pause(tester, 3);
    shift.set(ready: true);
    session.togglePlay();
    await tester.pump();
    expect(vlc.opened, hasLength(1));
    expect(shift.disposed, isTrue);
    await finish(tester);
  });

  testWidgets('sans copie possible, la pause ramène au direct', (tester) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 3);
    await pause(tester, 60);
    shift.set(stopped: 'Wi-Fi seulement');
    expect(session.pauseStatus, 'Wi-Fi seulement');
    session.togglePlay();
    await started(tester);
    expect(vlc.opened, hasLength(2));
    expect(lastOpened(), isNot('copie.ts'));
    expect(shift.disposed, isTrue);
    await finish(tester);
  });

  testWidgets('changer de chaîne ou fermer efface la copie', (tester) async {
    await begin(tester);
    session.open(_tv);
    await started(tester);
    await play(tester, 1);
    await pause(tester, 10);
    final first = shift;
    session.open(_other);
    await started(tester);
    expect(first.disposed, isTrue);
    expect(session.behind, isNull);
    await play(tester, 1);
    await pause(tester, 10);
    session.close();
    expect(shift.disposed, isTrue);
    await finish(tester);
  });

  testWidgets('épisodes : enchaînement, refus et reprise du début', (
    tester,
  ) async {
    Channel episode(int n) => Channel(
      name: 'Lune S01E0$n',
      isVideo: true,
      sources: [
        StreamSource(
          name: 'Lune',
          url: Uri.parse('https://example.invalid/$n.mp4'),
        ),
      ],
    );
    final [one, two, three] = [episode(1), episode(2), episode(3)];
    final watched = <String>[];
    final positions = {two.key: const Duration(minutes: 5)};
    final session = PlayerSession(
      onOpened: (_) {},
      savedPosition: (video) => positions[video.key],
      onWatched: (video) => watched.add(video.name),
      nextOf: (video) => switch (video.name) {
        'Lune S01E01' => two,
        'Lune S01E02' => three,
        _ => null,
      },
    );
    addTearDown(session.dispose);
    Widget view() => Directionality(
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
    );
    Future<void> at(Duration position) async {
      vlc.emit(
        VlcMediaEventType.timeChanged,
        isPlaying: true,
        position: position,
        duration: const Duration(minutes: 40),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> begins() async {
      await tester.pump();
      await tester.pump();
      vlc.emit(
        VlcMediaEventType.playing,
        duration: const Duration(minutes: 40),
      );
      await tester.pump();
    }

    await tester.pumpWidget(view());
    vlc.opened.clear();
    session.open(one);
    session.setMode(PlayerMode.mini);
    await begins();
    await at(const Duration(minutes: 39));
    expect(session.next, isNull);
    await at(const Duration(minutes: 39, seconds: 52));
    expect(session.next, two);
    expect(session.nextIn, 8);
    session.playNext();
    await begins();
    // Le mini-lecteur le reste, et l'épisode reprend où il en était.
    expect(session.mode, PlayerMode.mini);
    expect(session.channel, two);
    expect(watched, ['Lune S01E01']);
    expect(vlc.opened.last.options, contains(':start-time=300'));

    session.open(two, fromStart: true);
    await begins();
    expect(vlc.opened, hasLength(3));
    expect(
      vlc.opened.last.options.where((o) => o.startsWith(':start-time')),
      isEmpty,
    );
    await at(const Duration(minutes: 39, seconds: 55));
    session.refuseNext();
    expect(session.next, isNull);
    vlc.emit(VlcMediaEventType.ended);
    await tester.pump();
    expect(session.channel, two);
    expect(session.isFinished, isTrue);
    expect(watched, ['Lune S01E01', 'Lune S01E02']);
    session.close();
    await tester.pump();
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
