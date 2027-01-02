import 'package:material_ui/material_ui.dart';

import '../../services/player/player_session.dart';
import '../../widgets/sheets.dart';

/// Choix de la langue et des sous-titres de la vidéo en cours.
Future<void> showTracksSheet(BuildContext context, PlayerSession session) {
  session.tracks.refresh().ignore();
  return showChoiceSheet(
    context,
    (sheet) => [
      // Des sous-titres peuvent apparaître en cours de diffusion.
      ListenableBuilder(
        listenable: session,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (session.tracks.audioTracks.length > 1) ...[
              const SheetHeading('Langue', 'Gardée pour les vidéos suivantes'),
              for (final track in session.tracks.audioTracks)
                SheetChoice(
                  title: track.label,
                  selected: track.id == session.tracks.audioTrack,
                  autofocus: track.id == session.tracks.audioTrack,
                  onTap: () => session.tracks.selectAudio(track),
                ),
            ],
            if (session.tracks.subtitleTracks.isEmpty) ...[
              const SheetHeading(
                'Sous-titres',
                'Cette diffusion n’en propose pas à activer ou à masquer. '
                    'S’il y en a à l’écran, ils font partie de l’image : '
                    'essayez une autre version dans « Qualité ».',
              ),
              if (session.tracks.audioTracks.length < 2)
                ListTile(
                  title: const Text('Fermer'),
                  autofocus: true,
                  onTap: () => Navigator.pop(sheet),
                ),
            ] else ...[
              const SheetHeading(
                'Sous-titres',
                'Gardés pour les vidéos suivantes',
              ),
              SheetChoice(
                title: 'Aucun',
                selected: session.tracks.subtitleTrack < 0,
                autofocus:
                    session.tracks.audioTracks.length < 2 &&
                    session.tracks.subtitleTrack < 0,
                onTap: () => session.tracks.selectSubtitles(null),
              ),
              for (final track in session.tracks.subtitleTracks)
                SheetChoice(
                  title: track.label,
                  selected: track.id == session.tracks.subtitleTrack,
                  autofocus:
                      session.tracks.audioTracks.length < 2 &&
                      track.id == session.tracks.subtitleTrack,
                  onTap: () => session.tracks.selectSubtitles(track),
                ),
            ],
          ],
        ),
      ),
    ],
  );
}
