import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../models/programme.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../theme.dart';
import 'logo_image.dart';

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
  final episode = episodeLabel(programme);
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
          if (programme.image case final image?) _Photo(url: image),
          Text(
            programme.title,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
          ),
          Text(
            '${channel.name} · ${dayLabel(programme.start, now)} · '
            '${timeRange(programme)}',
            style: const TextStyle(fontSize: 16, color: ZColors.lime),
          ),
          if (programme.minimumAge != null || episode != null)
            Row(
              spacing: 10,
              children: [
                if (programme.minimumAge case final age?) _AgeBadge(age: age),
                if (episode != null)
                  Expanded(
                    child: Text(episode, style: const TextStyle(fontSize: 16)),
                  ),
              ],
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

/// Photo de l'émission. Disparaît si elle ne se charge pas.
class _Photo extends StatelessWidget {
  const _Photo({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Image(
      image: LogoImage(url, maxSize: 1280, photo: true),
      frameBuilder: (_, child, frame, _) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(color: ZColors.surfaceHigh, child: child),
          ),
        ),
      ),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    ),
  );
}

/// Âge conseillé, comme la pastille affichée à la télévision.
class _AgeBadge extends StatelessWidget {
  const _AgeBadge({required this.age});

  final int age;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Déconseillé aux moins de $age ans',
    excludeSemantics: true,
    child: Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white,
      ),
      child: Text(
        '-$age',
        style: const TextStyle(
          color: Colors.black,
          fontSize: 14,
          fontWeight: FontWeight.w800,
        ),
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
