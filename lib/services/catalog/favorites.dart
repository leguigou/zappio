import '../../models/channel.dart';
import '../sync/shared_data.dart';
import 'catalog_base.dart';

/// Favoris, groupes de favoris et chaînes récentes.
mixin Favorites on CatalogBase {
  static const maxRecents = 30;

  late final List<String> _favorites = user.favorites;
  late final Map<String, Set<String>> _groups = user.groups;
  late final List<String> _recents = user.recents;

  /// Les favoris présents dans la playlist courante. Les autres restent
  /// enregistrés : ils reviennent si la chaîne réapparaît.
  List<Channel> favorites({String? group}) => resolve(
    group == null
        ? _favorites
        : _favorites.where(_groups[group]?.contains ?? (_) => false),
  );

  List<Channel> favoriteChannels({String? group}) => [
    for (final channel in favorites(group: group))
      if (!channel.isVideo) channel,
  ];

  List<Channel> get favoriteVideos => [
    for (final channel in favorites())
      if (channel.isVideo) channel,
  ];

  List<String> get groups => _groups.keys.toList();

  /// Une série n'a pas de clé à elle : son premier épisode la représente. Le
  /// cœur est ainsi le même sur sa fiche et sur chacun de ses épisodes.
  String favoriteKey(Channel channel) =>
      library.showOf(channel)?.episodes.first.video.key ?? channel.key;

  bool isFavorite(Channel channel) => _favorites.contains(favoriteKey(channel));

  bool isInGroup(String group, Channel channel) =>
      _groups[group]?.contains(channel.key) ?? false;

  Future<void> toggleFavorite(Channel channel) async {
    final key = favoriteKey(channel);
    if (!_favorites.remove(key)) {
      _favorites.add(key);
    } else {
      for (final keys in _groups.values) {
        keys.remove(key);
      }
    }
    notifyListeners();
    await user.saveFavorites(_favorites);
    await user.saveGroups(_groups);
  }

  /// Place [channel] juste avant [before], ou à la fin si [before] est nul.
  Future<void> moveFavorite(Channel channel, {Channel? before}) async {
    if (channel.key == before?.key || !_favorites.remove(channel.key)) return;
    final index = before == null ? -1 : _favorites.indexOf(before.key);
    _favorites.insert(index < 0 ? _favorites.length : index, channel.key);
    notifyListeners();
    await user.saveFavorites(_favorites);
  }

  Future<void> createGroup(String name) async {
    _groups.putIfAbsent(name, () => {});
    notifyListeners();
    await user.saveGroups(_groups);
  }

  Future<void> deleteGroup(String name) async {
    _groups.remove(name);
    notifyListeners();
    await user.saveGroups(_groups);
  }

  Future<void> toggleInGroup(String group, Channel channel) async {
    final keys = _groups[group];
    if (keys == null) return;
    if (!keys.remove(channel.key)) keys.add(channel.key);
    notifyListeners();
    await user.saveGroups(_groups);
  }

  /// Dernières chaînes regardées. Les vidéos ont leur propre reprise.
  List<Channel> get recents => [
    for (final channel in resolve(_recents))
      if (!channel.isVideo) channel,
  ];

  Future<void> addRecent(Channel channel) async {
    if (isVideo(channel)) return;
    _recents
      ..remove(channel.key)
      ..insert(0, channel.key);
    if (_recents.length > maxRecents) _recents.length = maxRecents;
    notifyListeners();
    await user.saveRecents(_recents);
  }

  Future<void> clearRecents() async {
    _recents.clear();
    notifyListeners();
    await user.saveRecents(_recents);
  }

  /// Les noms possibles d'un favori ici. Voir [NamesOf].
  Set<String> namesOf(String key) => {
    key,
    if (channelOf(key) case final channel?) ...[
      channel.key,
      favoriteKey(channel),
    ],
  };

  List<String> get sharedFavorites => [..._favorites];
  Map<String, List<String>> get sharedGroups => {
    for (final MapEntry(:key, :value) in _groups.entries) key: [...value],
  };

  /// À appeler quand les chaînes changent : leurs versions ont pu être réunies.
  void adoptGroupedKeys() {
    // Un épisode mis en favori désigne désormais sa série.
    replaceAll(_favorites, {
      for (final key in _favorites)
        if (channelOf(key) case final channel?) favoriteKey(channel) else key,
    });
    replaceAll(_recents, _recents.map(groupedKey).toSet());
    for (final MapEntry(:key, :value) in _groups.entries) {
      _groups[key] = value.map(groupedKey).toSet();
    }
  }

  /// Applique ce qui a changé sur l'autre appareil.
  void mergeFavorites(SharedData before, SharedData after) {
    replaceAll(
      _favorites,
      mergeLists(_favorites, before.favorites, after.favorites),
    );
    for (final name in {...before.groups.keys, ...after.groups.keys}) {
      final merged = mergeLists(
        [...?_groups[name]],
        [...?before.groups[name]],
        [...?after.groups[name]],
      );
      merged.isEmpty && !after.groups.containsKey(name)
          ? _groups.remove(name)
          : _groups[name] = merged.toSet();
    }
  }

  Future<void> saveFavorites() async {
    await user.saveFavorites(_favorites);
    await user.saveGroups(_groups);
  }
}
