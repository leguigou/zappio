import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/channel.dart';

enum PlayerMode { mini, expanded, fullscreen }

/// Options libVLC propres à une chaîne. Le préfixe `:` les applique au média,
/// comme VLC le fait lui-même pour les lignes `#EXTVLCOPT`.
List<String> vlcOptionsFor(Channel channel) => [
  '--network-caching=2000',
  if (channel.userAgent != null) ':http-user-agent=${channel.userAgent}',
  if (channel.referrer != null) ':http-referrer=${channel.referrer}',
];

/// La lecture en cours, partagée entre la page de lecture et le mini-lecteur.
class PlayerSession extends ChangeNotifier {
  PlayerSession({required this.onOpened});

  /// Appelé à chaque nouvelle chaîne lancée.
  final void Function(Channel channel) onOpened;

  /// Au-delà, on considère que la chaîne ne démarrera pas : beaucoup de
  /// flux morts ne renvoient aucune erreur.
  static const startTimeout = Duration(seconds: 25);

  Channel? _channel;
  VlcPlayerController? _controller;
  PlayerMode _mode = PlayerMode.mini;
  Timer? _startTimer;
  bool _started = false;
  bool _muted = false;
  String? _failure;
  Object? _lastShown;

  Channel? get channel => _channel;
  VlcPlayerController? get controller => _controller;
  PlayerMode get mode => _mode;
  bool get muted => _muted;
  bool get started => _started;

  /// Message à afficher quand la lecture a échoué.
  String? get failure => _failure;
  bool get isPlaying => _controller?.value.isPlaying ?? false;
  bool get isWaiting =>
      _failure == null &&
      (!_started || (_controller?.value.isBuffering ?? false));

  double get aspectRatio {
    final size = _controller?.value.size ?? Size.zero;
    return size.width > 0 && size.height > 0
        ? size.width / size.height
        : 16 / 9;
  }

  void open(Channel channel) {
    if (channel.url != _channel?.url || _failure != null) {
      _release();
      _channel = channel;
      _start();
      onOpened(channel);
    }
    if (_mode == PlayerMode.mini) _mode = PlayerMode.expanded;
    notifyListeners();
  }

  void retry() {
    if (_channel == null) return;
    _release();
    _start();
    notifyListeners();
  }

  /// Arrête la lecture et ferme le lecteur.
  void close() {
    setMode(PlayerMode.mini);
    _release();
    _channel = null;
    _failure = null;
    unawaited(WakelockPlus.disable());
    notifyListeners();
  }

  void setMode(PlayerMode mode) {
    if (mode == _mode) return;
    final wasFullscreen = _mode == PlayerMode.fullscreen;
    _mode = mode;
    if (mode == PlayerMode.fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else if (wasFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const []);
    }
    notifyListeners();
  }

  void togglePlay() {
    if (_failure != null) return retry();
    if (!_started) return;
    unawaited(isPlaying ? _controller!.pause() : _controller!.play());
  }

  void toggleMute() {
    _muted = !_muted;
    if (_started) _applyVolume();
    notifyListeners();
  }

  void _applyVolume() => unawaited(_controller!.setVolume(_muted ? 0 : 100));

  void _start() {
    final channel = _channel!;
    _started = false;
    _failure = null;
    _lastShown = null;
    _controller = VlcPlayerController.network(
      channel.url.toString(),
      options: VlcPlayerOptions(extras: vlcOptionsFor(channel)),
    )..addListener(_onPlayerChanged);
    _startTimer = Timer(startTimeout, () => _fail('La chaîne ne répond pas.'));
    unawaited(WakelockPlus.enable());
  }

  void _onPlayerChanged() {
    final value = _controller!.value;
    if (value.hasError) return _fail('Cette chaîne est indisponible.');
    if (value.isEnded) return _fail('La diffusion est terminée.');
    if (value.isPlaying && !_started) {
      _startTimer?.cancel();
      _started = true;
      if (_muted) _applyVolume();
    }
    // VLC signale la position plusieurs fois par seconde : on ne redessine
    // que si quelque chose de visible a changé.
    final shown = (_started, value.isPlaying, value.isBuffering, value.size);
    if (shown == _lastShown) return;
    _lastShown = shown;
    notifyListeners();
  }

  void _fail(String message) {
    if (_failure != null) return;
    _failure = message;
    _release();
    unawaited(WakelockPlus.disable());
    notifyListeners();
  }

  void _release() {
    _startTimer?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    controller.removeListener(_onPlayerChanged);
    // La vue doit d'abord quitter l'écran : elle écoute encore le lecteur.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_disposeController(controller)),
    );
  }

  /// Le plugin lève une erreur si on libère le lecteur avant la création de
  /// sa vue native (fermeture immédiate) : il n'y a alors rien à libérer.
  static Future<void> _disposeController(VlcPlayerController c) async {
    try {
      await c.dispose();
    } on Object catch (e) {
      debugPrint('Libération du lecteur : $e');
    }
  }

  @override
  void dispose() {
    _release();
    unawaited(WakelockPlus.disable());
    super.dispose();
  }
}
