import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../models/channel.dart';
import 'channel_index.dart';
import 'm3u_parser.dart';
import 'variants.dart';

/// Échec d'import, avec un message affichable tel quel.
class PlaylistException implements Exception {
  const PlaylistException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Toutes les chaînes des sources actives, doublons réunis.
class Playlist {
  const Playlist(this.channels);

  final List<Channel> channels;
}

/// Une playlist ajoutée par l'utilisateur.
class PlaylistSource {
  const PlaylistSource({
    required this.id,
    required this.label,
    this.url,
    this.file,
    this.updatedAt,
    this.enabled = true,
    this.count = 0,
    this.videos = 0,
  });

  PlaylistSource.fromJson(Map<String, dynamic> json)
    : id = json['id'] as int,
      label = json['label'] as String,
      url = switch (json['url']) {
        final String url => Uri.parse(url),
        _ => null,
      },
      file = json['file'] as String?,
      updatedAt = switch (json['date']) {
        final int date => DateTime.fromMillisecondsSinceEpoch(date),
        _ => null,
      },
      enabled = json['enabled'] as bool,
      count = json['count'] as int,
      videos = json['videos'] as int? ?? 0;

  final int id;

  /// Nom affiché : hôte du site, nom du fichier, ou choisi par l'utilisateur.
  final String label;

  /// Adresse d'origine, absente pour un fichier local.
  final Uri? url;

  /// Nom du fichier importé, pour le reconnaître même renommé dans Zappio.
  final String? file;

  /// Dernier téléchargement, inconnu pour un fichier local.
  final DateTime? updatedAt;
  final bool enabled;

  /// Nombre de chaînes et de vidéos, avant réunion avec les autres sources.
  final int count;
  final int videos;

  PlaylistSource copyWith({
    String? label,
    String? file,
    DateTime? updatedAt,
    bool? enabled,
    int? count,
    int? videos,
  }) => PlaylistSource(
    id: id,
    url: url,
    file: file ?? this.file,
    label: label ?? this.label,
    updatedAt: updatedAt ?? this.updatedAt,
    enabled: enabled ?? this.enabled,
    count: count ?? this.count,
    videos: videos ?? this.videos,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'url': url?.toString(),
    'file': file,
    'date': updatedAt?.millisecondsSinceEpoch,
    'enabled': enabled,
    'count': count,
    'videos': videos,
  };
}

/// Une playlist reçue, déjà vérifiée.
typedef Received = ({List<int> bytes, int count, int videos});

/// Télécharge ou lit les playlists et les garde sur l'appareil, pour que
/// l'application redémarre sans réseau.
class PlaylistRepository {
  PlaylistRepository({
    required this.directory,
    required this.preferences,
    http.Client? client,
    this.now = DateTime.now,
  }) : _client = client ?? http.Client();

  final Directory directory;
  final SharedPreferences preferences;
  final http.Client _client;
  final DateTime Function() now;

  static const _sourcesKey = 'sources';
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
  static const _timeout = Duration(seconds: 60);

  File _file(int id) => File('${directory.path}/sources/$id.m3u');

  /// Sources dans l'ordre de préférence.
  List<PlaylistSource> get sources => [
    for (final json
        in jsonDecode(preferences.getString(_sourcesKey) ?? '[]') as List)
      PlaylistSource.fromJson(json as Map<String, dynamic>),
  ];

  Future<void> saveSources(List<PlaylistSource> sources) =>
      preferences.setString(_sourcesKey, jsonEncode(sources));

  /// Jusqu'à la 0.5, il n'y avait qu'une playlist : elle devient la première
  /// source.
  Future<void> adoptFormerPlaylist() async {
    const label = 'playlist.label',
        url = 'playlist.url',
        date = 'playlist.date';
    final former = File('${directory.path}/playlist.m3u');
    if (preferences.containsKey(_sourcesKey) ||
        !preferences.containsKey(label) ||
        !await former.exists()) {
      return;
    }
    await _file(1).parent.create(recursive: true);
    await former.copy(_file(1).path);
    await saveSources([
      PlaylistSource.fromJson({
        'id': 1,
        'label': preferences.getString(label),
        'url': preferences.getString(url),
        'date': preferences.getInt(date),
        'enabled': true,
        'count': 0,
      }),
    ]);
    await former.delete();
    for (final key in [label, url, date]) {
      await preferences.remove(key);
    }
  }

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

