import 'dart:math';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/catalog.dart';
import '../services/labels.dart';
import '../services/video_library.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/video_widgets.dart';

typedef PlayVideo = void Function(Channel video, {bool fromStart});

/// La bibliothèque : les vidéos enregistrées des playlists.
///
/// Elle a sa propre navigation, pour garder la barre d'onglets et le
/// mini-lecteur quand on ouvre une fiche.
class VideosTab extends StatelessWidget {
  const VideosTab({
    super.key,
    required this.catalog,
    required this.navigator,
    required this.onPlay,
    required this.onSearch,
  });

  final Catalog catalog;
  final GlobalKey<NavigatorState> navigator;
  final PlayVideo onPlay;
  final VoidCallback onSearch;

  /// Ouvre la fiche d'une vidéo ou d'une série par-dessus la page en cours.
  static void openItem(
    BuildContext context,
    Catalog catalog,
    PlayVideo onPlay,
    LibraryItem item,
  ) => Navigator.push(
    context,
    _route(switch (item) {
      Show() => _ShowPage(catalog: catalog, onPlay: onPlay, show: item),
      SingleVideo(:final video) => _VideoPage(
        catalog: catalog,
        onPlay: onPlay,
        video: video,
      ),
    }),
  );

  /// Ouvre une grille de vidéos par-dessus la page en cours.
  static void openItems(
    BuildContext context,
    Catalog catalog,
    PlayVideo onPlay, {
    required String title,
    required List<LibraryItem> Function() items,
  }) => Navigator.push(
    context,
    _route(
      _GridPage(catalog: catalog, onPlay: onPlay, title: title, items: items),
    ),
  );

  /// Montre les vidéos d'une seule source.
  static void showVideos(
    NavigatorState navigator,
    Catalog catalog,
    PlayVideo onPlay, {
    required String title,
    required List<Channel> Function() videos,
  }) => navigator
    ..popUntil((route) => route.isFirst)
    ..push(
      _route(
        _GridPage(
          catalog: catalog,
          onPlay: onPlay,
          title: title,
          items: () => catalog.library.itemsOf(videos()),
        ),
      ),
    );

  @override
  Widget build(BuildContext context) =>
      // Le bouton retour est géré par `Shell`, qui connaît aussi le lecteur.
      NotificationListener<NavigationNotification>(
        onNotification: (_) => true,
        child: Navigator(
          key: navigator,
          onGenerateRoute: (_) => _route(
            _HomePage(catalog: catalog, onPlay: onPlay, onSearch: onSearch),
          ),
        ),
      );
}

Route<void> _route(Widget page) => MaterialPageRoute(
  builder: (_) => Material(color: ZColors.background, child: page),
);

/// Une page de la bibliothèque, tenue à jour avec le catalogue.
abstract class _Page extends StatelessWidget {
  const _Page({required this.catalog, required this.onPlay});

  final Catalog catalog;
  final PlayVideo onPlay;

  VideoLibrary get library => catalog.library;

  Widget buildPage(BuildContext context);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: catalog,
    builder: (context, _) => buildPage(context),
  );

  void open(BuildContext context, LibraryItem item) =>
      VideosTab.openItem(context, catalog, onPlay, item);

  void openShelf(BuildContext context, Shelf shelf) => _push(
    context,
    _GridPage(
      catalog: catalog,
      onPlay: onPlay,
      title: shelf.name,
      items: () =>
          library.shelves
              .where((s) => s.name == shelf.name)
              .firstOrNull
              ?.items ??
          const [],
    ),
  );

  void _push(BuildContext context, Widget page) =>
      Navigator.push(context, _route(page));

  /// Rangée de vignettes à faire défiler.
  Widget rail(BuildContext context, List<LibraryItem> items) {
    final poster = catalog.usesPosters(items);
    return _Rail(
      children: [
        for (final item in items.take(20))
          VideoCard(
            item: item,
            catalog: catalog,
            width: poster ? 120 : 168,
            poster: poster,
            onTap: () => open(context, item),
          ),
      ],
    );
  }

  Widget grid(BuildContext context, List<LibraryItem> items) {
    final poster = catalog.usesPosters(items);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          const gap = 12.0;
          final columns = poster
              ? (constraints.crossAxisExtent / 150).ceil().clamp(3, 12)
              : (constraints.crossAxisExtent / 220).ceil().clamp(2, 8);
          final width =
              (constraints.crossAxisExtent - gap * (columns - 1)) / columns;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: VideoCard.heightFor(
                context,
                width,
                poster: poster,
              ),
              crossAxisSpacing: gap,
              mainAxisSpacing: 14,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) => VideoCard(
              item: items[index],
              catalog: catalog,
              width: width,
              poster: poster,
              onTap: () => open(context, items[index]),
            ),
          );
        },
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: children,
    ),
  );
}

