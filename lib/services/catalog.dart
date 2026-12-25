import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'labels.dart';
import 'playlist_repository.dart';

/// Une valeur de filtre et le nombre de chaînes concernées.
typedef Facet = ({String value, String label, int count});

/// État du catalogue : playlist courante, filtres et favoris.
class Catalog extends ChangeNotifier {
  Catalog(this._repository) : _favorites = _repository.favorites;

  final PlaylistRepository _repository;
  final Set<String> _favorites;

  Playlist? _playlist;
  List<(Channel, String)> _searchable = const [];
  List<Channel> _visible = const [];
  List<Facet> _categories = const [];
  List<Facet> _countries = const [];
  bool _loading = false;
  String _query = '';
  String? _category;
  String? _country;
  bool _favoritesOnly = false;

  Playlist? get playlist => _playlist;
  bool get loading => _loading;
  List<Channel> get visible => _visible;
  List<Facet> get categories => _categories;
  List<Facet> get countries => _countries;
  String get query => _query;
  String? get category => _category;
  String? get country => _country;
  bool get favoritesOnly => _favoritesOnly;
  bool get hasFilters =>
      _query.isNotEmpty ||
      _category != null ||
      _country != null ||
      _favoritesOnly;

  Future<void> restore() => _load(_repository.loadLast);

  Future<void> importUrl(String url) => _load(() => _repository.importUrl(url));

  Future<void> importFile(String name, List<int> bytes) =>
      _load(() => _repository.importFile(name, bytes));

  /// Retélécharge la playlist en gardant les filtres en place.
  Future<void> refresh() async {
    final url = _playlist?.url;
    if (url == null) return;
    await _load(() => _repository.importUrl(url.toString()), keepFilters: true);
  }

  Future<void> _load(
    Future<Playlist?> Function() load, {
    bool keepFilters = false,
  }) async {
    if (_loading) return;
    _loading = true;
    notifyListeners();
    try {
      final playlist = await load();
      if (playlist == null) return;
      _playlist = playlist;
      _searchable = [for (final c in playlist.channels) (c, normalize(c.name))];
      _categories = _facets(
        playlist.channels.expand((c) => c.categories),
        categoryLabel,
      );
      _countries = _facets(
        playlist.channels.map((c) => c.country).nonNulls,
        countryLabel,
      );
      if (!keepFilters) {
        _query = '';
        _category = _country = null;
        _favoritesOnly = false;
      }
      _applyFilters();
    } finally {
      _loading = false;
      notifyListeners();
    }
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

  void search(String query) => _filter(() => _query = query);
  void selectCategory(String? value) => _filter(() => _category = value);
  void selectCountry(String? value) => _filter(() => _country = value);
  void showFavoritesOnly(bool value) => _filter(() => _favoritesOnly = value);

  void clearFilters() => _filter(() {
    _query = '';
    _category = _country = null;
    _favoritesOnly = false;
  });

  void _filter(VoidCallback change) {
    change();
    _applyFilters();
    notifyListeners();
  }

  void _applyFilters() {
    // Chaque mot doit être présent, dans n'importe quel ordre.
    final words = normalize(_query)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    _visible = [
      for (final (channel, text) in _searchable)
        if ((!_favoritesOnly || isFavorite(channel)) &&
            (_country == null || channel.country == _country) &&
            (_category == null || channel.categories.contains(_category)) &&
            words.every(text.contains))
          channel,
    ];
  }

  bool isFavorite(Channel channel) => _favorites.contains(channel.key);

  Future<void> toggleFavorite(Channel channel) async {
    if (!_favorites.remove(channel.key)) _favorites.add(channel.key);
    if (_favoritesOnly) _applyFilters();
    notifyListeners();
    await _repository.saveFavorites(_favorites);
  }
}
