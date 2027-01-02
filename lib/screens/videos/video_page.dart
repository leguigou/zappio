import 'dart:math';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/labels.dart';
import '../../services/video_library.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/channel_widgets.dart';
import '../../widgets/video_widgets.dart';
import 'video_grid.dart';
import 'video_routes.dart';

const _pageTitle = TextStyle(
  fontSize: 30,
  height: 1.15,
  fontWeight: FontWeight.w800,
);
const _pageDetail = TextStyle(fontSize: 16, color: ZColors.muted);
final _bigButton = FilledButton.styleFrom(
  minimumSize: const Size.fromHeight(52),
  textStyle: const TextStyle(
    fontFamily: 'Figtree',
    fontSize: 17,
    fontWeight: FontWeight.w700,
  ),
);

/// Fiche d'une vidéo, suivie des rayons où elle se trouve.
class VideoPage extends StatelessWidget {
  const VideoPage({super.key, required this.onPlay, required this.video});

  final PlayVideo onPlay;
  final Channel video;

  /// Les rayons de la vidéo, et ce qu'ils contiennent d'autre.
  List<(Shelf, List<LibraryItem>)> _shelves(VideoLibrary library) {
    final names = video.categories.map(categoryLabel);
    bool isVideo(LibraryItem i) => i is SingleVideo && i.video.key == video.key;
    return [
      for (final shelf in library.shelves)
        if (names.isEmpty
            ? shelf.items.any(isVideo)
            : names.contains(shelf.name))
          (shelf, [...shelf.items.where((i) => !isVideo(i))]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final position = catalog.positionOf(video);
    final progress = catalog.progressOf(video);
    final height = video.sources.first.height;
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        _Banner(item: SingleVideo(video), favorite: video),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(video.name, style: _pageTitle),
              const SizedBox(height: 6),
              Text(
                videoDetails(
                  catalog,
                  video,
                  quality: height == null ? null : '${height}p',
                ),
                style: _pageDetail,
              ),
              const SizedBox(height: 14),
              if (position != null) ...[
                if (progress != null) WatchedBar(progress),
                const SizedBox(height: 8),
                DefaultTextStyle.merge(
                  style: const TextStyle(fontSize: 14, color: ZColors.muted),
                  child: Row(
                    children: [
                      Expanded(child: Text('Arrêtée à ${playTime(position)}')),
                      Text(timeLeft(catalog, video) ?? ''),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              FilledButton.icon(
                style: _bigButton,
                onPressed: () => onPlay(video),
                icon: const Icon(Icons.play_arrow),
                label: Text(position == null ? 'Regarder' : 'Reprendre'),
              ),
              if (position != null) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: _bigButton.copyWith(
                    backgroundColor: const WidgetStatePropertyAll(
                      ZColors.surfaceHigh,
                    ),
                    foregroundColor: const WidgetStatePropertyAll(Colors.white),
                  ),
                  onPressed: () => onPlay(video, fromStart: true),
                  icon: const Icon(Icons.replay),
                  label: const Text('Depuis le début'),
                ),
              ],
            ],
          ),
        ),
        for (final (shelf, items) in _shelves(catalog.library))
          if (items.isNotEmpty)
            ShelfRail(
              shelf: shelf,
              title: 'Dans ${shelf.name}',
              items: items,
              onPlay: onPlay,
            ),
      ],
    );
  }
}

/// Fiche d'une série : ses saisons et leurs épisodes.
class ShowPage extends StatefulWidget {
  const ShowPage({super.key, required this.onPlay, required this.show});

  final PlayVideo onPlay;
  final Show show;

  @override
  State<ShowPage> createState() => _ShowPageState();
}

class _ShowPageState extends State<ShowPage> {
  /// Saison choisie ; sinon celle de l'épisode à regarder.
  int? _season;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final show = catalog.library.showNamed(widget.show.name) ?? widget.show;
    final resume = catalog.resumeOf(show);
    final season = show.seasons.contains(_season) ? _season! : resume.season;
    final videos = [for (final e in show.episodesOf(season)) e.video];
    final poster = catalog.usesPosters(videos.map(SingleVideo.new));
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _Banner(item: show, favorite: show.episodes.first.video),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(show.name, style: _pageTitle),
                const SizedBox(height: 4),
                Text(showDetails(show), style: _pageDetail),
                const SizedBox(height: 14),
                FilledButton.icon(
                  style: _bigButton,
                  onPressed: () => widget.onPlay(resume.video),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(
                    '${catalog.isStarted(show) ? 'Reprendre' : 'Regarder'} '
                    '${resume.code}',
                  ),
                ),
                const SizedBox(height: 14),
              ],
            ),
          ),
        ),
        if (show.seasons.length > 1)
          SliverToBoxAdapter(
            child: PillRow(
              children: [
                for (final value in show.seasons)
                  PillChip(
                    selected: value == season,
                    onTap: () => setState(() => _season = value),
                    child: Text('Saison $value'),
                  ),
              ],
            ),
          ),
        const SliverPadding(padding: EdgeInsets.only(top: 8)),
        SliverList.builder(
          itemCount: videos.length,
          itemBuilder: (_, index) => VideoRow(
            video: videos[index],
            poster: poster,
            onTap: () => widget.onPlay(videos[index]),
          ),
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
      ],
    );
  }
}

/// Grande image en haut d'une fiche, avec retour et favori.
class _Banner extends StatelessWidget {
  const _Banner({required this.item, required this.favorite});

  final LibraryItem item;

  /// Ce que le cœur met en favori. Une série n'a pas de clé à elle : son
  /// premier épisode la représente.
  final Channel favorite;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final size = MediaQuery.sizeOf(context);
    final poster = catalog.isPoster(item);
    // Sur un écran large, l'image ne doit pas repousser les boutons.
    final height = poster
        ? min(size.width * 1.1, size.height * 0.5)
        : (size.width * 9 / 16 + 20).clamp(160.0, size.height * 0.45);
    VideoImage image({bool fill = false}) => VideoImage(
      url: item.image,
      name: item.name,
      size: max(size.width, height),
      fill: fill,
    );
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster)
            // L'affiche, plus bas, sur un fond flou à ses couleurs.
            ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Opacity(opacity: 0.55, child: image(fill: true)),
              ),
            )
          else
            image(),
          const Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: 0.4,
              widthFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [ZColors.background, Color(0x00060607)],
                  ),
                ),
              ),
            ),
          ),
          if (poster)
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 16),
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: image(),
                    ),
                  ),
                ),
              ),
            ),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _round(
                    IconButton(
                      tooltip: 'Retour',
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                  _round(FavoriteButton(favorite)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _round(Widget button) => Material(
    color: ZColors.background.withValues(alpha: 0.7),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: button,
  );
}
