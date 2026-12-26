import 'package:material_ui/material_ui.dart';

import '../services/player_session.dart';
import '../widgets/choice_sheet.dart';

/// Choix de la langue et des sous-titres de la vidéo en cours.
Future<void> showTracksSheet(BuildContext context, PlayerSession session) {
  session.refreshTracks().ignore();
  return showChoiceSheet(
    context,
    (sheet) => [
      // Des sous-titres peuvent apparaître en cours de diffusion.
      ListenableBuilder(
        listenable: session,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (session.audioTracks.length > 1) ...[
              const SheetHeading('Langue', 'Gardée pour les vidéos suivantes'),
              for (final track in session.audioTracks)
                SheetChoice(
                  title: track.label,
                  selected: track.id == session.audioTrack,
                  autofocus: track.id == session.audioTrack,
                  onTap: () => session.selectAudio(track),
                ),
            ],
            if (session.subtitleTracks.isEmpty) ...[
              const SheetHeading(
                'Sous-titres',
                'Cette diffusion n’en propose pas à activer ou à masquer. '
                    'S’il y en a à l’écran, ils font partie de l’image : '
                    'essayez une autre version dans « Qualité ».',
              ),
              if (session.audioTracks.length < 2)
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
                selected: session.subtitleTrack < 0,
                autofocus:
                    session.audioTracks.length < 2 && session.subtitleTrack < 0,
                onTap: () => session.selectSubtitles(null),
              ),
              for (final track in session.subtitleTracks)
                SheetChoice(
                  title: track.label,
                  selected: track.id == session.subtitleTrack,
                  autofocus:
                      session.audioTracks.length < 2 &&
                      track.id == session.subtitleTrack,
                  onTap: () => session.selectSubtitles(track),
                ),
            ],
          ],
        ),
      ),
    ],
  );
}
