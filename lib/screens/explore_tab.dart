import 'package:material_ui/material_ui.dart';

import '../scope.dart';
import '../models/channel.dart';
import '../services/catalog.dart';
import '../services/labels.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/channel_filter.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/facet_picker.dart';

/// Toutes les chaînes de la playlist, avec recherche et filtres.
class ExploreTab extends StatefulWidget {
  const ExploreTab({super.key, required this.current, required this.onPlay});

  /// Chaîne en cours de lecture.
  final Channel? current;
  final ValueChanged<Channel> onPlay;

  @override
  State<ExploreTab> createState() => _ExploreTabState();
}

class _ExploreTabState extends State<ExploreTab> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  int? _shown;

  late final Catalog _catalog;

  @override
  void initState() {
    super.initState();
    _catalog = context.read()!;
    _catalog.addListener(_onCatalogChanged);
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalogChanged);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onCatalogChanged() {
    // Un import vide aussi la recherche côté catalogue.
    if (_search.text != _catalog.query) _search.text = _catalog.query;
    // Nouvelle liste (filtre, import) : on repart du haut.
    if (_shown != _catalog.selection) {
      _shown = _catalog.selection;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final availability = context.availability;
    final channels = availability.shown(_catalog.visible);
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TabTitle('Chaînes'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Rechercher une chaîne',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _catalog.query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Effacer',
                        icon: const Icon(Icons.clear),
                        onPressed: () => _catalog.search(''),
                      ),
              ),
              onChanged: _catalog.search,
            ),
          ),
          PillRow(
            children: [
              for (final filter in ChannelFilter.of(_catalog))
                PillChip(
                  selected: filter.selected != null,
                  onTap: () => pickFacet(context, filter),
                  child: Text(filter.label ?? filter.name),
                ),
              PillChip(
                tooltip: 'Masquer les chaînes indisponibles',
                selected: availability.hideUnavailable,
                onTap: () => availability.saveHideUnavailable(
                  !availability.hideUnavailable,
                ),
                child: const Text('Disponibles'),
              ),
              if (_catalog.hasFilters)
                PillChip(
                  tooltip: 'Effacer les filtres',
                  onTap: _catalog.clearFilters,
                  child: const Icon(Icons.close),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Text(
              counted(channels.length, 'chaîne'),
              style: const TextStyle(color: ZColors.muted),
            ),
          ),
          Expanded(
            child: channels.isEmpty
                ? const EmptyState(
                    icon: Icons.search_off,
                    message: 'Aucune chaîne ne correspond.',
                  )
                : ListView.builder(
                    controller: _scroll,
                    itemExtent: ChannelRow.height,
                    itemCount: channels.length,
                    itemBuilder: (_, index) {
                      final channel = channels[index];
                      return ChannelRow(
                        channel: channel,
                        active: channel.key == widget.current?.key,
                        onTap: () => widget.onPlay(channel),
                        trailing: FavoriteButton(channel),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
