import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/channel.dart';
import '../services/labels.dart';

/// Options libVLC propres à une chaîne. Le préfixe `:` les applique au média,
/// comme VLC le fait lui-même pour les lignes `#EXTVLCOPT`.
List<String> vlcOptionsFor(Channel channel) => [
  '--network-caching=2000',
  if (channel.userAgent != null) ':http-user-agent=${channel.userAgent}',
  if (channel.referrer != null) ':http-referrer=${channel.referrer}',
];

/// Lecture plein écran d'une chaîne avec libVLC.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.channel});

  final Channel channel;

  /// Au-delà, on considère que la chaîne ne démarrera pas : beaucoup de
  /// flux morts ne renvoient aucune erreur.
  static const startTimeout = Duration(seconds: 25);

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late VlcPlayerController _controller;
  Timer? _startTimer;
  bool _started = false;
  String? _failure;
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    unawaited(WakelockPlus.enable());
    _open();
  }

  @override
  void dispose() {
    _close();
    unawaited(WakelockPlus.disable());
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _open() {
    _started = false;
    _failure = null;
    _controller = VlcPlayerController.network(
      widget.channel.url.toString(),
      options: VlcPlayerOptions(extras: vlcOptionsFor(widget.channel)),
    )..addListener(_onPlayerChanged);
    _startTimer = Timer(PlayerScreen.startTimeout, () {
      _fail('La chaîne ne répond pas.');
    });
  }

  void _close() {
    _startTimer?.cancel();
    _controller.removeListener(_onPlayerChanged);
    unawaited(_release(_controller));
  }

  /// Le plugin lève une erreur si on libère le lecteur avant la création de
  /// sa vue native (retour immédiat) : il n'y a alors rien à libérer.
  static Future<void> _release(VlcPlayerController controller) async {
    try {
      await controller.dispose();
    } on Object catch (e) {
      debugPrint('Libération du lecteur : $e');
    }
  }

  void _onPlayerChanged() {
    final value = _controller.value;
    if (value.hasError) {
      _fail('Cette chaîne est indisponible.');
    } else if (value.isEnded) {
      _fail('La diffusion est terminée.');
    } else if (value.isPlaying && !_started) {
      _startTimer?.cancel();
      setState(() {
        _started = true;
        _showControls = false;
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  void _fail(String message) {
    if (!mounted || _failure != null) return;
    _startTimer?.cancel();
    setState(() => _failure = message);
  }

  void _retry() {
    _close();
    setState(_open);
  }

  void _togglePlay() {
    unawaited(
      _controller.value.isPlaying ? _controller.pause() : _controller.play(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final value = _controller.value;
    final size = value.size;
    final failed = _failure != null;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _showControls = !_showControls),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!failed)
              Center(
                child: VlcPlayer(
                  // Une nouvelle vue native par tentative.
                  key: ObjectKey(_controller),
                  controller: _controller,
                  aspectRatio: size.width > 0 && size.height > 0
                      ? size.width / size.height
                      : 16 / 9,
                ),
              ),
            if (failed)
              _buildFailure(_failure!)
            else if (!_started || value.isBuffering)
              const Center(child: CircularProgressIndicator()),
            if (_showControls || failed) _buildTopBar(),
            if (_showControls && _started && !failed)
              Align(
                alignment: Alignment.bottomCenter,
                child: SafeArea(
                  child: IconButton.filled(
                    iconSize: 40,
                    tooltip: value.isPlaying ? 'Pause' : 'Lecture',
                    icon: Icon(
                      value.isPlaying ? Icons.pause : Icons.play_arrow,
                    ),
                    onPressed: _togglePlay,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Align(
      alignment: Alignment.topCenter,
      child: ColoredBox(
        color: Colors.black54,
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              const BackButton(color: Colors.white),
              Expanded(
                child: Text(
                  widget.channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 18),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFailure(String message) {
    final notes = widget.channel.notes.map(noteLabel).join(' · ');
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          const Icon(Icons.tv_off, size: 56, color: Colors.white70),
          Text(message, style: const TextStyle(color: Colors.white)),
          if (notes.isNotEmpty)
            Text(notes, style: const TextStyle(color: Colors.white70)),
          FilledButton(onPressed: _retry, child: const Text('Réessayer')),
        ],
      ),
    );
  }
}
