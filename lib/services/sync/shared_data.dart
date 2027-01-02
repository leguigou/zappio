import 'package:flutter/foundation.dart';

/// Une source, telle qu'un téléphone la transmet à sa télé.
typedef SharedSource = ({String url, String label, bool enabled});

/// Ce qu'un téléphone et sa télé partagent. Les playlists importées depuis un
/// fichier n'en font pas partie : la télé ne saurait pas où les retrouver.
@immutable
class SharedData {
  const SharedData({
    this.sources = const [],
    this.favorites = const [],
    this.groups = const {},
    this.positions = const {},
    this.durations = const {},
    this.watched = const [],
  });

  SharedData.fromJson(Map<String, dynamic> json)
    : sources = [
        for (final source in json['sources'] as List)
          (
            url: (source as Map)['url'] as String,
            label: source['label'] as String,
            enabled: source['enabled'] as bool,
          ),
      ],
      favorites = _strings(json['favorites']),
      groups = {
        for (final MapEntry(:key, :value) in (json['groups'] as Map).entries)
          key as String: _strings(value),
      },
      positions = (json['positions'] as Map).cast(),
      durations = (json['durations'] as Map).cast(),
      watched = _strings(json['watched']);

  final List<SharedSource> sources;
  final List<String> favorites;
  final Map<String, List<String>> groups;

  /// En secondes, la plus récente à la fin.
  final Map<String, int> positions;
  final Map<String, int> durations;
  final List<String> watched;

  SharedData copyWith({List<SharedSource>? sources, List<String>? favorites}) =>
      SharedData(
        sources: sources ?? this.sources,
        favorites: favorites ?? this.favorites,
        groups: groups,
        positions: positions,
        durations: durations,
        watched: watched,
      );

  Map<String, dynamic> toJson() => {
    'sources': [
      for (final (:url, :label, :enabled) in sources)
        {'url': url, 'label': label, 'enabled': enabled},
    ],
    'favorites': favorites,
    'groups': groups,
    'positions': positions,
    'durations': durations,
    'watched': watched,
  };

  static List<String> _strings(Object? json) => (json! as List).cast<String>();
}

/// Applique à [mine] ce qui a changé entre [before] et [after]. Ce que la télé
/// a ajouté ou retiré d'elle-même reste.
List<T> mergeLists<T>(List<T> mine, List<T> before, List<T> after) {
  final own = mine.toSet(), old = before.toSet(), wanted = after.toSet();
  return {
    for (final item in after)
      if (own.contains(item) || !old.contains(item)) item,
    for (final item in mine)
      if (wanted.contains(item) || !old.contains(item)) item,
  }.toList();
}

/// De même, valeur par valeur. Ce qui a changé passe à la fin.
Map<K, V> mergeMaps<K, V>(Map<K, V> mine, Map<K, V> before, Map<K, V> after) {
  final merged = {...mine};
  for (final MapEntry(:key, :value) in before.entries) {
    if (!after.containsKey(key) && merged[key] == value) merged.remove(key);
  }
  for (final MapEntry(:key, :value) in after.entries) {
    if (before[key] == value) continue;
    merged
      ..remove(key)
      ..[key] = value;
  }
  return merged;
}
