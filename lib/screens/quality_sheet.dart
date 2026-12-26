import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/labels.dart';
import '../services/player_session.dart';
import '../theme.dart';

/// Choix de la qualité, commun à toutes les chaînes, et des versions de la
/// chaîne en cours.
Future<void> showQualitySheet(BuildContext context, PlayerSession session) {
  final sources = session.channel?.sources ?? const <StreamSource>[];
  final own = sources.where((s) => !s.backup).toList();
  final backups = sources.where((s) => s.backup).toList();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) {
      Widget choice(
        String title,
        String? subtitle, {
        required bool selected,
        required VoidCallback onTap,
      }) => ListTile(
        title: Text(title),
        subtitle: subtitle == null
            ? null
            : Text(subtitle, style: const TextStyle(color: ZColors.muted)),
        selected: selected,
        trailing: selected ? const Icon(Icons.check) : null,
        onTap: () {
          Navigator.pop(sheet);
          onTap();
        },
      );
      Widget version(StreamSource source) => choice(
        source.name,
        [
          if (source.height != null) '${source.height}p',
          ...source.notes.map(noteLabel),
        ].join(' · '),
        selected: source == session.source,
        onTap: () => session.playSource(source),
      );
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Heading('Qualité', 'Pour toutes les chaînes'),
            for (final quality in StreamQuality.values)
              choice(
                qualityLabel(quality),
                _explain(quality),
                selected: !session.isPinned && quality == session.quality,
                onTap: () => session.setQuality(quality),
              ),
            if (sources.length > 1) ...[
              const _Heading('Versions', 'Pour cette chaîne seulement'),
              ...own.map(version),
            ],
            if (backups.isNotEmpty) ...[
              const _Heading('Secours', 'Essayés si la chaîne ne marche pas'),
              ...backups.map(version),
            ],
          ],
        ),
      );
    },
  );
}

String _explain(StreamQuality quality) => switch (quality) {
  StreamQuality.auto => 'S’adapte à la connexion',
  StreamQuality.high => 'La meilleure image disponible',
  StreamQuality.medium => '${StreamQuality.mediumHeight}p au maximum',
  StreamQuality.low => 'Économise les données',
};

class _Heading extends StatelessWidget {
  const _Heading(this.title, this.subtitle);

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        Text(subtitle, style: const TextStyle(color: ZColors.muted)),
      ],
    ),
  );
}
