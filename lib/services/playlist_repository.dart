import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import 'm3u_parser.dart';

/// Échec d'import, avec un message affichable tel quel.
class PlaylistException implements Exception {
  const PlaylistException(this.message);
  final String message;

  @override
  String toString() => message;
}

class Playlist {
  const Playlist({required this.label, required this.channels, this.url});

  /// Nom affiché : hôte du site ou nom du fichier.
  final String label;
  final List<Channel> channels;

  /// Adresse d'origine, absente pour un fichier local.
  final Uri? url;
}

/// Télécharge ou lit les playlists et garde la dernière sur l'appareil, pour
/// que l'application redémarre sans réseau.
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

  static const _labelKey = 'playlist.label';
  static const _urlKey = 'playlist.url';
  static const _dateKey = 'playlist.date';
  static const _favoritesKey = 'favorites';
  static const _groupsKey = 'favorites.groups';
  static const _recentsKey = 'recents';
  static const _qualityKey = 'quality';
  static const _debugKey = 'debug';
  static const _timeout = Duration(seconds: 60);

  File get _cache => File('${directory.path}/playlist.m3u');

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

  StreamQuality get quality =>
      StreamQuality.values.asNameMap()[preferences.getString(_qualityKey)] ??
      StreamQuality.auto;

  Future<void> saveQuality(StreamQuality quality) =>
      preferences.setString(_qualityKey, quality.name);

  bool get debug => preferences.getBool(_debugKey) ?? false;

  Future<void> saveDebug(bool value) => preferences.setBool(_debugKey, value);

  /// Date du dernier téléchargement, inconnue pour un fichier local.
  DateTime? get updatedAt {
    final date = preferences.getInt(_dateKey);
    return date == null ? null : DateTime.fromMillisecondsSinceEpoch(date);
  }

  /// La dernière playlist importée, ou `null` au premier lancement.
  Future<Playlist?> loadLast() async {
    final label = preferences.getString(_labelKey);
    if (label == null || !await _cache.exists()) return null;
    final url = preferences.getString(_urlKey);
    return _parse(
      await _cache.readAsBytes(),
      label: label,
      url: url == null ? null : Uri.parse(url),
    );
  }

  Future<Playlist> importUrl(String input) async {
    final (playlist, bytes) = await download(input);
    await save(playlist, bytes);
    return playlist;
  }

  /// Télécharge et analyse une playlist sans toucher à celle enregistrée.
  Future<(Playlist, List<int>)> download(String input) async {
    final url = parseUserUrl(input);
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
    final bytes = response.bodyBytes;
    return (await _parse(bytes, label: url.host, url: url), bytes);
  }

  Future<Playlist> importFile(String name, List<int> bytes) async {
    final playlist = await _parse(bytes, label: name);
    await save(playlist, bytes);
    return playlist;
  }

  /// Remplace la playlist enregistrée. Seulement après une analyse réussie :
  /// un import raté ne doit pas écraser la précédente.
  Future<void> save(Playlist playlist, List<int> bytes) async {
    final url = playlist.url;
    await _cache.writeAsBytes(bytes, flush: true);
    await preferences.setString(_labelKey, playlist.label);
    if (url == null) {
      await preferences.remove(_urlKey);
      await preferences.remove(_dateKey);
    } else {
      await preferences.setString(_urlKey, url.toString());
      await preferences.setInt(_dateKey, now().millisecondsSinceEpoch);
    }
  }

  /// Hors du fil d'affichage : une grosse playlist pèse plusieurs mégaoctets.
  static Future<Playlist> _parse(
    List<int> bytes, {
    required String label,
    Uri? url,
  }) async {
    try {
      final channels = await Isolate.run(
        () => parseM3u(decodePlaylist(bytes), source: url),
      );
      return Playlist(label: label, channels: channels, url: url);
    } on M3uFormatException catch (e) {
      throw PlaylistException(e.message);
    }
  }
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
