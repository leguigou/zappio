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
  }) : _client = client ?? http.Client();

  final Directory directory;
  final SharedPreferences preferences;
  final http.Client _client;

  static const _labelKey = 'playlist.label';
  static const _urlKey = 'playlist.url';
  static const _favoritesKey = 'favorites';
  static const _timeout = Duration(seconds: 60);

  File get _cache => File('${directory.path}/playlist.m3u');

  Set<String> get favorites =>
      (preferences.getStringList(_favoritesKey) ?? const []).toSet();

  Future<void> saveFavorites(Set<String> keys) =>
      preferences.setStringList(_favoritesKey, keys.toList());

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
    return _import(response.bodyBytes, label: url.host, url: url);
  }

  Future<Playlist> importFile(String name, List<int> bytes) =>
      _import(bytes, label: name);

  Future<Playlist> _import(
    List<int> bytes, {
    required String label,
    Uri? url,
  }) async {
    final playlist = await _parse(bytes, label: label, url: url);
    // Seulement après une analyse réussie : un import raté ne doit pas
    // écraser la playlist précédente.
    await _cache.writeAsBytes(bytes, flush: true);
    await preferences.setString(_labelKey, label);
    if (url == null) {
      await preferences.remove(_urlKey);
    } else {
      await preferences.setString(_urlKey, url.toString());
    }
    return playlist;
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
