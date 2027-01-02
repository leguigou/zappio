import 'package:material_ui/material_ui.dart';

import '../../scope.dart';
import '../../services/labels.dart';
import '../../services/video_library.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/short_text.dart';
import '../../widgets/video_widgets.dart';
import 'video_routes.dart';

/// Rangée à faire défiler.
class CardRail extends StatelessWidget {
  const CardRail({super.key, required this.children});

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

/// Rangée de vidéos, qui s'ouvrent sur leur fiche.
class VideoRail extends StatelessWidget {
  const VideoRail({super.key, required this.items, required this.onPlay});

  static const maxItems = 20;

  final List<LibraryItem> items;
  final PlayVideo onPlay;

  @override
  Widget build(BuildContext context) {
    final poster = context.catalog.usesPosters(items);
    return CardRail(
      children: [
        for (final item in items.take(maxItems))
          VideoCard(
            item: item,
            width: poster ? 120 : 168,
            poster: poster,
            onTap: () => openItem(context, onPlay, item),
          ),
      ],
    );
  }
}

/// Un rayon et son titre, avec « Tout voir ».
class ShelfRail extends StatelessWidget {
  const ShelfRail({
    super.key,
    required this.shelf,
    required this.onPlay,
    this.title,
    this.items,
  });

  final Shelf shelf;
  final PlayVideo onPlay;

  /// À la place du nom et du contenu de [shelf].
  final String? title;
  final List<LibraryItem>? items;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionTitle(
        title ?? shelf.name,
        onSeeAll: () => openShelf(context, onPlay, shelf.name),
      ),
      VideoRail(items: items ?? shelf.items, onPlay: onPlay),
    ],
  );
}

/// Grille de vignettes, à placer dans une vue défilante.
class VideoGrid extends StatelessWidget {
  const VideoGrid({super.key, required this.items, required this.onPlay});

  final List<LibraryItem> items;
  final PlayVideo onPlay;

  @override
  Widget build(BuildContext context) {
    final poster = context.catalog.usesPosters(items);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          const gap = 12.0;
          final extent = constraints.crossAxisExtent;
          final columns = poster
              ? (extent / 150).ceil().clamp(3, 12)
              : (extent / 220).ceil().clamp(2, 8);
          final width = (extent - gap * (columns - 1)) / columns;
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
              width: width,
              poster: poster,
              onTap: () => openItem(context, onPlay, items[index]),
            ),
          );
        },
      ),
    );
  }
}

/// Toutes les vidéos d'un rayon, d'une source ou d'une recherche.
class VideoGridPage extends StatefulWidget {
  const VideoGridPage({
    super.key,
    required this.onPlay,
    required this.title,
    required this.items,
  });

  final PlayVideo onPlay;
  final String title;
  final PickItems items;

  @override
  State<VideoGridPage> createState() => _VideoGridPageState();
}

class _VideoGridPageState extends State<VideoGridPage> {
  bool _byName = false;

  List<LibraryItem> get _items {
    final items = widget.items(context.catalog);
    if (!_byName) return items;
    final names = {for (final item in items) item: normalize(item.name)};
    return [...items]..sort((a, b) => names[a]!.compareTo(names[b]!));
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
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
                Expanded(
                  child: ShortText(
                    widget.title,
                    style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (items.isNotEmpty) _buildSummary(items),
          Expanded(
            child: items.isEmpty
                ? const EmptyState(
                    icon: Icons.search_off,
                    message: 'Ces vidéos ne sont plus dans vos sources.',
                  )
                : CustomScrollView(
                    slivers: [VideoGrid(items: items, onPlay: widget.onPlay)],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummary(List<LibraryItem> items) {
    final shows = items.whereType<Show>().length;
    final videos = items.length - shows;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 8, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: [
            Expanded(
              child: Text(
                [
                  if (videos > 0) counted(videos, 'vidéo'),
                  if (shows > 0) counted(shows, 'série'),
                ].join(' · '),
                style: const TextStyle(color: ZColors.muted),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () => setState(() => _byName = !_byName),
              icon: const Icon(Icons.sort, size: 20),
              label: Text(_byName ? 'De A à Z' : 'Ordre de la liste'),
            ),
          ],
        ),
      ),
    );
  }
}
