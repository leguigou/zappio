import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/labels.dart';
import '../../services/player/player_session.dart';
import '../../services/catalog/video_library.dart';
import '../../theme.dart';
import '../../widgets/channel_widgets.dart';
import '../../widgets/programme_widgets.dart';
import '../../widgets/short_text.dart';
import '../../widgets/video_widgets.dart';

enum _Zap { mine, similar }

/// Sous la vidéo : le programme et les autres chaînes, ou les autres vidéos.
class PlayerDetails extends StatefulWidget {
  const PlayerDetails({
    super.key,
    required this.session,
    required this.channel,
    required this.onSearch,
  });

  final PlayerSession session;
  final Channel channel;
  final VoidCallback onSearch;

  @override
  State<PlayerDetails> createState() => _PlayerDetailsState();
}

class _PlayerDetailsState extends State<PlayerDetails> {
  late _Zap _zap = context.catalog.favoriteChannels().isEmpty
      ? _Zap.similar
      : _Zap.mine;

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final catalog = context.catalog;
    final isVideo = catalog.isVideo(channel);
    final duration = isVideo ? catalog.durationOf(channel) : null;
    final episode = catalog.library.episodeOf(channel);
    final channels = switch (_zap) {
      _Zap.mine => catalog.favoriteChannels(),
      _Zap.similar => context.availability.shown(catalog.similarTo(channel)),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ShortText(
                      catalog.library.titleOf(channel),
                      style: ZText.heavy30,
                    ),
                    ShortText(
                      isVideo
                          ? [
                              if (episode == null)
                                ...channel.categories.map(categoryLabel)
                              else
                                episode.label,
                              if (duration != null) videoLength(duration),
                            ].join(' · ')
                          : channelDetails(channel),
                      style: ZText.muted16,
                    ),
                  ],
                ),
              ),
              FavoriteButton(channel, size: 32),
            ],
          ),
        ),
        if (isVideo)
          Expanded(
            child: _MoreVideos(session: widget.session, video: channel),
          )
        else ...[
          ProgrammeSummary(channel: channel),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: _ZapTab(
                          label: 'Mes chaînes',
                          selected: _zap == _Zap.mine,
                          onTap: () => setState(() => _zap = _Zap.mine),
                        ),
                      ),
                      Flexible(
                        child: _ZapTab(
                          label: 'Similaires',
                          selected: _zap == _Zap.similar,
                          onTap: () => setState(() => _zap = _Zap.similar),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Rechercher',
                  iconSize: 28,
                  icon: const Icon(Icons.search),
                  onPressed: widget.onSearch,
                ),
              ],
            ),
          ),
          Expanded(
            child: channels.isEmpty
                ? Center(
                    child: Text(
                      _zap == _Zap.mine
                          ? 'Aucun favori pour l’instant.'
                          : 'Aucune chaîne similaire.',
                      style: ZText.muted,
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemExtent: ChannelRow.height,
                    itemCount: channels.length,
                    itemBuilder: (_, index) => ChannelRow(
                      channel: channels[index],
                      active: channels[index].key == channel.key,
                      onTap: () => widget.session.open(channels[index]),
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}

/// Les épisodes de la série, ou les vidéos de la même catégorie.
class _MoreVideos extends StatelessWidget {
  const _MoreVideos({required this.session, required this.video});

  final PlayerSession session;
  final Channel video;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final library = catalog.library;
    final show = library.showOf(video);
    final current = library.episodeOf(video);
    final shelf = library.shelves
        .where(
          (s) =>
              s.items.any((i) => i is SingleVideo && i.video.key == video.key),
        )
        .firstOrNull;
    final (title, videos) = show != null
        ? (
            'Saison ${current!.season}',
            [
              for (final episode in show.episodes)
                if (episode.season == current.season) episode.video,
            ],
          )
        : (
            shelf == null ? '' : 'Dans ${shelf.name}',
            [
              for (final item in shelf?.items ?? const <LibraryItem>[])
                if (item is SingleVideo && item.video.key != video.key)
                  item.video,
            ],
          );
    if (videos.isEmpty) return const SizedBox.shrink();
    // Le même format que ce rayon dans l'onglet Vidéos.
    final poster = catalog.usesPosters(
      show == null ? shelf!.items : videos.map(SingleVideo.new),
    );
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 20),
      itemCount: videos.length + 1,
      itemBuilder: (_, index) => index == 0
          ? Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
              child: Text(title, style: ZText.bold20),
            )
          : VideoRow(
              video: videos[index - 1],
              poster: poster,
              active: videos[index - 1].key == video.key,
              onTap: () => session.open(videos[index - 1]),
            ),
    );
  }
}

class _ZapTab extends StatelessWidget {
  const _ZapTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 4,
              color: selected ? ZColors.lime : Colors.transparent,
            ),
          ),
        ),
        child: ShortText(
          label,
          style: TextStyle(
            fontSize: 18,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : ZColors.muted,
          ),
        ),
      ),
    ),
  );
}
