import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../models/programme.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../theme.dart';

/// Avancement de l'émission en cours.
class ProgrammeProgress extends StatelessWidget {
  const ProgrammeProgress({
    super.key,
    required this.programme,
    this.height = 3,
  });

  final Programme programme;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LinearProgressIndicator(
      value: programme.progressAt(GuideScope.of(context).now()),
      minHeight: height,
      borderRadius: BorderRadius.circular(height),
      backgroundColor: ZColors.outline,
    ),
  );
}

/// Émission en cours et suivante, sur la page de lecture. Ouvre la suite du
/// programme.
class ProgrammeSummary extends StatelessWidget {
  const ProgrammeSummary({super.key, required this.channel});

  final Channel channel;

  @override
  Widget build(BuildContext context) {
    final guide = GuideScope.of(context);
    final current = guide.current(channel);
    if (current == null) return const SizedBox.shrink();
    final next = guide.upcoming(channel, limit: 2).skip(1).firstOrNull;
    const muted = TextStyle(color: ZColors.muted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: ZColors.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showProgrammes(context, channel),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        current.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(timeRange(current), style: muted),
                  ],
                ),
                const SizedBox(height: 8),
                ProgrammeProgress(programme: current, height: 4),
                if (next != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'À ${clock(next.start)} : ${next.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muted,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// L'émission en cours en détail, puis les suivantes.
Future<void> showProgrammes(BuildContext context, Channel channel) {
  final programmes = GuideScope.of(context).upcoming(channel);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text(
          channel.name,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        for (final (index, programme) in programmes.indexed)
          _ProgrammeTile(programme: programme, detailed: index == 0),
      ],
    ),
  );
}

class _ProgrammeTile extends StatelessWidget {
  const _ProgrammeTile({required this.programme, required this.detailed});

  final Programme programme;
  final bool detailed;

  @override
  Widget build(BuildContext context) {
    final details = [?programme.subtitle, ?programme.category].join(' · ');
    final description = programme.description;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 60,
            child: Text(
              clock(programme.start),
              style: TextStyle(
                fontSize: 16,
                color: detailed ? ZColors.lime : ZColors.muted,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  programme.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (details.isNotEmpty)
                  Text(details, style: const TextStyle(color: ZColors.muted)),
                if (detailed && description != null) ...[
                  const SizedBox(height: 6),
                  Text(description),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
