import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../models/programme.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/programme_widgets.dart';
import 'playlist_actions.dart';

const _logoWidth = 84.0;
const _rowHeight = 68.0;
const _pixelsPerMinute = 3.4;

/// Programme TV en grille : une ligne par chaîne, le temps de gauche à droite.
///
/// À recréer à chaque ouverture : la grille part du début de la journée et
/// s'ouvre sur l'heure actuelle.
class ProgrammeTab extends StatefulWidget {
  const ProgrammeTab({super.key, required this.catalog, required this.onPlay});

  final Catalog catalog;
  final ValueChanged<Channel> onPlay;

  @override
  State<ProgrammeTab> createState() => _ProgrammeTabState();
}

class _ProgrammeTabState extends State<ProgrammeTab> {
  static const _moments = {
    'Soirée': (20, 45),
    'Matin': (7, 0),
    'Midi': (12, 0),
    'Après-midi': (14, 0),
  };

  late final Guide _guide;
  late final _Timeline _timeline;
  late final ScrollController _scroll;

  @override
  void initState() {
    super.initState();
    _guide = GuideScope.read(context);
    final now = _guide.now();
    _timeline = _Timeline(now);
    _scroll = ScrollController(initialScrollOffset: _timeline.offsetNear(now));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _goTo(DateTime time) {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(
      min(_timeline.offsetNear(time), _scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
    );
  }

  /// Heure au bord gauche de la grille.
  DateTime get _shown => _timeline.timeAt(
    _scroll.hasClients ? _scroll.offset : _scroll.initialScrollOffset,
  );

  /// Change de jour en gardant l'heure affichée.
  void _goToDay(DateTime day) {
    final shown = _shown.add(_Timeline.margin);
    _goTo(DateTime(day.year, day.month, day.day, shown.hour, shown.minute));
  }

  void _goToMoment((int, int) moment) {
    final day = _shown.add(_Timeline.margin);
    _goTo(DateTime(day.year, day.month, day.day, moment.$1, moment.$2));
  }

  @override
  Widget build(BuildContext context) {
    final guide = GuideScope.of(context);
    final covered = guide.covered(widget.catalog.playlist!.channels);
    final channels = [
      ...covered.where(widget.catalog.isFavorite),
      ...AvailabilityScope.of(context)
          .shown(covered.where((c) => !widget.catalog.isFavorite(c)).toList()),
    ];
    final end = guide.end;
    return Stack(
      children: [
        const BrandGlow(),
        SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TabTitle('Programme TV'),
              if (channels.isEmpty || end == null)
                Expanded(child: _buildEmpty(guide))
              else ...[
                ListenableBuilder(
                  listenable: _scroll,
                  builder: (context, _) => _buildDays(end),
                ),
                const SizedBox(height: 10),
                PillRow(
                  children: [
                    PillChip(
                      onTap: () => _goTo(guide.now()),
                      child: const Text('Maintenant'),
                    ),
                    for (final MapEntry(:key, :value) in _moments.entries)
                      PillChip(
                        onTap: () => _goToMoment(value),
                        child: Text(key),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(child: _buildGrid(channels, guide.now(), end)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDays(DateTime end) {
    final shown = _shown.add(_Timeline.margin);
    return PillRow(
      children: [
        for (final day in _timeline.daysUntil(end))
          PillChip(
            selected: day.day == shown.day && day.month == shown.month,
            onTap: () => _goToDay(day),
            child: Text(dayLabel(day, _guide.now())),
          ),
      ],
    );
  }

  Widget _buildGrid(List<Channel> channels, DateTime now, DateTime end) =>
      LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: max(
              constraints.maxWidth,
              _logoWidth + _timeline.position(end),
            ),
            child: Column(
              children: [
                _Hours(
                  scroll: _scroll,
                  timeline: _timeline,
                  width: constraints.maxWidth,
                ),
                Expanded(
                  child: ListView.builder(
                    primary: false,
                    padding: const EdgeInsets.only(bottom: 16),
                    itemExtent: _rowHeight,
                    itemCount: channels.length,
                    itemBuilder: (_, index) => _ChannelLine(
                      channel: channels[index],
                      scroll: _scroll,
                      timeline: _timeline,
                      width: constraints.maxWidth,
                      now: now,
                      onPlay: widget.onPlay,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _buildEmpty(Guide guide) => EmptyState(
    icon: Icons.calendar_month_outlined,
    message: guide.end == null
        ? 'Le programme TV n’est pas encore téléchargé.'
        : 'Aucune de vos chaînes n’est dans le guide TV, qui couvre les '
              'chaînes françaises de la TNT.',
    action: guide.end != null
        ? null
        : FilledButton(
            onPressed: () => runLoading(
              context,
              guide.refresh,
              failure: 'Le guide TV n’a pas pu être téléchargé.',
            ),
            child: const Text('Télécharger le programme'),
          ),
  );
}

/// Correspondance entre l'heure et la position dans la grille.
class _Timeline {
  _Timeline(DateTime now) : origin = DateTime(now.year, now.month, now.day);

  /// Temps laissé visible avant l'heure demandée.
  static const margin = Duration(minutes: 15);

  final DateTime origin;

  double position(DateTime time) =>
      time.difference(origin).inSeconds / 60 * _pixelsPerMinute;

  DateTime timeAt(double offset) =>
      origin.add(Duration(seconds: (offset / _pixelsPerMinute * 60).round()));

  double offsetNear(DateTime time) => max(0, position(time.subtract(margin)));

  List<DateTime> daysUntil(DateTime end) => [
    for (
      var day = origin;
      day.isBefore(end);
      day = DateTime(day.year, day.month, day.day + 1)
    )
      day,
  ];
}

/// Heures, avec le jour affiché dans le coin.
class _Hours extends StatelessWidget {
  const _Hours({
    required this.scroll,
    required this.timeline,
    required this.width,
  });

  final ScrollController scroll;
  final _Timeline timeline;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 30,
    child: ListenableBuilder(
      listenable: scroll,
      builder: (context, _) {
        const step = 30 * _pixelsPerMinute;
        final offset = scroll.offset;
        return Stack(
          children: [
            for (
              var i = max(0, (offset / step).floor());
              i * step < offset + width;
              i++
            )
              Positioned(
                left: _logoWidth + i * step + 4,
                child: Text(
                  clock(timeline.timeAt(i * step)),
                  style: const TextStyle(color: ZColors.muted),
                ),
              ),
            Positioned(
              left: offset,
              top: 0,
              bottom: 0,
              width: _logoWidth,
              child: const ColoredBox(color: ZColors.background),
            ),
          ],
        );
      },
    ),
  );
}

/// Ligne d'une chaîne. Seules les émissions visibles sont construites.
class _ChannelLine extends StatelessWidget {
  const _ChannelLine({
    required this.channel,
    required this.scroll,
    required this.timeline,
    required this.width,
    required this.now,
    required this.onPlay,
  });

  final Channel channel;
  final ScrollController scroll;
  final _Timeline timeline;
  final double width;
  final DateTime now;
  final ValueChanged<Channel> onPlay;

  @override
  Widget build(BuildContext context) {
    final programmes = GuideScope.of(context)
        .upcoming(channel, from: timeline.origin);
    return ListenableBuilder(
      listenable: scroll,
      builder: (context, logo) {
        final offset = scroll.offset;
        final nowAt = timeline.position(now);
        return Stack(
          children: [
            for (final programme in programmes)
              if (timeline.position(programme.stop) > offset &&
                  timeline.position(programme.start) < offset + width)
                _buildProgramme(context, programme, offset),
            if (nowAt > offset)
              Positioned(
                left: _logoWidth + nowAt,
                top: 0,
                bottom: 0,
                width: 2,
                // Translucide : elle passe sur les titres.
                child: IgnorePointer(
                  child: ColoredBox(color: ZColors.lime.withValues(alpha: 0.4)),
                ),
              ),
            Positioned(
              left: offset,
              top: 0,
              bottom: 0,
              width: _logoWidth,
              child: logo!,
            ),
          ],
        );
      },
      child: Semantics(
        button: true,
        label: 'Regarder ${channel.name}',
        excludeSemantics: true,
        onTap: () => onPlay(channel),
        child: Material(
          color: ZColors.background,
          child: InkWell(
            onTap: () => onPlay(channel),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
              child: ChannelLogo(channel: channel, width: 58),
            ),
          ),
        ),
      ),
    );
  }

  /// Une émission commencée avant le bord garde son titre visible.
  Widget _buildProgramme(
    BuildContext context,
    Programme programme,
    double offset,
  ) {
    final left = max(timeline.position(programme.start), offset);
    final blockWidth = max(0.0, timeline.position(programme.stop) - left - 3);
    final over = !programme.stop.isAfter(now);
    final airing = !over && !programme.start.isAfter(now);
    return Positioned(
      left: _logoWidth + left,
      top: 3,
      bottom: 3,
      width: blockWidth,
      child: Material(
        color: airing ? ZColors.active : ZColors.surface,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showProgramme(
            context,
            channel,
            programme,
            onWatch: () => onPlay(channel),
          ),
          child: blockWidth < 36
              ? Semantics(label: programme.title)
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        programme.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: over ? ZColors.muted : null,
                        ),
                      ),
                      if (blockWidth > 60)
                        Text(
                          clock(programme.start),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 13,
                            color: airing ? ZColors.lime : ZColors.muted,
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
