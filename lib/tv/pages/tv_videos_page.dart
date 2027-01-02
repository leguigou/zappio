import 'package:material_ui/material_ui.dart';

import '../../scope.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';
import 'tv_rails.dart';

/// La bibliothèque : les favoris, puis un rayon par catégorie.
class TvVideosPage extends StatelessWidget {
  const TvVideosPage({super.key, required this.nav});

  final TvNav nav;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog, library = catalog.library;
    final favorites = library.itemsOf(catalog.favoriteVideos);
    final rails = [
      if (favorites.isNotEmpty) ('Mes favoris', favorites),
      for (final shelf in library.shelves) (shelf.name, shelf.items),
    ];
    return ListView.builder(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      itemCount: rails.length + 1,
      // La rangée des favoris peut apparaître : les autres gardent la leur, et
      // la vignette choisie.
      findChildIndexCallback: (key) {
        final index = rails.indexWhere((rail) => ValueKey(rail.$1) == key);
        return index < 0 ? null : index + 1;
      },
      itemBuilder: (context, index) {
        if (index == 0) return _buildTitle(library.shelves.length > 1);
        final (name, items) = rails[index - 1];
        final isFavorites = favorites.isNotEmpty && index == 1;
        return TvVideoRail(
          name,
          items,
          key: ValueKey(name),
          nav: nav,
          autofocus: index == 1,
          onSeeAll: () => nav.openVideos(
            name,
            (catalog) => isFavorites
                ? catalog.library.itemsOf(catalog.favoriteVideos)
                : catalog.library.shelfItems(name),
          ),
        );
      },
    );
  }

  Widget _buildTitle(bool seeAll) => Padding(
    padding: EdgeInsets.only(left: tvMargin.left),
    child: Row(
      spacing: 24,
      children: [
        const TvTitle('Vidéos'),
        if (seeAll)
          TvPill(
            icon: Icons.grid_view,
            text: 'Tout voir',
            onTap: () => nav.openVideos(
              'Toutes les vidéos',
              (catalog) => catalog.library.all,
            ),
          ),
      ],
    ),
  );
}
