import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_vlc_player_platform_interface/flutter_vlc_player_platform_interface.dart';

/// Remplace libVLC dans les tests : note ce qu'on lui demande et permet de
/// simuler ses événements.
class FakeVlc extends VlcPlayerPlatform {
  final opened = <({String uri, List<String> options})>[];
  final disposed = <int>[];
  final volumes = <int>[];
  final _events = <int, StreamController<VlcMediaEvent>>{};
  int _nextId = 0;

  final sought = <Duration>[];
  bool seekable = true;

  void emit(
    VlcMediaEventType type, {
    bool? isPlaying,
    Duration? position,
    Duration? duration,
  }) => _events.values.last.add(
    VlcMediaEvent(
      mediaEventType: type,
      isPlaying: isPlaying,
      position: position,
      duration: duration,
    ),
  );

  @override
  Future<void> init() async {}

  @override
  Widget buildView(
    PlatformViewCreatedCallback onPlatformViewCreated, {
    bool virtualDisplay = true,
  }) => _FakeView(onCreated: () => onPlatformViewCreated(_nextId++));

  @override
  Future<void> create({
    required int viewId,
    required String uri,
    required DataSourceType type,
    String? package,
    bool? autoPlay,
    HwAcc? hwAcc,
    VlcPlayerOptions? options,
  }) async {
    opened.add((uri: uri, options: options?.get() ?? const []));
    _events[viewId] = StreamController();
  }

  @override
  Stream<VlcMediaEvent> mediaEventsFor(int viewId) => _events[viewId]!.stream;

  @override
  Stream<VlcRendererEvent> rendererEventsFor(int viewId) =>
      const Stream.empty();

  @override
  Future<void> setVolume(int viewId, int volume) async => volumes.add(volume);

  @override
  Future<bool?> isSeekable(int viewId) async => seekable;

  @override
  Future<void> seekTo(int viewId, Duration position) async =>
      sought.add(position);

  @override
  Future<void> play(int viewId) async {}

  @override
  Future<void> pause(int viewId) async {}

  @override
  Future<void> setPlaybackSpeed(int viewId, double speed) async {}

  @override
  Future<void> dispose(int viewId) async => disposed.add(viewId);
}

class _FakeView extends StatefulWidget {
  const _FakeView({required this.onCreated});
  final VoidCallback onCreated;

  @override
  State<_FakeView> createState() => _FakeViewState();
}

class _FakeViewState extends State<_FakeView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onCreated());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
