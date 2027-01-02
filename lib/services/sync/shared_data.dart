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

/// Les noms que peut porter une chaîne ou une vidéo sur cet appareil, celui
/// des favoris à la fin : deux appareils ne regroupent pas toujours les mêmes.
typedef NamesOf = Set<String> Function(String key);

/// Une donnée partagée : sa valeur, `null` une fois retirée, la date de ce
/// choix, et le nom qu'elle porte ici.
typedef _Entry = ({Object? value, int time, String? local});

/// Le journal des favoris, groupes et vidéos commencées : quand chacun a changé
/// pour la dernière fois. En réunissant deux journaux, le choix le plus récent
/// l'emporte, quel que soit l'ordre des échanges.
class SyncJournal {
  SyncJournal();

  SyncJournal.of(SyncJournal other) {
    _entries.addAll(other._entries);
  }

  SyncJournal.fromJson(Map<String, dynamic> json) {
    for (final MapEntry(:key, :value) in json.entries) {
      final [entry, time as int, ...rest] = value as List;
      _entries[key] = (
        value: entry,
        time: time,
        local: rest.firstOrNull as String?,
      );
    }
  }

  static const _favorite = 'f', _group = 'g', _member = 'm';
  static const _position = 'p', _duration = 'd', _seen = 'w';

  /// Au-delà, un retrait est oublié. Le serveur oublie aussi les liens.
  static const _keep = Duration(days: 180);

  final _entries = <String, _Entry>{};

  /// Avec les noms d'ici pour le garder, sans eux pour l'envoyer.
  Map<String, dynamic> toJson({bool withNames = false}) => {
    for (final MapEntry(:key, value: (:value, :time, :local))
        in _entries.entries)
      key: [value, time, if (withNames && local != null) local],
  };

  static Map<String, Object> _flatten(SharedData data) => {
    for (final key in data.favorites) '$_favorite\n$key': true,
    for (final MapEntry(key: name, value: keys) in data.groups.entries) ...{
      '$_group\n$name': true,
      for (final key in keys) '$_member\n$name\n$key': true,
    },
    for (final MapEntry(:key, :value) in data.positions.entries)
      '$_position\n$key': value,
    for (final MapEntry(:key, :value) in data.durations.entries)
      '$_duration\n$key': value,
    for (final key in data.watched) '$_seen\n$key': true,
  };

  /// Ce qui précède la chaîne dans [id], et sa clé.
  static (String, String) _split(String id) {
    final cut = id.lastIndexOf('\n') + 1;
    return (id.substring(0, cut), id.substring(cut));
  }

  /// Les façons dont [id] peut être écrit sur cet appareil.
  static Iterable<String> _aliases(String id, _Entry entry, NamesOf names) {
    if (!id.startsWith(_favorite) && !id.startsWith(_member)) return [id];
    final (prefix, key) = _split(id);
    return {?entry.local, key, ...names(key)}.map((name) => '$prefix$name');
  }

  void _put(String id, Object? value, int time, String? local) {
    final former = _entries.remove(id);
    // Une horloge en retard ne doit pas faire perdre un choix fait après.
    final after = former == null ? time : former.time + 1;
    _entries[id] = (
      value: value,
      time: time > after ? time : after,
      local: local,
    );
  }

  /// Note ce qui a changé sur cet appareil depuis la dernière fois.
  void record(SharedData now, NamesOf names, {DateTime? at}) {
    final time = (at ?? DateTime.now()).millisecondsSinceEpoch;
    final current = _flatten(now);
    final known = <String>{};
    final removed = <String, String>{};
    for (final MapEntry(key: id, value: entry) in [..._entries.entries]) {
      if (entry.value == null) {
        if (_isOld(entry.time, time)) {
          _entries.remove(id);
        } else if (entry.local case final local?) {
          removed['${_split(id).$1}$local'] = id;
        }
        continue;
      }
      final found = _aliases(
        id,
        entry,
        names,
      ).where(current.containsKey).firstOrNull;
      if (found == null) {
        _put(id, null, time, entry.local);
        if (entry.local case final local?) {
          removed['${_split(id).$1}$local'] = id;
        }
        continue;
      }
      known.add(found);
      final local = found == id ? entry.local : _split(found).$2;
      if (entry.value != current[found]) {
        _put(id, current[found], time, local);
      } else if (local != entry.local) {
        _entries[id] = (value: entry.value, time: entry.time, local: local);
      }
    }
    for (final MapEntry(key: id, :value) in current.entries) {
      if (known.contains(id)) continue;
      // Remis après avoir été retiré : sous le nom que l'autre connaît.
      final former = removed[id] ?? id;
      _put(former, value, time, _entries[former]?.local);
    }
  }

  static bool _isOld(int time, int now) => now - time > _keep.inMilliseconds;

  /// Reprend de [other] ce qui est plus récent. Renvoie `true` si des données
  /// de cet appareil sont à changer.
  bool merge(SyncJournal other, {DateTime? at}) {
    final now = (at ?? DateTime.now()).millisecondsSinceEpoch;
    var changed = false;
    for (final MapEntry(key: id, value: (:value, :time, local: _))
        in other._entries.entries) {
      final mine = _entries[id];
      if (mine == null) {
        if (value == null && _isOld(time, now)) continue;
      } else if (time < mine.time ||
          // À la même date, les deux appareils doivent choisir pareil.
          time == mine.time && '$value'.compareTo('${mine.value}') <= 0) {
        continue;
      }
      changed |= mine?.value != value;
      _entries
        ..remove(id)
        ..[id] = (value: value, time: time, local: mine?.local);
    }
    return changed;
  }

  /// Ce que [now] devient une fois à jour, sources à part. L'ordre de
  /// l'appareil est gardé, les nouveautés viennent à la fin.
  SharedData applyTo(SharedData now, NamesOf names) {
    final current = _flatten(now);
    final live = <String, Object>{};
    for (final MapEntry(key: id, value: entry) in _entries.entries) {
      if (entry.value case final value?) {
        final aliases = _aliases(id, entry, names);
        live[aliases.where(current.containsKey).firstOrNull ?? aliases.last] =
            value;
      }
    }
    final sorted = {for (final id in current.keys) id: ?live[id], ...live};
    Iterable<(String, Object)> of(String kind) sync* {
      for (final MapEntry(key: id, :value) in sorted.entries) {
        if (id.startsWith('$kind\n')) yield (id.substring(2), value);
      }
    }

    return SharedData(
      sources: now.sources,
      favorites: [for (final (key, _) in of(_favorite)) key],
      groups: {
        for (final (name, _) in of(_group))
          name: [
            for (final (id, _) in of(_member))
              if (_split(id) case (final prefix, final key)
                  when prefix == '$name\n')
                key,
          ],
      },
      positions: {for (final (key, value) in of(_position)) key: value as int},
      durations: {for (final (key, value) in of(_duration)) key: value as int},
      watched: [for (final (key, _) in of(_seen)) key],
    );
  }
}
