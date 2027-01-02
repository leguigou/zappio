import 'package:material_ui/material_ui.dart';

import '../scope.dart';
import '../models/channel.dart';
import '../services/labels.dart';
import '../services/catalog/video_library.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import 'group_editor.dart';

/// Gestion des favoris : ordre, retrait et groupes.
class FavoritesTab extends StatelessWidget {
  const FavoritesTab({
    super.key,
    required this.current,
    required this.onPlay,
    required this.onOpen,
  });

  final Channel? current;
  final ValueChanged<Channel> onPlay;

  /// Ouvre la fiche d'une vidéo ou d'une série.
  final ValueChanged<LibraryItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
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
                  onTap: () => editGroup(context, name),
                  child: Row(
                    spacing: 8,
                    children: [
                      Text(name),
                      const Icon(Icons.edit_outlined, size: 18),
                    ],
                  ),
                ),
              PillChip(
                onTap: () => createGroup(context),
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
                      final show = catalog.library.showOf(channel);
                      final playing = current;
                      return ChannelRow(
                        key: ValueKey(channel.key),
                        channel: channel.copyWith(name: show?.name),
                        detail: show == null
                            ? null
                            : counted(show.episodes.length, 'épisode'),
                        active: show == null
                            ? channel.key == playing?.key
                            : playing != null &&
                                  catalog.library.showOf(playing) == show,
                        // Une vidéo s'ouvre sur sa fiche, comme dans Vidéos.
                        onTap: () => channel.isVideo
                            ? onOpen(show ?? SingleVideo(channel))
                            : onPlay(channel),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FavoriteButton(channel),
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
