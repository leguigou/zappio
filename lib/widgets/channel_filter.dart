import '../services/catalog/catalog.dart';
import '../services/labels.dart';

/// Un filtre de la liste des chaînes, commun au téléphone et à la télé.
class ChannelFilter {
  const ChannelFilter({
    required this.name,
    required this.hint,
    required this.all,
    required this.facets,
    required this.selected,
    required this.label,
    required this.onSelect,
    this.leading,
  });

  /// « Pays », puis « Rechercher un pays » et « Tous les pays ».
  final String name;
  final String hint;
  final String all;
  final List<Facet> facets;

  /// Valeur choisie et son nom, ou `null`.
  final String? selected;
  final String? label;
  final void Function(String? value) onSelect;
  final String Function(String value)? leading;

  /// Ceux qui ont quelque chose à trier.
  static List<ChannelFilter> of(Catalog catalog) {
    final country = catalog.country, category = catalog.category;
    final origin = catalog.origin, origins = catalog.origins;
    return [
      if (origins.length > 1)
        ChannelFilter(
          name: 'Source',
          hint: 'Rechercher une source',
          all: 'Toutes les sources',
          facets: origins,
          selected: origin == null ? null : '${origin.id}',
          label: origin?.label,
          onSelect: catalog.selectOrigin,
        ),
      if (catalog.countries.isNotEmpty)
        ChannelFilter(
          name: 'Pays',
          hint: 'Rechercher un pays',
          all: 'Tous les pays',
          facets: catalog.countries,
          selected: country,
          label: country == null
              ? null
              : '${countryFlag(country)} ${countryLabel(country)}',
          onSelect: catalog.selectCountry,
          leading: countryFlag,
        ),
      if (catalog.categories.isNotEmpty)
        ChannelFilter(
          name: 'Catégorie',
          hint: 'Rechercher une catégorie',
          all: 'Toutes les catégories',
          facets: catalog.categories,
          selected: category,
          label: category == null ? null : categoryLabel(category),
          onSelect: catalog.selectCategory,
        ),
    ];
  }
}
