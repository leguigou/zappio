import 'package:material_ui/material_ui.dart';

import '../../scope.dart';
import '../../services/catalog/catalog.dart';
import '../../services/catalog/video_library.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';
import 'tv_rails.dart';

/// Toutes les vidéos d'un rayon, des favoris ou d'une source.
class TvShelfPage extends StatelessWidget {
  const TvShelfPage({
    super.key,
    required this.nav,
    required this.title,
    required this.items,
  });

  final TvNav nav;
  final String title;

  /// Relu à chaque affichage, pour suivre le catalogue.
  final List<LibraryItem> Function(Catalog catalog) items;

  @override
  Widget build(BuildContext context) {
    final items = this.items(context.catalog);
    final poster = context.catalog.usesPosters(items);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: tvMargin.copyWith(bottom: 4), child: TvTitle(title)),
        Expanded(
          child: TvGrid(
            width: TvVideoCard.widthOf(poster: poster),
            height: TvVideoCard.heightOf(poster: poster),
            count: items.length,
            itemBuilder: (index) => TvVideoCard(
              key: ValueKey(itemKey(items[index])),
              item: items[index],
              poster: poster,
              autofocus: index == 0,
              onTap: () => nav.openItem(items[index]),
            ),
          ),
        ),
      ],
    );
  }
}
