import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/catalog/video_library.dart';
import '../../widgets/brand.dart';
import '../../widgets/video_widgets.dart';
import 'video_grid.dart';
import 'video_routes.dart';

/// La bibliothèque : les vidéos enregistrées des playlists.
///
/// Elle a sa propre navigation, pour garder la barre d'onglets et le
/// mini-lecteur quand on ouvre une fiche.
class VideosTab extends StatelessWidget {
  const VideosTab({
    super.key,
    required this.navigator,
    required this.onPlay,
    required this.onSearch,
  });

  final GlobalKey<NavigatorState> navigator;
  final PlayVideo onPlay;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) =>
      // Le bouton retour est géré par `Shell`, qui connaît aussi le lecteur.
      NotificationListener<NavigationNotification>(
        onNotification: (_) => true,
        child: Navigator(
          key: navigator,
          onGenerateRoute: (_) =>
              videoRoute(_HomePage(onPlay: onPlay, onSearch: onSearch)),
        ),
      );
}

class _HomePage extends StatelessWidget {
  const _HomePage({required this.onPlay, required this.onSearch});

  final PlayVideo onPlay;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final shelves = catalog.library.shelves;
    final started = catalog.inProgress;
    final favorites = catalog.library.itemsOf(catalog.favoriteVideos);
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
            SliverToBoxAdapter(child: _buildShelfNames(context, shelves)),
          if (started.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionTitle('Reprendre')),
            SliverToBoxAdapter(child: _buildStarted(context, started)),
          ],
          if (favorites.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionTitle('Mes favoris')),
            SliverToBoxAdapter(
              child: VideoRail(items: favorites, onPlay: onPlay),
            ),
          ],
          // Une seule catégorie : autant tout montrer.
          if (shelves.length == 1) ...[
            SliverToBoxAdapter(child: SectionTitle(shelves.single.name)),
            VideoGrid(items: shelves.single.items, onPlay: onPlay),
          ] else
            SliverList.builder(
              itemCount: shelves.length,
              itemBuilder: (_, index) =>
                  ShelfRail(shelf: shelves[index], onPlay: onPlay),
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 20)),
        ],
      ),
    );
  }

  Widget _buildShelfNames(BuildContext context, List<Shelf> shelves) =>
      SizedBox(
        height: 48,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: shelves.length + 1,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, index) => index == 0
              ? PillChip(
                  onTap: () => openVideos(
                    context,
                    onPlay,
                    title: 'Toutes les vidéos',
                    items: (catalog) => catalog.library.all,
                  ),
                  child: const Text('Tout'),
                )
              : PillChip(
                  onTap: () =>
                      openShelf(context, onPlay, shelves[index - 1].name),
                  child: Text(shelves[index - 1].name),
                ),
        ),
      );

  Widget _buildStarted(BuildContext context, List<Channel> started) {
    final poster = context.catalog.usesPosters(started.map(SingleVideo.new));
    return CardRail(
      children: [
        for (final video in started.take(20))
          VideoCard(
            item: SingleVideo(video),
            width: poster ? 140 : 232,
            poster: poster,
            resume: true,
            onTap: () => onPlay(video),
          ),
      ],
    );
  }
}
