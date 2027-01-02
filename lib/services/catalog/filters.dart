import 'package:flutter/foundation.dart';

import '../../models/channel.dart';
import '../../models/playlist_source.dart';
import '../labels.dart';
import 'catalog_base.dart';

/// Une valeur de filtre et le nombre de chaînes concernées.
typedef Facet = ({String value, String label, int count});

/// Recherche et filtres de la liste des chaînes.
mixin Filters on CatalogBase {
  List<(Channel, String)> _searchable = const [];
  List<Channel> _visible = const [];
  List<Facet> _categories = const [];
  List<Facet> _countries = const [];
  int _selection = 0;
  String _query = '';
  String? _category;
  String? _country;
  int? _originId;

  /// Sources dans l'ordre de préférence.
  List<PlaylistSource> get sources;

  /// Change quand l'utilisateur demande une autre liste, pas quand la sienne
  /// est actualisée.
  int get selection => _selection;
  List<Channel> get visible => _visible;
  List<Facet> get categories => _categories;
  List<Facet> get countries => _countries;
  String get query => _query;
  String? get category => _category;
  String? get country => _country;

  /// Seule source affichée, ou `null` pour toutes.
  PlaylistSource? get origin =>
      sources.where((s) => s.id == _originId).firstOrNull;

  /// Les sources actives, avec leur nombre de chaînes.
  List<Facet> get origins => [
    for (final source in sources)
      if (source.enabled)
        if (channelsOf(source) case final count when count > 0)
          (value: '${source.id}', label: source.label, count: count),
  ];

  int channelsOf(PlaylistSource source) =>
      channels.where((c) => c.origins.contains(source.id)).length;

  bool get hasFilters =>
      _query.isNotEmpty ||
      _category != null ||
      _country != null ||
      _originId != null;

  void search(String query) => _filter(() => _query = query);
  void selectCategory(String? value) => _filter(() => _category = value);
  void selectCountry(String? value) => _filter(() => _country = value);

  void selectOrigin(String? value) =>
      _filter(() => _originId = value == null ? null : int.parse(value));

  void clearFilters() => _filter(_clear);

  /// Montre toutes les chaînes d'une source, sans autre filtre.
  void showSource(PlaylistSource source) => _filter(() {
    _query = '';
    _category = _country = null;
    _originId = source.id;
  });

  /// Les chaînes qui correspondent, sans tenir compte des filtres. Celles dont
  /// le nom commence ainsi d'abord.
  List<Channel> find(String query) {
    final words = searchWords(query);
    if (words.isEmpty) return const [];
    final first = <Channel>[], others = <Channel>[];
    for (final (channel, text) in _searchable) {
      if (!words.every(text.contains)) continue;
      (text.startsWith(words.first) ? first : others).add(channel);
    }
    return [...first, ...others];
  }

  void _clear() {
    _query = '';
    _category = _country = null;
    _originId = null;
  }

  /// À appeler quand les sources changent. Sans [keep], tout est remontré.
  void renewFilters({required bool keep}) {
    // Source désactivée ou supprimée.
    if (!(origin?.enabled ?? false)) _originId = null;
    if (!keep) {
      _clear();
      _selection++;
    }
    applyFilters();
  }

  /// Prépare la recherche et les filtres, quand les chaînes changent.
  void indexChannels() {
    _searchable = [
      for (final c in channels)
        // Les noms d'origine aussi : « M6 HD » doit trouver « M6 ».
        (c, normalize({c.name, ...c.sources.map((s) => s.name)}.join(' '))),
    ];
    _categories = _facets(channels.expand((c) => c.categories), categoryLabel);
    _countries = _facets(channels.map((c) => c.country).nonNulls, countryLabel);
  }

  static List<Facet> _facets(
    Iterable<String> values,
    String Function(String) label,
  ) {
    final counts = <String, int>{};
    for (final v in values) {
      counts[v] = (counts[v] ?? 0) + 1;
    }
    return [
      for (final MapEntry(:key, :value) in counts.entries)
        (value: key, label: label(key), count: value),
    ]..sort((a, b) => normalize(a.label).compareTo(normalize(b.label)));
  }

  void _filter(VoidCallback change) {
    change();
    _selection++;
    applyFilters();
    notifyListeners();
  }

  void applyFilters() {
    // Chaque mot doit être présent, dans n'importe quel ordre.
    final words = searchWords(_query);
    _visible = [
      for (final (channel, text) in _searchable)
        if ((_originId == null || channel.origins.contains(_originId)) &&
            (_country == null || channel.country == _country) &&
            (_category == null || channel.categories.contains(_category)) &&
            words.every(text.contains))
          channel,
    ];
  }
}
