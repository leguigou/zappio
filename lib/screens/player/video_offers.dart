import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/player/player_session.dart';
import '../../theme.dart';
import '../../widgets/short_text.dart';

/// Bandeau posé sur la vidéo, sous la barre du haut.
class VideoBanner extends StatelessWidget {
  const VideoBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Container(
      margin: const EdgeInsets.fromLTRB(12, 52, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: ZColors.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    ),
  );
}

class UpgradeOffer extends StatelessWidget {
  const UpgradeOffer({super.key, required this.session});

  final PlayerSession session;

  @override
  Widget build(BuildContext context) => VideoBanner(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Flexible(
          child: Text('Connexion stable : passer en qualité supérieure ?'),
        ),
        TextButton(onPressed: session.upgrade, child: const Text('Passer')),
        IconButton(
          tooltip: 'Garder la qualité actuelle',
          icon: const Icon(Icons.close, size: 20),
          onPressed: session.dismissUpgrade,
        ),
      ],
    ),
  );
}

/// Annonce de l'épisode suivant, qui s'enchaîne sauf refus.
class NextOffer extends StatelessWidget {
  const NextOffer({super.key, required this.session, required this.next});

  final PlayerSession session;
  final Channel next;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final episode = catalog.library.episodeOf(next);
    return Align(
      alignment: session.mode == PlayerMode.fullscreen
          ? const Alignment(0.92, 0.35)
          : Alignment.center,
      child: Container(
        width: 300,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ZColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: ZColors.outline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text(
              'Épisode suivant dans ${session.nextIn} s',
              style: ZText.muted,
            ),
            ShortText(episode?.label ?? next.name, style: ZText.bold16),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: ZColors.surfaceHigh,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: session.refuseNext,
                    child: const Text('Arrêter'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: session.playNext,
                    child: const Text('Lancer'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
