import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../models/channel.dart';
import '../../models/playlist_source.dart';
import 'channel_index.dart';
import 'm3u_parser.dart';
import 'user_store.dart';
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

  /// Les choix et habitudes de l'utilisateur.
  late final user = UserStore(preferences);
  final http.Client _client;
  final DateTime Function() now;

  static const _sourcesKey = 'sources';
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