  /// Télécharge et vérifie une playlist, sans l'enregistrer.
  Future<Received> download(Uri url) async {
    final http.Response response;
    try {
      response = await _client.get(url).timeout(_timeout);
    } on TimeoutException {
      throw const PlaylistException('Le site met trop de temps à répondre.');
    } on Exception {
      throw const PlaylistException(
        "Impossible de joindre ce site. Vérifiez l'adresse et la connexion.",
      );
    }
    if (response.statusCode != 200) {
      throw PlaylistException(
        'Le site a refusé la demande (code ${response.statusCode}).',
      );
    }
    return check(response.bodyBytes, url: url);
  }

  /// Vérifie que [bytes] contient des chaînes : un import raté ne doit pas
  /// écraser une copie qui marche.
  Future<Received> check(List<int> bytes, {Uri? url}) async {
    try {
      final (count, videos) = await Isolate.run(() {
        final channels = parseM3u(decodePlaylist(bytes), source: url);
        final videos = channels.where((c) => c.isVideo).length;
        return (channels.length - videos, videos);
      });
      return (bytes: bytes, count: count, videos: videos);
    } on M3uFormatException catch (e) {
      throw PlaylistException(e.message);
    }
  }

  bool hasCopy(int id) => _file(id).existsSync();

  Future<void> write(int id, List<int> bytes) async {
    final file = _file(id);
    await file.parent.create(recursive: true);
    // Une coupure pendant l'écriture ne doit pas abîmer l'ancienne copie.
    final part = File('${file.path}.part');
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(file.path);
  }

  Future<void> delete(int id) async {
    if (hasCopy(id)) await _file(id).delete();
  }

  /// Réunit les copies de [sources], dans leur ordre, complétées par
  /// l'annuaire [index] s'il existe. Hors du fil d'affichage : une grosse
  /// playlist pèse plusieurs mégaoctets.
  Future<Playlist> merge(Iterable<PlaylistSource> sources, {String? index}) {
    final files = [
      for (final s in sources) (id: s.id, path: _file(s.id).path, url: s.url),
    ];
    return Isolate.run(() => _merge(files, index));
  }

  static Playlist _merge(
    List<({int id, String path, Uri? url})> files,
    String? index,
  ) {
    final channels = <Channel>[];
    for (final (:id, :path, :url) in files) {
      try {
        final bytes = File(path).readAsBytesSync();
        channels.addAll(
          parseM3u(
            decodePlaylist(bytes),
            source: url,
          ).map((c) => c.copyWith(origins: {id})),
        );
      } on Exception catch (e) {
        // Une copie abîmée ne doit pas priver des autres sources.
        debugPrint('Source illisible : $e');
      }
    }
    final reader = index == null ? null : IndexReader.open(index);
    if (reader == null) return Playlist(_group(channels, files.length));
    try {
      final identified = channels.map(reader.identify).toList();
      return Playlist(groupVariants(identified).map(reader.complete).toList());
    } on SqliteException catch (e) {
      debugPrint('Annuaire des chaînes : $e');
      return Playlist(_group(channels, files.length));
    } finally {
      reader.close();
    }
  }

  /// Chaque source a déjà réuni ses propres versions.
  static List<Channel> _group(List<Channel> channels, int sources) =>
      sources > 1 ? groupVariants(channels) : channels;
}

/// Les playlists sont en UTF-8, sauf d'anciennes encore en Latin-1.
String decodePlaylist(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Accepte une adresse saisie à la main, avec ou sans `https://`.
Uri parseUserUrl(String input) {
  var text = input.trim();
  if (!text.contains('://')) text = 'https://$text';
  final url = Uri.tryParse(text);
  if (url == null ||
      !(url.isScheme('http') || url.isScheme('https')) ||
      !url.host.contains('.')) {
    throw const PlaylistException(
      'Adresse invalide. Exemple : https://site.fr/playlist.m3u',
    );
  }
  return url;
}