/// Titre d'une rangée, avec « Tout voir » si elle ne montre pas tout.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.onSeeAll});

  final String text;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 20, right: 8, top: 10),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
          ),
          if (onSeeAll != null)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: ZColors.muted),
              onPressed: onSeeAll,
              child: const Row(
                children: [Text('Tout voir'), Icon(Icons.chevron_right)],
              ),
            ),
        ],
      ),
    ),
  );
}

class _HomePage extends _Page {
  const _HomePage({
    required super.catalog,
    required super.onPlay,
    required this.onSearch,
  });

  final VoidCallback onSearch;

  @override
  Widget buildPage(BuildContext context) {
    final shelves = library.shelves;
    final started = catalog.inProgress;
    final startedPosters = catalog.usesPosters(started.map(SingleVideo.new));
    final favorites = library.itemsOf(catalog.favoriteVideos);
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: TabTitle(
              'Vidéos',
              action: IconButton(
                tooltip: 'Rechercher',
                iconSize: 28,
                icon: const Icon(Icons.search),
                onPressed: onSearch,
              ),
            ),
          ),
          if (shelves.length > 1)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: shelves.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) => index == 0
                      ? PillChip(
                          onTap: () => VideosTab.openItems(
                            context,
                            catalog,
                            onPlay,
                            title: 'Toutes les vidéos',
                            items: () => library.itemsOf(library.videos),
                          ),
                          child: const Text('Tout'),
                        )
                      : PillChip(
                          onTap: () => openShelf(context, shelves[index - 1]),
                          child: Text(shelves[index - 1].name),
                        ),
                ),
              ),
            ),
          if (started.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionTitle('Reprendre')),
            SliverToBoxAdapter(
              child: _Rail(
                children: [
                  for (final video in started.take(20))
                    VideoCard(
                      item: SingleVideo(video),
                      catalog: catalog,
                      width: startedPosters ? 140 : 232,
                      poster: startedPosters,
                      resume: true,
                      onTap: () => onPlay(video),
                    ),
                ],
              ),
            ),
          ],
          if (favorites.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionTitle('Mes favoris')),
            SliverToBoxAdapter(child: rail(context, favorites)),
          ],
          // Une seule catégorie : autant tout montrer.
          if (shelves.length == 1) ...[
            SliverToBoxAdapter(child: SectionTitle(shelves.single.name)),
            grid(context, shelves.single.items),
          ] else
            SliverList.builder(
              itemCount: shelves.length,
              itemBuilder: (context, index) {
                final shelf = shelves[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionTitle(
                      shelf.name,
                      onSeeAll: () => openShelf(context, shelf),
                    ),
                    rail(context, shelf.items),
                  ],
                );
              },
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
        ],
      ),
    );
  }
}

/// Barre du haut d'une page ouverte depuis l'accueil.
class _PageBar extends StatelessWidget {
  const _PageBar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 12, 8, 8),
    child: Row(
      spacing: 4,
      children: [
        IconButton(
          tooltip: 'Retour',
          iconSize: 26,
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        Expanded(child: child),
      ],
    ),
  );
}

class _GridPage extends StatefulWidget {
  const _GridPage({
    required this.catalog,
    required this.onPlay,
    required this.title,
    required this.items,
  });

  final Catalog catalog;
  final PlayVideo onPlay;
  final String title;
  final List<LibraryItem> Function() items;

  @override
  State<_GridPage> createState() => _GridPageState();
}

class _GridPageState extends State<_GridPage> {
  bool _byName = false;

  @override
  Widget build(BuildContext context) => _Grid(
    catalog: widget.catalog,
    onPlay: widget.onPlay,
    header: Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
    ),
    items: () {
      final items = widget.items();
      if (!_byName) return items;
      final names = {for (final item in items) item: normalize(item.name)};
      return [...items]..sort((a, b) => names[a]!.compareTo(names[b]!));
    },
    action: TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: Colors.white),
      onPressed: () => setState(() => _byName = !_byName),
      icon: const Icon(Icons.sort, size: 20),
      label: Text(_byName ? 'De A à Z' : 'Ordre de la liste'),
    ),
  );
}

class _Grid extends _Page {
  const _Grid({
    required super.catalog,
    required super.onPlay,
    required this.header,
    required this.items,
    this.action,
  });

  final Widget header;
  final List<LibraryItem> Function() items;
  final Widget? action;

  @override
  Widget buildPage(BuildContext context) {
    final items = this.items();
    final shows = items.whereType<Show>().length;
    final videos = items.length - shows;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _PageBar(child: header),
          if (items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          if (videos > 0)
                            '${thousands(videos)} '
                                'vidéo${videos > 1 ? 's' : ''}',
                          if (shows > 0)
                            '${thousands(shows)} série${shows > 1 ? 's' : ''}',
                        ].join(' · '),
                        style: const TextStyle(color: ZColors.muted),
                      ),
                    ),
                    ?action,
                  ],
                ),
              ),
            ),
          Expanded(
            child: items.isEmpty
                ? const EmptyState(
                    icon: Icons.search_off,
                    message: 'Ces vidéos ne sont plus dans vos sources.',
                  )
                : CustomScrollView(slivers: [grid(context, items)]),
          ),
        ],
      ),
    );
  }
}

