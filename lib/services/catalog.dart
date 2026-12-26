import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'channel_index.dart';
import 'labels.dart';
import 'playlist_repository.dart';

/// Une valeur de filtre et le nombre de chaînes concernées.
typedef Facet = ({String value, String label, int count});

/// Playlist publique chargée au premier lancement.
const defaultPlaylist = 'https://iptv-org.github.io/iptv/index.m3u';

/// État du catalogue : sources, chaînes réunies, filtres et favoris.
class Catalog extends ChangeNotifier {
  Catalog(this._repository, {this.index})
    : _sources = _repository.sources,
      _favorites = _repository.favorites,
      _groups = _repository.groups,
      _recents = _repository.recents;

  static const maxRecents = 30;

  /// Un peu moins d'un jour, pour ne pas sauter le lendemain à la même heure.
  static const _maxAge = Duration(hours: 20);
  static const _retryDelay = Duration(minutes: 15);

  final PlaylistRepository _repository;

  /// Annuaire public qui complète les sources.
  final ChannelIndex? index;
  List<PlaylistSource> _sources;
  final Set<int> _unreachable = {};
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
  Future<void>? _last;
  bool _refreshing = false;
  final Map<int, DateTime> _lastAttempts = {};
  int _selection = 0;
  String _query = '';
  String? _category;
  String? _country;
  int? _origin;

  Playlist? get playlist => _playlist;
  bool get loading => _loading;

  /// Sources dans l'ordre de préférence.
  List<PlaylistSource> get sources => List.unmodifiable(_sources);

  /// Le site n'a pas répondu la dernière fois : on utilise sa copie.
  bool isUnreachable(PlaylistSource source) => _unreachable.contains(source.id);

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
      _sources.where((s) => s.id == _origin).firstOrNull;

  /// Les sources actives, avec leur nombre de chaînes.
  List<Facet> get origins => [
    for (final source in _sources)
      if (source.enabled)
        (value: '${source.id}', label: source.label, count: source.count),
  ];
  bool get hasFilters =>
      _query.isNotEmpty ||
      _category != null ||
      _country != null ||
      _origin != null;

  /// Relit les copies gardées sur le téléphone.
  Future<void> restore() => _exclusive(() async {
    await _repository.adoptFormerPlaylist();
    _sources = _repository.sources;
    if (_sources.isNotEmpty) await _rebuild();
  });

  /// Ajoute une source, ou l'actualise si elle est déjà là.
  Future<void> importUrl(String input) => _exclusive(() async {
    final url = parseUserUrl(input);
    final received = await _repository.download(url);
    final known = _sources.where((s) => s.url == url).firstOrNull;
    await _receive(
      known ?? PlaylistSource(id: _newId, label: _newLabel(url), url: url),
      received,
      enable: true,
    );
    await _rebuild(keepFilters: false);
  });

  /// Ajoute un fichier, ou remplace celui du même nom.
  Future<void> importFile(String name, List<int> bytes) => _exclusive(() async {
    final received = await _repository.check(bytes);
    final known = _sources
        .where((s) => s.url == null && s.label == name)
        .firstOrNull;
    await _receive(
      known ?? PlaylistSource(id: _newId, label: name),
      received,
      enable: true,
    );
    await _rebuild(keepFilters: false);
  });

  /// Retélécharge toutes les sources actives. Celles qui échouent gardent
  /// leur ancienne copie, et sont nommées dans l'erreur.
  Future<void> refresh() => _exclusive(() async {
    final failed = await _download(_sources.where((s) => s.enabled));
    await _rebuild();
    if (failed.isEmpty) return;
    final (source, error) = failed.first;
    throw PlaylistException(
      _sources.length == 1
          ? error.message
          : failed.length == 1
          ? '${source.label} : ${error.message}'
          : '${failed.length} sources n’ont pas répondu. '
                'Leur ancienne liste est gardée.',
    );
  });

