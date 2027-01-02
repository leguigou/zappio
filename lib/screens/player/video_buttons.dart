import 'package:material_ui/material_ui.dart';

import '../../services/player/player_session.dart';

/// Garde les commandes lisibles sur une image claire.
const videoShadow = [Shadow(blurRadius: 8, color: Colors.black)];

/// Commande posée sur la vidéo.
class VideoButton extends StatelessWidget {
  const VideoButton(
    this.tooltip,
    this.icon, {
    super.key,
    required this.onPressed,
    this.size = 28,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: Icon(icon, shadows: videoShadow),
    iconSize: size,
    color: Colors.white,
    onPressed: onPressed,
  );
}

/// Lecture, pause, ou nouvel essai.
class PlayButton extends StatelessWidget {
  const PlayButton({super.key, required this.session, required this.size});

  final PlayerSession session;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (tooltip, icon) = session.failure != null
        ? ('Réessayer', Icons.refresh)
        : session.isFinished
        ? ('Lecture', Icons.replay)
        : session.isPlaying
        ? ('Pause', Icons.pause)
        : ('Lecture', Icons.play_arrow);
    return VideoButton(
      tooltip,
      icon,
      size: size,
      onPressed: session.togglePlay,
    );
  }
}
