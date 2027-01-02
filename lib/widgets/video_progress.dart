import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:material_ui/material_ui.dart';

import '../services/labels.dart';
import '../services/player/player_session.dart';
import '../theme.dart';

/// Avancement d'une vidéo enregistrée, à faire glisser pour se déplacer.
class VideoProgress extends StatefulWidget {
  const VideoProgress({
    super.key,
    required this.session,
    required this.controller,
    required this.onActivity,
  });

  final PlayerSession session;
  final VlcPlayerController controller;

  /// Un déplacement est en cours : les commandes doivent rester.
  final VoidCallback onActivity;

  @override
  State<VideoProgress> createState() => _VideoProgressState();
}

class _VideoProgressState extends State<VideoProgress> {
  static const _time = TextStyle(
    fontSize: 13,
    fontFeatures: [FontFeature.tabularFigures()],
    shadows: [Shadow(blurRadius: 8, color: Colors.black)],
  );

  /// Instant visé pendant le glissé, en secondes.
  double? _dragged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.controller,
    builder: (context, value, _) {
      final total = value.duration.inSeconds.toDouble();
      if (total <= 0) return const SizedBox.shrink();
      final seconds = (_dragged ?? value.position.inSeconds.toDouble()).clamp(
        0.0,
        total,
      );
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(playTime(Duration(seconds: seconds.round())), style: _time),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: ZColors.lime,
                  inactiveTrackColor: Colors.white30,
                  thumbColor: ZColors.lime,
                  disabledActiveTrackColor: ZColors.lime,
                  disabledInactiveTrackColor: Colors.white30,
                  disabledThumbColor: ZColors.lime,
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 16,
                  ),
                ),
                child: Slider(
                  max: total,
                  value: seconds,
                  semanticFormatterCallback: (value) =>
                      playTime(Duration(seconds: value.round())),
                  // Certains serveurs ne savent pas envoyer la suite d'un
                  // fichier : la barre ne fait alors qu'informer.
                  onChanged: widget.session.canSeek
                      ? (value) {
                          widget.onActivity();
                          setState(() => _dragged = value);
                        }
                      : null,
                  onChangeEnd: (value) {
                    widget.session.seek(Duration(seconds: value.round()));
                    setState(() => _dragged = null);
                  },
                ),
              ),
            ),
            Text(playTime(value.duration), style: _time),
          ],
        ),
      );
    },
  );
}
