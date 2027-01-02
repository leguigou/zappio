import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/channel.dart';

/// Favoris, habitudes et réglages gardés sur l'appareil.
class UserStore {
  const UserStore(this.preferences);

  final SharedPreferences preferences;

  static const _favoritesKey = 'favorites';
  static const _groupsKey = 'favorites.groups';
  static const _recentsKey = 'recents';
  static const _qualityKey = 'quality';
  static const _audioKey = 'audio_track';
  static const _subtitlesKey = 'subtitles_track';
  static const _debugKey = 'debug';
  static const _positionsKey = 'positions';
  static const _durationsKey = 'durations';
  static const _watchedKey = 'watched';
  static const _postersKey = 'posters';
  static const _maxPositions = 200;
  static const _maxVideos = 2000;

  /// Clés des chaînes favorites, dans l'ordre choisi.
  List<String> get favorites => [...?preferences.getStringList(_favoritesKey)];

  Future<void> saveFavorites(List<String> keys) =>
      preferences.setStringList(_favoritesKey, keys);

  /// Groupes de favoris : nom du groupe et clés de ses chaînes.
  Map<String, Set<String>> get groups {
    final json = preferences.getString(_groupsKey);
    if (json == null) return {};
    return {
      for (final MapEntry(:key, :value)
          in (jsonDecode(json) as Map<String, dynamic>).entries)
        key: {...(value as List).cast<String>()},
    };
  }

  Future<void> saveGroups(Map<String, Set<String>> groups) =>
      preferences.setString(
        _groupsKey,
        jsonEncode({
          for (final MapEntry(:key, :value) in groups.entries)
            key: value.toList(),
        }),
      );

  /// Clés des dernières chaînes regardées, la plus récente en premier.
  List<String> get recents => [...?preferences.getStringList(_recentsKey)];

  Future<void> saveRecents(List<String> keys) =>
      preferences.setStringList(_recentsKey, keys);

  /// Où chaque vidéo a été arrêtée, la plus récente à la fin.
  Map<String, Duration> get positions => _readTimes(_positionsKey);

  Future<void> savePositions(Map<String, Duration> positions) =>
      _saveTimes(_positionsKey, positions, _maxPositions);

  /// Durée des vidéos déjà lancées.
  Map<String, Duration> get durations => _readTimes(_durationsKey);

  Future<void> saveDurations(Map<String, Duration> durations) =>
      _saveTimes(_durationsKey, durations, _maxVideos);

  /// Clés des vidéos vues jusqu'au bout, la plus récente à la fin.
  List<String> get watched => [...?preferences.getStringList(_watchedKey)];

  Future<void> saveWatched(List<String> keys) {
    if (keys.length > _maxVideos) {
      keys.removeRange(0, keys.length - _maxVideos);
    }
    return preferences.setStringList(_watchedKey, keys);
  }

  /// Images déjà vues : `true` pour une affiche en hauteur.
  Map<String, bool> get posters =>
      (jsonDecode(preferences.getString(_postersKey) ?? '{}') as Map).cast();

  Future<void> savePosters(Map<String, bool> posters) {
    while (posters.length > _maxVideos) {
      posters.remove(posters.keys.first);
    }
    return preferences.setString(_postersKey, jsonEncode(posters));
  }

  Map<String, Duration> _readTimes(String key) => {
    for (final MapEntry(:key, :value)
        in (jsonDecode(preferences.getString(key) ?? '{}') as Map).entries)
      key as String: Duration(seconds: value as int),
  };

  /// Oublie les plus anciennes au-delà de [max].
  Future<void> _saveTimes(String key, Map<String, Duration> times, int max) {
    while (times.length > max) {
      times.remove(times.keys.first);
    }
    return preferences.setString(
      key,
      jsonEncode({
        for (final MapEntry(:key, :value) in times.entries)
          key: value.inSeconds,
      }),
    );
  }

  StreamQuality get quality =>
      StreamQuality.values.asNameMap()[preferences.getString(_qualityKey)] ??
      StreamQuality.auto;

  Future<void> saveQuality(StreamQuality quality) =>
      preferences.setString(_qualityKey, quality.name);

  String? get audioChoice => preferences.getString(_audioKey);
  String? get subtitlesChoice => preferences.getString(_subtitlesKey);

  Future<void> saveTracks(String? audio, String? subtitles) async {
    if (audio != null) await preferences.setString(_audioKey, audio);
    if (subtitles != null) {
      await preferences.setString(_subtitlesKey, subtitles);
    }
  }

  bool get debug => preferences.getBool(_debugKey) ?? false;

  Future<void> saveDebug(bool value) => preferences.setBool(_debugKey, value);
}
