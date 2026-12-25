import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'labels.dart';
import 'playlist_repository.dart';

/// Une valeur de filtre et le nombre de chaînes concernées.
typedef Facet = ({String value, String label, int count});

/// État du catalogue : playlist courante, filtres et favoris.
class Catalog extends ChangeNotifier {
  Catalog(this._repository)
    : _favorites = _repository.favorites,
      _groups = _repository.groups,
      _recents = _repository.recents;

  static const maxRecents = 30;

  /// Un peu moins d'un jour, pour ne pas sauter le lendemain à la même heure.
  static const _maxAge = Duration(hours: 20);
  static const _retryDelay = Duration(minutes: 15);

  final PlaylistRepository _repository;
  final List<String> _favorites;
  final Map<String, Set<String>> _groups;
  final List<String> _recents;

  Playlist? _playlist;
  Map<String, Channel> _byKey = const {};
  List<(Channel, String)> _searchable = const [];
  List<Channel> _visible = const [];
  List<Facet> _categories = const [];
  List<Facet> _countries = const [];
  bool _loading = false;
  DateTime? _lastAttempt;
  String _query = '';
  String? _category;
  String? _country;

  Playlist? get playlist => _playlist;
  bool get loading => _loading;

  /// Date du dernier téléchargement de la playlist.
  DateTime? get updatedAt => _repository.updatedAt;
  List<Channel> get visible => _visible;
  List<Facet> get categories => _categories;
  List<Facet> get countries => _countries;
  String get query => _query;
  String? get category => _category;
  String? get country => _country;
  bool get hasFilters =>
      _query.isNotEmpty || _category != null || _country != null;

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

  /// Actualise en arrière-plan une playlist de la veille. Sans réseau ou si le
  /// site est en panne, l'ancienne reste en place, sans message.
  Future<void> refreshIfOld() async {
    final current = _playlist;
    final url = current?.url;
    final now = _repository.now();
    bool older(DateTime? date, Duration age) =>
        date == null || now.difference(date).abs() >= age;
    if (url == null ||
        _loading ||
        !older(updatedAt, _maxAge) ||
        !older(_lastAttempt, _retryDelay)) {
      return;
    }
    _lastAttempt = now;
    final Playlist playlist;
    final List<int> bytes;
    try {
      (playlist, bytes) = await _repository.download(url.toString());
    } on PlaylistException catch (e) {
      debugPrint('Actualisation de la playlist : $e');
      return;
    }
    // Une autre playlist a pu être choisie pendant le téléchargement.
    if (_loading || _playlist != current || playlist.channels.isEmpty) return;
    await _load(() async {
      await _repository.save(playlist, bytes);
      return playlist;
    }, keepFilters: true);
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
      _byKey = {};
      for (final channel in playlist.channels) {
        for (final key in [channel.key, ...channel.aliases]) {
          _byKey.putIfAbsent(key, () => channel);
        }
      }
      _adoptGroupedKeys(_favorites);
      _adoptGroupedKeys(_recents);
      for (final MapEntry(:key, :value) in _groups.entries) {
        _groups[key] = value.map(_groupedKey).toSet();
      }
      _searchable = [
        for (final c in playlist.channels)
          // Les noms d'origine aussi : « M6 HD » doit trouver « M6 ».
          (c, normalize({c.name, ...c.sources.map((s) => s.name)}.join(' '))),
      ];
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
      }
      _applyFilters();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Un favori enregistré sous une version (« M6 HD ») désigne désormais la
  /// chaîne qui réunit toutes les versions.
  String _groupedKey(String key) => _byKey[key]?.key ?? key;

  void _adoptGroupedKeys(List<String> keys) {
    final grouped = keys.map(_groupedKey).toSet();
    keys
      ..clear()
      ..addAll(grouped);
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

  /// Mode diagnostic du lecteur.
  bool get debug => _repository.debug;

  Future<void> saveDebug(bool value) async {
    await _repository.saveDebug(value);
    notifyListeners();
  }

  StreamQuality get quality => _repository.quality;
  Future<void> saveQuality(StreamQuality quality) =>
      _repository.saveQuality(quality);

  void search(String query) => _filter(() => _query = query);
  void selectCategory(String? value) => _filter(() => _category = value);
  void selectCountry(String? value) => _filter(() => _country = value);

  void clearFilters() => _filter(() {
    _query = '';
    _category = _country = null;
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
        if ((_country == null || channel.country == _country) &&
            (_category == null || channel.categories.contains(_category)) &&
            words.every(text.contains))
          channel,
    ];
  }

  /// Les favoris présents dans la playlist courante. Les autres restent
  /// enregistrés : ils reviennent si la chaîne réapparaît.
  List<Channel> favorites({String? group}) => _resolve(
    group == null
        ? _favorites
        : _favorites.where(_groups[group]?.contains ?? (_) => false),
  );

  List<Channel> get recents => _resolve(_recents);

  List<Channel> _resolve(Iterable<String> keys) =>
      keys.map((key) => _byKey[key]).nonNulls.toList();

  List<String> get groups => _groups.keys.toList();

  bool isFavorite(Channel channel) => _favorites.contains(channel.key);

  bool isInGroup(String group, Channel channel) =>
      _groups[group]?.contains(channel.key) ?? false;

  Future<void> toggleFavorite(Channel channel) async {
    if (!_favorites.remove(channel.key)) {
      _favorites.add(channel.key);
    } else {
      for (final keys in _groups.values) {
        keys.remove(channel.key);
      }
    }
    notifyListeners();
    await _repository.saveFavorites(_favorites);
    await _repository.saveGroups(_groups);
  }

  /// Place [channel] juste avant [before], ou à la fin si [before] est nul.
  Future<void> moveFavorite(Channel channel, {Channel? before}) async {
    if (channel.key == before?.key || !_favorites.remove(channel.key)) return;
    final index = before == null ? -1 : _favorites.indexOf(before.key);
    _favorites.insert(index < 0 ? _favorites.length : index, channel.key);
    notifyListeners();
    await _repository.saveFavorites(_favorites);
  }

  Future<void> createGroup(String name) async {
    _groups.putIfAbsent(name, () => {});
    notifyListeners();
    await _repository.saveGroups(_groups);
  }

  Future<void> deleteGroup(String name) async {
    _groups.remove(name);
    notifyListeners();
    await _repository.saveGroups(_groups);
  }

  Future<void> toggleInGroup(String group, Channel channel) async {
    final keys = _groups[group];
    if (keys == null) return;
    if (!keys.remove(channel.key)) keys.add(channel.key);
    notifyListeners();
    await _repository.saveGroups(_groups);
  }

  Future<void> addRecent(Channel channel) async {
    _recents
      ..remove(channel.key)
      ..insert(0, channel.key);
    if (_recents.length > maxRecents) _recents.length = maxRecents;
    notifyListeners();
    await _repository.saveRecents(_recents);
  }

  Future<void> clearRecents() async {
    _recents.clear();
    notifyListeners();
    await _repository.saveRecents(_recents);
  }

  /// Chaînes du même pays et de la même catégorie principale.
  List<Channel> similarTo(Channel channel, {int limit = 40}) => [
    for (final other in _playlist?.channels ?? const <Channel>[])
      if (other.key != channel.key &&
          other.country == channel.country &&
          (channel.categories.isEmpty ||
              other.categories.contains(channel.categories.first)))
        other,
  ].take(limit).toList();
}
