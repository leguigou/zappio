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

/// Tout le programme à venir de la chaîne, jour par jour.
Future<void> showProgrammes(BuildContext context, Channel channel) {
  final guide = GuideScope.of(context);
  final programmes = guide.upcoming(channel);
  final now = guide.now();
  String day(int index) => dayLabel(programmes[index].start, now);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => ListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      itemCount: programmes.length + 1,
      itemBuilder: (_, position) {
        if (position == 0) {
          return Text(
            channel.name,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          );
        }
        final index = position - 1;
        final tile = _ProgrammeTile(
          programme: programmes[index],
          detailed: index == 0,
          onTap: () => showProgramme(context, channel, programmes[index]),
        );
        if (index == 0 || day(index) == day(index - 1)) return tile;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                day(index),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            tile,
          ],
        );
      },
    ),
  );
}

/// Détail d'une émission. [onWatch] propose de la regarder si elle passe en ce
/// moment.
Future<void> showProgramme(
  BuildContext context,
  Channel channel,
  Programme programme, {
  VoidCallback? onWatch,
}) {
  final now = GuideScope.read(context).now();
  final airing = !programme.start.isAfter(now) && programme.stop.isAfter(now);
  final details = [?programme.subtitle, ?programme.category].join(' · ');
  const muted = TextStyle(fontSize: 16, color: ZColors.muted);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(
            programme.title,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
          Text(
            '${channel.name} · ${dayLabel(programme.start, now)} · '
            '${timeRange(programme)}',
            style: const TextStyle(fontSize: 16, color: ZColors.lime),
          ),
          if (details.isNotEmpty) Text(details, style: muted),
          Text(
            programme.description ?? 'Pas de résumé pour cette émission.',
            style: programme.description == null
                ? muted
                : const TextStyle(fontSize: 16),
          ),
          if (airing && onWatch != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  onWatch();
                },
                icon: const Icon(Icons.play_arrow),
                label: const Text('Regarder'),
              ),
            ),
        ],
      ),
    ),
  );
}

class _ProgrammeTile extends StatelessWidget {
  const _ProgrammeTile({
    required this.programme,
    required this.detailed,
    required this.onTap,
  });

  final Programme programme;
  final bool detailed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final details = [?programme.subtitle, ?programme.category].join(' · ');
    final description = programme.description;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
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
      ),
    );
  }
}
