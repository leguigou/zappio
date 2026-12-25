import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/catalog.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import 'group_editor.dart';
import 'playlist_actions.dart';

/// Accueil : les favoris en grille, filtrables par groupe.
class LiveTab extends StatefulWidget {
  const LiveTab({
    super.key,
    required this.catalog,
    required this.onPlay,
    required this.onExplore,
    required this.onEditFavorites,
  });

  final Catalog catalog;
  final ValueChanged<Channel> onPlay;
  final VoidCallback onExplore;
  final VoidCallback onEditFavorites;

  @override
  State<LiveTab> createState() => _LiveTabState();
}

class _LiveTabState extends State<LiveTab> {
  String? _group;

  Future<void> _createGroup() async {
    final name = await createGroup(context, widget.catalog);
    if (name != null && mounted) setState(() => _group = name);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    // Le groupe affiché a pu être supprimé entre-temps.
    final group = catalog.groups.contains(_group) ? _group : null;
    final channels = catalog.favorites(group: group);
    return Stack(
      children: [
        const BrandGlow(),
        SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    const ZappioLogo(),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Réglages',
                      iconSize: 28,
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: () => showPlaylistSettings(context, catalog),
                    ),
                  ],
                ),
              ),
              TabTitle(
                'Mes favoris',
                action: IconButton(
                  tooltip: 'Modifier les favoris',
                  iconSize: 26,
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: widget.onEditFavorites,
                ),
              ),
              PillRow(
                children: [
                  PillChip(
                    selected: group == null,
                    onTap: () => setState(() => _group = null),
                    child: const Text('Tout'),
                  ),
                  for (final name in catalog.groups)
                    PillChip(
                      selected: name == group,
                      onTap: () => setState(() => _group = name),
                      onLongPress: () => editGroup(context, catalog, name),
                      child: Text(name),
                    ),
                  PillChip(
                    tooltip: 'Nouveau groupe',
                    onTap: _createGroup,
                    child: const Icon(Icons.add),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: channels.isEmpty
                    ? _buildEmpty(group)
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 150,
                              mainAxisExtent: 116,
                              mainAxisSpacing: 14,
                              crossAxisSpacing: 12,
                            ),
                        itemCount: channels.length,
                        itemBuilder: (_, index) => ChannelCard(
                          channel: channels[index],
                          onTap: () => widget.onPlay(channels[index]),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmpty(String? group) => group == null
      ? EmptyState(
          icon: Icons.favorite_border,
          message:
              'Ajoutez vos chaînes préférées avec le cœur : elles '
              's’afficheront ici.',
          action: FilledButton(
            onPressed: widget.onExplore,
            child: const Text('Explorer les chaînes'),
          ),
        )
      : EmptyState(
          icon: Icons.folder_outlined,
          message: 'Ce groupe est vide.',
          action: FilledButton(
            onPressed: () => editGroup(context, widget.catalog, group),
            child: const Text('Choisir des chaînes'),
          ),
        );
}
