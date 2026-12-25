import 'package:material_ui/material_ui.dart';

import '../services/updates.dart';
import '../theme.dart';

/// Propose la nouvelle version, sur l'accueil.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key, required this.updates});

  final Updates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      if (!updates.shouldOffer) return const SizedBox.shrink();
      final update = updates.update!;
      final downloading = updates.status == UpdateStatus.downloading;
      final megabytes = (update.size / (1024 * 1024)).round();
      return Container(
        margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
        decoration: BoxDecoration(
          color: ZColors.active,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Zappio ${update.name} est disponible',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  if (downloading) ...[
                    Text(
                      'Téléchargement : ${(updates.progress * 100).round()} %',
                      style: const TextStyle(color: ZColors.muted),
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: updates.progress,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(4),
                      backgroundColor: ZColors.outline,
                    ),
                    const SizedBox(height: 4),
                  ] else
                    Text(
                      updates.error ??
                          (updates.status == UpdateStatus.ready
                              ? 'Prête à installer'
                              : '$megabytes Mo à télécharger'),
                      style: const TextStyle(color: ZColors.muted),
                    ),
                ],
              ),
            ),
            if (downloading)
              const SizedBox(width: 12)
            else ...[
              TextButton(
                onPressed: updates.install,
                child: Text(
                  updates.status == UpdateStatus.ready
                      ? 'Installer'
                      : 'Mettre à jour',
                ),
              ),
              IconButton(
                tooltip: 'Plus tard',
                icon: const Icon(Icons.close, size: 20),
                onPressed: updates.dismiss,
              ),
            ],
          ],
        ),
      );
    },
  );
}
