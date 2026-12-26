import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/labels.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/facet_picker.dart';

/// Toutes les chaînes de la playlist, avec recherche et filtres.
class ExploreTab extends StatefulWidget {
  const ExploreTab({
    super.key,
    required this.catalog,
    required this.current,
    required this.searchFocus,
    required this.onPlay,
  });

  final Catalog catalog;

  /// Chaîne en cours de lecture.
  final Channel? current;
  final FocusNode searchFocus;
  final ValueChanged<Channel> onPlay;

  @override
  State<ExploreTab> createState() => _ExploreTabState();
}

class _ExploreTabState extends State<ExploreTab> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  int? _shown;

  Catalog get _catalog => widget.catalog;

  @override
  void initState() {
    super.initState();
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

  Future<void> _pickCategory() async {
    final choice = await pickFacet(
      context,
      title: 'Rechercher une catégorie',
      allLabel: 'Toutes les catégories',
      facets: _catalog.categories,
      selected: _catalog.category,
    );
    if (choice != null) _catalog.selectCategory(choice.value);
  }

  Future<void> _pickCountry() async {
    final choice = await pickFacet(
      context,
      title: 'Rechercher un pays',
      allLabel: 'Tous les pays',
      facets: _catalog.countries,
      selected: _catalog.country,
      leading: countryFlag,
    );
    if (choice != null) _catalog.selectCountry(choice.value);
  }

  Future<void> _pickOrigin() async {
    final choice = await pickFacet(
      context,
      title: 'Rechercher une source',
      allLabel: 'Toutes les sources',
      facets: _catalog.origins,
      selected: _catalog.origin == null ? null : '${_catalog.origin!.id}',
    );
    if (choice != null) _catalog.selectOrigin(choice.value);
  }

  @override
  Widget build(BuildContext context) {
    final availability = AvailabilityScope.of(context);
    final channels = availability.shown(_catalog.visible);
    final country = _catalog.country;
    final category = _catalog.category;
    final origin = _catalog.origin;
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TabTitle('Explorer'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: TextField(
              controller: _search,
              focusNode: widget.searchFocus,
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
              if (_catalog.origins.length > 1)
                PillChip(
                  selected: origin != null,
                  onTap: _pickOrigin,
                  child: Text(origin?.label ?? 'Source'),
                ),
              if (_catalog.countries.isNotEmpty)
                PillChip(
                  selected: country != null,
                  onTap: _pickCountry,
                  child: Text(
                    country == null
                        ? 'Pays'
                        : '${countryFlag(country)} ${countryLabel(country)}',
                  ),
                ),
              if (_catalog.categories.isNotEmpty)
                PillChip(
                  selected: category != null,
                  onTap: _pickCategory,
                  child: Text(
                    category == null ? 'Catégorie' : categoryLabel(category),
                  ),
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
              '${channels.length} chaîne${channels.length > 1 ? 's' : ''}',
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
                        trailing: FavoriteButton(
                          isFavorite: _catalog.isFavorite(channel),
                          onPressed: () => _catalog.toggleFavorite(channel),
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
