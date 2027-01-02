import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/player/player_session.dart';
import '../../theme.dart';
import '../../widgets/short_text.dart';
import 'player_details.dart';
import 'video_buttons.dart';
import 'video_surface.dart';

/// Le lecteur sous ses trois formes : page, plein écran et mini-lecteur.
///
/// La vidéo reste le même widget dans les trois cas et change seulement de
/// place : recréer la vue native couperait la lecture.
class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.session,
    required this.onSearch,
    required this.onDiagnostic,
    required this.onPictureInPicture,
  });

  static const miniHeight = 68.0;
  static const miniMargin = 10.0;

  final PlayerSession session;
  final VoidCallback onSearch;
  final VoidCallback onDiagnostic;
  final VoidCallback onPictureInPicture;

  @override
  Widget build(BuildContext context) {
    final channel = session.channel!;
    final mode = session.inPictureInPicture
        ? PlayerMode.fullscreen
        : session.mode;
    final top = MediaQuery.paddingOf(context).top;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final videoHeight = (size.width * 9 / 16).clamp(0.0, size.height * 0.6);
        final video = switch (mode) {
          PlayerMode.fullscreen => Offset.zero & size,
          PlayerMode.expanded => Rect.fromLTWH(0, top, size.width, videoHeight),
          PlayerMode.mini => Rect.fromLTWH(
            miniMargin + 8,
            size.height - miniMargin - miniHeight + 10,
            (miniHeight - 20) * 16 / 9,
            miniHeight - 20,
          ),
        };
        return Stack(
          children: [
            if (mode == PlayerMode.mini)
              Positioned(
                left: miniMargin,
                right: miniMargin,
                bottom: miniMargin,
                height: miniHeight,
                child: _MiniBar(
                  session: session,
                  channel: channel,
                  videoWidth: video.width,
                ),
              )
            else
              Positioned.fill(
                child: Material(
                  color: mode == PlayerMode.fullscreen
                      ? Colors.black
                      : ZColors.background,
                  child: mode == PlayerMode.fullscreen
                      ? null
                      : Padding(
                          padding: EdgeInsets.only(top: top + videoHeight),
                          child: PlayerDetails(
                            session: session,
                            channel: channel,
                            onSearch: onSearch,
                          ),
                        ),
                ),
              ),
            Positioned.fromRect(
              key: const ValueKey('video'),
              rect: video,
              child: VideoSurface(
                session: session,
                channel: channel,
                onDiagnostic: onDiagnostic,
                onPictureInPicture: onPictureInPicture,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MiniBar extends StatelessWidget {
  const _MiniBar({
    required this.session,
    required this.channel,
    required this.videoWidth,
  });

  final PlayerSession session;
  final Channel channel;

  /// Place laissée à la vidéo, dessinée par-dessus.
  final double videoWidth;

  @override
  Widget build(BuildContext context) => Material(
    color: ZColors.surfaceHigh,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: ZColors.outline, width: 0.8),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => session.setMode(PlayerMode.expanded),
      child: Row(
        children: [
          SizedBox(width: videoWidth + 20),
          if (session.isPlaying) ...[
            const Icon(Icons.graphic_eq, color: ZColors.lime),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShortText(
                  context.catalog.library.titleOf(channel),
                  style: ZText.semi17,
                ),
                if (context.catalog.library.episodeOf(channel)?.label ??
                        context.guide.current(channel)?.title
                    case final detail?)
                  ShortText(detail, style: ZText.muted),
              ],
            ),
          ),
          PlayButton(session: session, size: 30),
          IconButton(
            tooltip: 'Arrêter',
            icon: const Icon(Icons.close),
            onPressed: session.close,
          ),
        ],
      ),
    ),
  );
}
