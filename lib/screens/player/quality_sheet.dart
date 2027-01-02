import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../services/labels.dart';
import '../../services/player/player_session.dart';
import '../../widgets/sheets.dart';

/// Choix de la qualité, commun à toutes les chaînes, et des versions de la
/// chaîne en cours.
Future<void> showQualitySheet(BuildContext context, PlayerSession session) {
  final sources = session.channel?.sources ?? const <StreamSource>[];
  final own = sources.where((s) => !s.backup).toList();
  final backups = sources.where((s) => s.backup).toList();
  Widget version(StreamSource source) => SheetChoice(
    title: source.name,
    subtitle: [
      if (source.height != null) '${source.height}p',
      ...source.notes.map(noteLabel),
    ].join(' · '),
    selected: source == session.source,
    onTap: () => session.playSource(source),
  );
  return showChoiceSheet(
    context,
    (_) => [
      const SheetHeading('Qualité', 'Pour toutes les chaînes'),
      for (final quality in StreamQuality.values)
        SheetChoice(
          title: qualityLabel(quality),
          subtitle: _explain(quality),
          selected: !session.isPinned && quality == session.quality,
          autofocus: quality == session.quality,
          onTap: () => session.setQuality(quality),
        ),
      if (sources.length > 1) ...[
        const SheetHeading('Versions', 'Pour cette chaîne seulement'),
        ...own.map(version),
      ],
      if (backups.isNotEmpty) ...[
        const SheetHeading('Secours', 'Essayés si la chaîne ne marche pas'),
        ...backups.map(version),
      ],
    ],
  );
}

String _explain(StreamQuality quality) => switch (quality) {
  StreamQuality.auto => 'S’adapte à la connexion',
  StreamQuality.high => 'La meilleure image disponible',
  StreamQuality.medium => '${StreamQuality.mediumHeight}p au maximum',
  StreamQuality.low => 'Économise les données',
};
