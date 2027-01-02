import 'package:material_ui/material_ui.dart';

import '../../scope.dart';
import '../../services/device.dart';
import '../../services/labels.dart';
import '../../services/search.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/programme_widgets.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';
import 'tv_rails.dart';

/// Recherche dans les chaînes, les vidéos et le guide TV à la fois.
class TvSearchPage extends StatefulWidget {
  const TvSearchPage({super.key, required this.nav});

  final TvNav nav;

  @override
  State<TvSearchPage> createState() => _TvSearchPageState();
}

class _TvSearchPageState extends State<TvSearchPage> {
  String _query = '';

  Future<void> _ask() async {
    final query = await askOnTv(
      title: 'Chaîne, film, émission…',
      action: 'Rechercher',
      initial: _query,
    );
    if (query != null && mounted) setState(() => _query = query);
  }

  @override
  Widget build(BuildContext context) {
    final results = SearchResults.of(
      _query,
      catalog: context.catalog,
      guide: context.guide,
      availability: context.availability,
    );
    final channels = results.channels.take(maxRail).toList();
    final broadcasts = results.broadcasts;
    return ListView(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tvMargin.left),
          child: Row(
            spacing: 24,
            children: [
              const TvTitle('Recherche'),
              TvPill(
                icon: Icons.search,
                text: _query.isEmpty ? 'Chaîne, film, émission…' : _query,
                selected: _query.isNotEmpty,
                autofocus: true,
                onTap: _ask,
              ),
            ],
          ),
        ),
        if (results.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: EmptyState(
              icon: _query.isEmpty ? Icons.search : Icons.search_off,
              message: _query.isEmpty
                  ? 'Appuyez sur OK pour écrire votre recherche.'
                  : _query.length < 2
                  ? 'Écrivez au moins deux lettres.'
                  : 'Rien ne correspond à « $_query ».',
            ),
          ),
        if (channels.isNotEmpty)
          TvChannelRail('Chaînes', channels, nav: widget.nav),
        if (results.videos.isNotEmpty)
          TvVideoRail('Vidéos', results.videos, nav: widget.nav),
        if (broadcasts.isNotEmpty)
          TvRail(
            title: 'À la télé',
            height: 124,
            keys: [
              for (final (:channel, :programme) in broadcasts)
                '${channel.key} ${programme.start}',
            ],
            itemBuilder: (index) => _BroadcastCard(
              broadcast: broadcasts[index],
              onWatch: () => widget.nav.play(
                broadcasts[index].channel,
                list: {
                  for (final (:channel, programme: _) in broadcasts)
                    channel.key: channel,
                }.values.toList(),
              ),
            ),
          ),
      ],
    );
  }
}

class _BroadcastCard extends StatelessWidget {
  const _BroadcastCard({required this.broadcast, required this.onWatch});

  final Broadcast broadcast;
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context) {
    final (:channel, :programme) = broadcast;
    final now = context.guide.now();
    return SizedBox(
      width: 300,
      child: TvButton(
        onTap: () =>
            showProgramme(context, channel, programme, onWatch: onWatch),
        builder: (_, focused) => Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: focused ? ZColors.surfaceHigh : ZColors.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  [programme.title, ?programme.subtitle].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                channel.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
              Text(
                broadcastTime(programme, now),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  color: programme.start.isAfter(now)
                      ? ZColors.muted
                      : ZColors.lime,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
