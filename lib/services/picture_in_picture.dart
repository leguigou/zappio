import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'player_session.dart';

/// Petite fenêtre vidéo par-dessus les autres applications (« Picture in
/// Picture »). Quitter Zappio pendant la lecture l'ouvre automatiquement.
class PictureInPicture {
  PictureInPicture(this._session, {required this.onEnter}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      final active = call.arguments as bool;
      if (active) onEnter();
      _session.inPictureInPicture = active;
    });
    _session.addListener(_update);
  }

  static const _channel = MethodChannel('zappio/pip');

  final PlayerSession _session;

  /// Appelé quand la fenêtre s'ouvre.
  final VoidCallback onEnter;
  (bool, int, int)? _sent;

  /// Prévient Android dès que la lecture commence ou s'arrête : au moment où
  /// l'on quitte l'application, il est trop tard pour le lui dire.
  void _update() {
    final size = _session.controller?.value.size ?? Size.zero;
    final known = size.width > 0 && size.height > 0;
    final state = (
      _session.started && _session.isPlaying && _session.failure == null,
      known ? size.width.round() : 16,
      known ? size.height.round() : 9,
    );
    if (state == _sent) return;
    _sent = state;
    _invoke('allow', {
      'allowed': state.$1,
      'width': state.$2,
      'height': state.$3,
    });
  }

  Future<void> enter() => _invoke('enter');

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Ni Android ni fenêtre flottante : rien à faire.
    } on PlatformException catch (e) {
      debugPrint('Fenêtre flottante : $e');
    }
  }

  void dispose() {
    _session.removeListener(_update);
    _channel.setMethodCallHandler(null);
  }
}
