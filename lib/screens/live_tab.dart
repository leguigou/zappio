import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/playlist_repository.dart';
import '../services/updates.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/update_card.dart';
import 'group_editor.dart';
import 'settings_screen.dart';
import 'videos_tab.dart';

/// Accueil : les favoris en grille, filtrables par groupe, puis ce qui passe
/// en ce moment sur les autres chaînes.
class LiveTab extends StatefulWidget {
  const LiveTab({
    super.key,
    required this.catalog,
    required this.updates,
    required this.onPlay,
    required this.onExplore,
    required this.onSearch,
    required this.onShowVideos,
    required this.onShowRecents,
    required this.onEditFavorites,
  });

  final Catalog catalog;
  final Updates updates;
  final ValueChanged<Channel> onPlay;
  final VoidCallback onExplore;
  final VoidCallback onSearch;
  final ValueChanged<PlaylistSource> onShowVideos;
  final VoidCallback onShowRecents;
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
    final channels = catalog.favoriteChannels(group: group);
    final recents = catalog.recents;
    final guide = GuideScope.of(context);
    final airing = group != null
        ? const <Channel>[]
        : [
            for (final channel in AvailabilityScope.of(
              context,
            ).shown(guide.covered(catalog.channels)))
              if (!catalog.isFavorite(channel) &&
                  guide.current(channel) != null)
                channel,
          ];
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
                      tooltip: 'Rechercher',
                      iconSize: 28,
                      icon: const Icon(Icons.search),
                      onPressed: widget.onSearch,
                    ),
                    IconButton(
                      tooltip: 'Réglages',
                      iconSize: 28,
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: () => SettingsScreen.open(
                        context,
                        catalog,
                        widget.updates,
                        onExplore: widget.onExplore,
                        onShowVideos: widget.onShowVideos,
                      ),
                    ),
                  ],
                ),
              ),
              UpdateCard(updates: widget.updates),
              if (recents.isNotEmpty) ...[
                SectionTitle('Récentes', onSeeAll: widget.onShowRecents),
                _RecentRow(channels: recents, onPlay: widget.onPlay),
              ],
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
                child: channels.isEmpty && airing.isEmpty
                    ? _buildEmpty(group)
                    : CustomScrollView(
                        slivers: [
                          if (channels.isEmpty)
                            const SliverPadding(
                              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                              sliver: SliverToBoxAdapter(
                                child: Text(
                                  'Ajoutez vos chaînes préférées avec le '
                                  'cœur : elles s’afficheront ici.',
                                  style: TextStyle(color: ZColors.muted),
                                ),
                              ),
                            )
                          else
                            _buildGrid(channels, guide),
                          if (airing.isNotEmpty) ...[
                            const SliverToBoxAdapter(
                              child: TabTitle('En ce moment'),
                            ),
                            SliverFixedExtentList.builder(
                              itemExtent: ChannelRow.height,
                              itemCount: airing.length,
                              itemBuilder: (_, index) => ChannelRow(
                                channel: airing[index],
                                onTap: () => widget.onPlay(airing[index]),
                                trailing: FavoriteButton(
                                  isFavorite: false,
                                  onPressed: () =>
                                      catalog.toggleFavorite(airing[index]),
                                ),
                              ),
                            ),
                          ],
                          const SliverPadding(
                            padding: EdgeInsets.only(bottom: 20),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGrid(List<Channel> channels, Guide guide) {
    final showProgramme = channels.any((c) => guide.current(c) != null);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 150,
          mainAxisExtent: showProgramme
              ? ChannelCard.heightWithProgramme
              : ChannelCard.height,
          mainAxisSpacing: 14,
          crossAxisSpacing: 12,
        ),
        itemCount: channels.length,
        itemBuilder: (_, index) => ChannelCard(
          channel: channels[index],
          showProgramme: showProgramme,
          onTap: () => widget.onPlay(channels[index]),
        ),
      ),
    );
  }

  Widget _buildEmpty(String? group) => widget.catalog.channels.isEmpty
      ? EmptyState(
          icon: Icons.video_library_outlined,
          message: 'Vos sources ne contiennent que des vidéos.',
          action: FilledButton(
            onPressed: widget.onExplore,
            child: const Text('Voir les vidéos'),
          ),
        )
      : group == null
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

/// Logos des dernières chaînes regardées, à relancer d'un appui.
class _RecentRow extends StatelessWidget {
  const _RecentRow({required this.channels, required this.onPlay});

  static const _size = 76.0;

  final List<Channel> channels;
  final ValueChanged<Channel> onPlay;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: _size,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      itemCount: channels.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (_, index) {
        final channel = channels[index];
        return Semantics(
          button: true,
          label: channel.name,
          excludeSemantics: true,
          child: Material(
            color: ZColors.surface,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onPlay(channel),
              child: Container(
                width: _size,
                padding: const EdgeInsets.all(10),
                child: ChannelLogo(channel: channel, width: _size - 20),
              ),
            ),
          ),
        );
      },
    ),
  );
}