/// Grande image en haut d'une fiche, avec retour et favori.
class _Banner extends StatelessWidget {
  const _Banner({
    required this.item,
    required this.catalog,
    required this.isFavorite,
    required this.onFavorite,
  });

  final LibraryItem item;
  final Catalog catalog;
  final bool isFavorite;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final poster = catalog.isPoster(item);
    // Sur un écran large, l'image ne doit pas repousser les boutons.
    final height = poster
        ? min(size.width * 1.1, size.height * 0.5)
        : (size.width * 9 / 16 + 20).clamp(160.0, size.height * 0.45);
    VideoImage image({bool fill = false}) => VideoImage(
      url: item.image,
      name: item.name,
      catalog: catalog,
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
                  _round(
                    FavoriteButton(
                      isFavorite: isFavorite,
                      onPressed: onFavorite,
                    ),
                  ),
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

class _VideoPage extends _Page {
  const _VideoPage({
    required super.catalog,
    required super.onPlay,
    required this.video,
  });

  final Channel video;

  @override
  Widget buildPage(BuildContext context) {
    final position = catalog.positionOf(video);
    final progress = catalog.progressOf(video);
    final duration = catalog.durationOf(video);
    final height = video.sources.first.height;
    final names = video.categories.map(categoryLabel);
    final shelves = [
      for (final shelf in library.shelves)
        if (names.isEmpty
            ? shelf.items.any((i) => i is SingleVideo && i.video == video)
            : names.contains(shelf.name))
          (
            shelf,
            [
              for (final item in shelf.items)
                if (item is! SingleVideo || item.video.key != video.key) item,
            ],
          ),
    ];
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        _Banner(
          item: SingleVideo(video),
          catalog: catalog,
          isFavorite: catalog.isFavorite(video),
          onFavorite: () => catalog.toggleFavorite(video),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(video.name, style: _pageTitle),
              const SizedBox(height: 6),
              Text(
                [
                  ...names,
                  if (duration != null) videoLength(duration),
                  if (height != null) '${height}p',
                  if (position == null && catalog.isWatched(video)) 'Déjà vue',
                ].join(' · '),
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
        for (final (shelf, items) in shelves)
          if (items.isNotEmpty) ...[
            SectionTitle(
              'Dans ${shelf.name}',
              onSeeAll: () => openShelf(context, shelf),
            ),
            rail(context, items),
          ],
      ],
    );
  }
}

class _ShowPage extends StatefulWidget {
  const _ShowPage({
    required this.catalog,
    required this.onPlay,
    required this.show,
  });

  final Catalog catalog;
  final PlayVideo onPlay;
  final Show show;

  @override
  State<_ShowPage> createState() => _ShowPageState();
}

class _ShowPageState extends State<_ShowPage> {
  /// Saison choisie ; sinon celle de l'épisode à regarder.
  int? _season;

  Catalog get _catalog => widget.catalog;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _catalog,
    builder: (context, _) {
      final show = _catalog.library.showNamed(widget.show.name) ?? widget.show;
      final seasons = show.seasons;
      final resume = _catalog.resumeOf(show);
      final season = seasons.contains(_season) ? _season! : resume.season;
      final episodes = [
        for (final episode in show.episodes)
          if (episode.season == season) episode,
      ];
      final poster = _catalog.usesPosters([
        for (final episode in episodes) SingleVideo(episode.video),
      ]);
      // Une série n'a pas de clé à elle : son premier épisode la représente.
      final first = show.episodes.first.video;
      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: _Banner(
              item: show,
              catalog: _catalog,
              isFavorite: _catalog.isFavorite(first),
              onFavorite: () => _catalog.toggleFavorite(first),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(show.name, style: _pageTitle),
                  const SizedBox(height: 4),
                  Text(
                    '${seasons.length} saison${seasons.length > 1 ? 's' : ''}'
                    ' · ${episodeCount(show.episodes.length)}',
                    style: _pageDetail,
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: _bigButton,
                    onPressed: () => widget.onPlay(resume.video),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(
                      '${_catalog.isStarted(show) ? 'Reprendre' : 'Regarder'} '
                      '${resume.code}',
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
          ),
          if (seasons.length > 1)
            SliverToBoxAdapter(
              child: PillRow(
                children: [
                  for (final value in seasons)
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
            itemCount: episodes.length,
            itemBuilder: (_, index) => VideoRow(
              video: episodes[index].video,
              catalog: _catalog,
              poster: poster,
              onTap: () => widget.onPlay(episodes[index].video),
            ),
          ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
        ],
      );
    },
  );
}
