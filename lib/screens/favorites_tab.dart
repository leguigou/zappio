import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/catalog.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import 'group_editor.dart';

/// Gestion des favoris : ordre, retrait et groupes.
class FavoritesTab extends StatelessWidget {
  const FavoritesTab({
    super.key,
    required this.catalog,
    required this.current,
    required this.onPlay,
  });

  final Catalog catalog;
  final Channel? current;
  final ValueChanged<Channel> onPlay;

  @override
  Widget build(BuildContext context) {
    final channels = catalog.favorites();
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TabTitle('Favoris'),
          PillRow(
            children: [
              for (final name in catalog.groups)
                PillChip(
                  onTap: () => editGroup(context, catalog, name),
                  child: Row(
                    spacing: 8,
                    children: [
                      Text(name),
                      const Icon(Icons.edit_outlined, size: 18),
                    ],
                  ),
                ),
              PillChip(
                onTap: () => createGroup(context, catalog),
                child: const Row(
                  spacing: 6,
                  children: [Icon(Icons.add), Text('Groupe')],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: channels.isEmpty
                ? const EmptyState(
                    icon: Icons.favorite_border,
                    message: 'Aucun favori pour l’instant.',
                  )
                : ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemExtent: ChannelRow.height,
                    itemCount: channels.length,
                    onReorderItem: (from, to) {
                      final rest = [...channels]..removeAt(from);
                      catalog.moveFavorite(
                        channels[from],
                        before: to < rest.length ? rest[to] : null,
                      );
                    },
                    itemBuilder: (_, index) {
                      final channel = channels[index];
                      return ChannelRow(
                        key: ValueKey(channel.key),
                        channel: channel,
                        active: channel.key == current?.key,
                        onTap: () => onPlay(channel),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FavoriteButton(
                              isFavorite: true,
                              onPressed: () => catalog.toggleFavorite(channel),
                            ),
                            ReorderableDragStartListener(
                              index: index,
                              child: const Padding(
                                padding: EdgeInsets.all(10),
                                child: Icon(
                                  Icons.drag_handle,
                                  semanticLabel: 'Déplacer',
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