  /// Actualise en arrière-plan ce qui date de la veille. Sans réseau ou si un
  /// site est en panne, l'ancienne liste reste en place, sans message.
  Future<void> refreshIfOld() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final now = _repository.now();
      bool older(DateTime? date, Duration age) =>
          date == null || now.difference(date).abs() >= age;
      final old = [
        for (final source in _sources)
          if (source.enabled &&
              source.url != null &&
              older(_lastAttempts[source.id], _retryDelay) &&
              (older(source.updatedAt, _maxAge) ||
                  !_repository.hasCopy(source.id)))
            source,
      ];
      for (final source in old) {
        _lastAttempts[source.id] = now;
      }
      final failed = await _download(old);
      final completed = await index?.refreshIfOld() ?? false;
      if (completed || failed.length < old.length) await _exclusive(_rebuild);
    } finally {
      _refreshing = false;
    }
  }

  Future<List<(PlaylistSource, PlaylistException)>> _download(
    Iterable<PlaylistSource> sources,
  ) async {
    final failed = <(PlaylistSource, PlaylistException)>[];
    await Future.wait([
      for (final source in sources)
        if (source.url case final url?)
          () async {
            try {
              final received = await _repository.download(url);
              // Elle a pu être supprimée pendant le téléchargement.
              if (_sources.any((s) => s.id == source.id)) {
                await _receive(source, received);
              }
            } on PlaylistException catch (e) {
              debugPrint('Actualisation de ${source.label} : $e');
              _unreachable.add(source.id);
              failed.add((source, e));
            }
          }(),
    ]);
    return failed;
  }

  Future<void> _receive(
    PlaylistSource source,
    Received received, {
    bool? enable,
  }) async {
    await _repository.write(source.id, received.bytes);
    _unreachable.remove(source.id);
    // Relue maintenant : elle a pu être renommée entre-temps.
    final index = _sources.indexWhere((s) => s.id == source.id);
    final updated = (index < 0 ? source : _sources[index]).copyWith(
      updatedAt: source.url == null ? null : _repository.now(),
      count: received.count,
      enabled: enable,
    );
    index < 0 ? _sources.add(updated) : _sources[index] = updated;
    await _repository.saveSources(_sources);
  }

  int get _newId => _sources.fold(0, (id, s) => s.id > id ? s.id : id) + 1;

  /// L'hôte du site, précisé quand une autre source en vient déjà.
  String _newLabel(Uri url) {
    final file = url.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return _sources.any((s) => s.url?.host == url.host) && file != null
        ? '${url.host} · $file'
        : url.host;
  }

  Future<void> renameSource(PlaylistSource source, String label) async {
    final index = _sources.indexWhere((s) => s.id == source.id);
    if (index < 0) return;
    _sources[index] = _sources[index].copyWith(label: label);
    notifyListeners();
    await _repository.saveSources(_sources);
  }

  Future<void> enableSource(PlaylistSource source, bool enabled) =>
      _exclusive(() async {
        if (!enabled) _keepOne(source);
        final index = _sources.indexWhere((s) => s.id == source.id);
        if (index < 0) return;
        _sources[index] = _sources[index].copyWith(enabled: enabled);
        await _repository.saveSources(_sources);
        await _rebuild();
      });

  /// À qualité égale, les flux de [source] seront essayés en premier.
  Future<void> preferSource(PlaylistSource source) => _exclusive(() async {
    final index = _sources.indexWhere((s) => s.id == source.id);
    if (index <= 0) return;
    _sources.insert(0, _sources.removeAt(index));
    await _repository.saveSources(_sources);
    await _rebuild();
  });

  Future<void> removeSource(PlaylistSource source) => _exclusive(() async {
    _keepOne(source);
    _sources.removeWhere((s) => s.id == source.id);
    await _repository.saveSources(_sources);
    await _repository.delete(source.id);
    await _rebuild();
  });

  void _keepOne(PlaylistSource source) {
    if (_sources.any((s) => s.enabled && s.id != source.id)) return;
    throw const PlaylistException(
      'Gardez au moins une source active : sans elle, plus aucune chaîne.',
    );
  }

  /// Une opération à la fois, dans l'ordre des demandes.
  Future<void> _exclusive(Future<void> Function() action) async {
    final previous = _last;
    final done = Completer<void>();
    _last = done.future;
    _loading = true;
    notifyListeners();
    await previous;
    try {
      await action();
    } finally {
      done.complete();
      if (identical(_last, done.future)) _loading = false;
      notifyListeners();
    }
  }

  Future<void> _rebuild({bool keepFilters = true}) async {
    final playlist = await _repository.merge(
      _sources.where((s) => s.enabled),
      index: index?.path,
    );
    if (playlist.channels.isEmpty) {
      // Copies perdues : l'application repart comme au premier lancement.
      _playlist = null;
      return;
    }
    _playlist = playlist;
    _byKey = {for (final channel in playlist.channels) channel.key: channel};
    for (final channel in playlist.channels) {
      for (final key in channel.aliases) {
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
    // Source désactivée ou supprimée.
    if (!(origin?.enabled ?? false)) _origin = null;
    if (!keepFilters) {
      _query = '';
      _category = _country = _origin = null;
      _selection++;
    }
    _applyFilters();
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

  /// Où la vidéo a été arrêtée la dernière fois.
  Duration? positionOf(Channel channel) => _repository.positionOf(channel.key);
  Future<void> savePosition(Channel channel, Duration? position) =>
      _repository.savePosition(channel.key, position);

  void search(String query) => _filter(() => _query = query);
  void selectCategory(String? value) => _filter(() => _category = value);
  void selectCountry(String? value) => _filter(() => _country = value);

  void selectOrigin(String? value) =>
      _filter(() => _origin = value == null ? null : int.parse(value));

  void clearFilters() => _filter(() {
    _query = '';
    _category = _country = _origin = null;
  });

  /// Montre toutes les chaînes d'une source, sans autre filtre.
  void showSource(PlaylistSource source) => _filter(() {
    _query = '';
    _category = _country = null;
    _origin = source.id;
  });

  void _filter(VoidCallback change) {
    change();
    _selection++;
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
        if ((_origin == null || channel.origins.contains(_origin)) &&
            (_country == null || channel.country == _country) &&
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
