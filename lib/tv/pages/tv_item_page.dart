import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/catalog.dart';
import '../../services/video_library.dart';
import '../../theme.dart';
import '../../widgets/video_widgets.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';

/// Fiche : l'image à gauche, le titre et les commandes à droite.
class TvItemPage extends StatefulWidget {
  const TvItemPage({super.key, required this.item, required this.nav});

  final LibraryItem item;
  final TvNav nav;

  @override
  State<TvItemPage> createState() => _TvItemPageState();
}

class _TvItemPageState extends State<TvItemPage> {
  int? _season;

  Catalog get _catalog => context.catalog;

  @override
  Widget build(BuildContext context) {
    final item = switch (widget.item) {
      Show(:final name) => _catalog.library.showNamed(name) ?? widget.item,
      final single => single,
    };
    final poster = _catalog.isPoster(item);
    final width = poster ? 250.0 : 340.0;
    return Padding(
      padding: tvMargin.copyWith(bottom: 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 36,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              width: width,
              height: poster ? width * 1.5 : width * 9 / 16,
              child: VideoImage(
                url: item.image,
                name: item.name,
                size: poster ? width * 1.5 : width,
              ),
            ),
          ),
          Expanded(
            child: switch (item) {
              SingleVideo(:final video) => _buildVideo(video),
              Show() => _buildShow(item),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(String name, String detail) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(
        name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 36,
          height: 1.15,
          fontWeight: FontWeight.w800,
        ),
      ),
      Text(detail, style: const TextStyle(fontSize: 18, color: ZColors.muted)),
      const SizedBox(height: 8),
    ],
  );

  Widget _buildVideo(Channel video) {
    final position = _catalog.positionOf(video);
    final progress = _catalog.progressOf(video);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(video.name, videoDetails(_catalog, video)),
        if (progress != null) ...[
          SizedBox(width: 320, child: WatchedBar(progress)),
          const SizedBox(height: 8),
          Text(
            timeLeft(_catalog, video) ?? '',
            style: const TextStyle(fontSize: 16, color: ZColors.muted),
          ),
          const SizedBox(height: 16),
        ],
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            TvPill(
              icon: Icons.play_arrow,
              text: position == null ? 'Regarder' : 'Reprendre',
              selected: true,
              autofocus: true,
              onTap: () => widget.nav.play(video),
            ),
            if (position != null)
              TvPill(
                icon: Icons.replay,
                text: 'Depuis le début',
                onTap: () => widget.nav.play(video, fromStart: true),
              ),
            _buildFavorite(video),
          ],
        ),
      ],
    );
  }

  Widget _buildFavorite(Channel video) {
    final favorite = _catalog.isFavorite(video);
    return TvPill(
      icon: favorite ? Icons.favorite : Icons.favorite_border,
      text: favorite ? 'Retirer des favoris' : 'Favori',
      onTap: () => _catalog.toggleFavorite(video),
    );
  }

  Widget _buildShow(Show show) {
    final resume = _catalog.resumeOf(show);
    final seasons = show.seasons;
    final season = seasons.contains(_season) ? _season! : resume.season;
    final videos = [for (final e in show.episodesOf(season)) e.video];
    final poster = _catalog.usesPosters(videos.map(SingleVideo.new));
    return ListView(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
      children: [
        _buildHeader(show.name, showDetails(show)),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            TvPill(
              icon: Icons.play_arrow,
              text:
                  '${_catalog.isStarted(show) ? 'Reprendre' : 'Regarder'} '
                  '${resume.code}',
              selected: true,
              autofocus: true,
              onTap: () => widget.nav.play(resume.video),
            ),
            _buildFavorite(show.episodes.first.video),
            if (seasons.length > 1)
              for (final value in seasons)
                TvPill(
                  text: 'Saison $value',
                  selected: value == season,
                  onTap: () => setState(() => _season = value),
                ),
          ],
        ),
        const SizedBox(height: 14),
        for (final video in videos)
          Padding(
            key: ValueKey(video.key),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: TvButton(
              scale: 1.01,
              onTap: () => widget.nav.play(video),
              // Seul l'aspect compte : c'est le bouton qui agit.
              builder: (_, focused) => IgnorePointer(
                child: ExcludeFocus(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: VideoRow(video: video, poster: poster, onTap: () {}),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
