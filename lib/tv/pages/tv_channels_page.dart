import 'package:material_ui/material_ui.dart';

import '../../scope.dart';
import '../../services/catalog.dart';
import '../../services/device.dart';
import '../../services/labels.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/channel_filter.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';
import 'tv_rails.dart';

/// Toutes les chaînes, avec recherche et filtres.
class TvChannelsPage extends StatelessWidget {
  const TvChannelsPage({super.key, required this.nav});

  final TvNav nav;

  Future<void> _pick(BuildContext context, ChannelFilter filter) async {
    // La France d'abord, la plupart du temps.
    final facets = [
      ...filter.facets.where((f) => f.value == 'fr'),
      ...filter.facets.where((f) => f.value != 'fr'),
    ];
    final choice = await tvPick<String>(
      context,
      title: filter.name,
      selected: filter.selected ?? '',
      choices: [
        ('', filter.all),
        for (final (:value, :label, :count) in facets)
          (
            value,
            [
              ?filter.leading?.call(value),
              label,
              '(${thousands(count)})',
            ].join(' '),
          ),
      ],
    );
    if (choice != null) filter.onSelect(choice.isEmpty ? null : choice);
  }

  Future<void> _search(Catalog catalog) async {
    final query = await askOnTv(
      title: 'Rechercher une chaîne',
      action: 'Rechercher',
      initial: catalog.query,
    );
    if (query != null) catalog.search(query);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog;
    final channels = context.availability.shown(catalog.visible);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: tvMargin.copyWith(bottom: 12),
          child: Row(
            children: [
              const Expanded(child: TvTitle('Chaînes')),
              Text(
                counted(channels.length, 'chaîne'),
                style: const TextStyle(fontSize: 16, color: ZColors.muted),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: EdgeInsets.symmetric(horizontal: tvMargin.left),
          child: Row(
            spacing: 14,
            children: [
              TvPill(
                icon: Icons.search,
                text: catalog.query.isEmpty ? 'Rechercher' : catalog.query,
                selected: catalog.query.isNotEmpty,
                autofocus: true,
                onTap: () => _search(catalog),
              ),
              for (final filter in ChannelFilter.of(catalog))
                TvPill(
                  text: filter.label ?? filter.name,
                  selected: filter.selected != null,
                  onTap: () => _pick(context, filter),
                ),
              if (catalog.hasFilters)
                TvPill(
                  icon: Icons.close,
                  text: 'Effacer',
                  onTap: catalog.clearFilters,
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: channels.isEmpty
              ? const EmptyState(
                  icon: Icons.search_off,
                  message: 'Aucune chaîne ne correspond.',
                )
              : TvGrid(
                  // Nouvelle liste : on repart du haut.
                  key: ValueKey(catalog.selection),
                  width: TvChannelCard.width,
                  height: TvChannelCard.height,
                  count: channels.length,
                  itemBuilder: (index) => TvChannelCard(
                    key: ValueKey(channels[index].key),
                    channel: channels[index],
                    onTap: () => nav.play(channels[index], list: channels),
                  ),
                ),
        ),
      ],
    );
  }
}
