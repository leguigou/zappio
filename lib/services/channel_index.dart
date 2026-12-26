import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import '../models/channel.dart';
import 'device.dart';
import 'labels.dart';
import 'variants.dart';

/// Annuaire public d'iptv-org : autres noms et logos des chaînes, et flux de
/// secours. Téléchargé en Wi-Fi seulement, il complète les playlists sans
/// jamais être indispensable.
class ChannelIndex {
  ChannelIndex({
    required this.path,
    required this.preferences,
    http.Client? client,
    this.device = readDevice,
    this.now = DateTime.now,
  }) : _client = client ?? http.Client();

  static const _site = 'https://iptv-org.github.io/api';
  static const _streamsKey = 'index.streams';
  static const _channelsKey = 'index.channels';
  static const _streamsAge = Duration(hours: 20);
  static const _channelsAge = Duration(days: 7);
  static const _retryDelay = Duration(minutes: 15);

  final String path;
  final SharedPreferences preferences;
  final Future<DeviceState?> Function() device;
  final DateTime Function() now;
  final http.Client _client;
  DateTime? _lastAttempt;

  /// Date des derniers flux de secours reçus.
  DateTime? get updatedAt => _date(_streamsKey);

  DateTime? _date(String key) {
    final date = preferences.getInt(key);
    return date == null ? null : DateTime.fromMillisecondsSinceEpoch(date);
  }

  /// Actualise ce qui a vieilli. Renvoie `true` si quelque chose a changé.
  /// Sans Wi-Fi ou si le site est en panne, l'ancien annuaire reste en place.
  Future<bool> refreshIfOld() async {
    bool older(DateTime? date, Duration age) =>
        date == null || now().difference(date).abs() >= age;
    final missing = !File(path).existsSync();
    final streams = missing || older(updatedAt, _streamsAge);
    final channels = missing || older(_date(_channelsKey), _channelsAge);
    if (!(streams || channels) || !older(_lastAttempt, _retryDelay)) {
      return false;
    }
    if (!((await device())?.wifi ?? false)) return false;
    _lastAttempt = now();
    try {
      final files = await Future.wait([
        if (streams) _download('streams'),
        if (channels) ...[_download('channels'), _download('logos')],
      ]);
      final path = this.path;
      await Isolate.run(
        () => writeIndex(
          path,
          streams: streams ? files.first : null,
          channels: channels ? files[files.length - 2] : null,
          logos: channels ? files.last : null,
        ),
      );
    } on Exception catch (e) {
      debugPrint('Annuaire des chaînes : $e');
      return false;
    }
    final date = now().millisecondsSinceEpoch;
    if (streams) await preferences.setInt(_streamsKey, date);
    if (channels) await preferences.setInt(_channelsKey, date);
    return true;
  }

  Future<Uint8List> _download(String name) async {
    final response = await _client
        .get(Uri.parse('$_site/$name.json'))
        .timeout(const Duration(seconds: 90));
    if (response.statusCode != 200) {
      throw HttpException('$name : code ${response.statusCode}');
    }
    return response.bodyBytes;
  }
}

/// À changer avec la structure : l'ancienne base est alors refaite.
const _version = 1;

/// Remplace les parties fournies de l'annuaire, au format JSON d'iptv-org.
void writeIndex(
  String path, {
  List<int>? streams,
  List<int>? channels,
  List<int>? logos,
}) {
  List<Map<String, dynamic>> read(List<int> bytes) =>
      (jsonDecode(utf8.decode(bytes)) as List).cast<Map<String, dynamic>>();

  final db = _openForWriting(path);
  try {
    db.execute('BEGIN');
    if (channels != null && logos != null) {
      final logoOf = <String, String>{};
      for (final logo in read(logos)) {
        final id = logo['channel'] as String;
        // Le logo général plutôt que celui d'une déclinaison.
        if (logo['in_use'] == true && logo['feed'] == null) {
          logoOf[id] = logo['url'] as String;
        } else {
          logoOf.putIfAbsent(id, () => logo['url'] as String);
        }
      }
      db.execute('DELETE FROM channel; DELETE FROM name;');
      final addChannel = db.prepare(
        'INSERT OR IGNORE INTO channel VALUES (?, ?, ?, ?)',
      );
      final addName = db.prepare('INSERT OR IGNORE INTO name VALUES (?, ?)');
      for (final channel in read(channels)) {
        final id = channel['id'] as String;
        final name = channel['name'] as String;
        addChannel.execute([
          id,
          name,
          (channel['country'] as String).toLowerCase(),
          logoOf[id],
        ]);
        // Une chaîne disparue ne doit pas rendre un nom ambigu.
        if (channel['closed'] != null) continue;
        for (final other in {name, ...?channel['alt_names'] as List?}) {
          final match = _matchable(other as String);
          if (match.isNotEmpty) addName.execute([match, id]);
        }
      }
      addChannel.close();
      addName.close();
    }
    if (streams != null) {
      db.execute('DELETE FROM stream');
      final add = db.prepare(
        'INSERT INTO stream VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      );
      for (final stream in read(streams)) {
        final channel = stream['channel'] as String?;
        if (channel == null) continue;
        add.execute([
          channel,
          stream['feed'],
          stream['title'],
          stream['url'],
          int.tryParse(
            '${stream['quality'] ?? ''}'.replaceAll(RegExp('[ip]\$'), ''),
          ),
          (stream['labels'] as List? ?? const []).join(';'),
          stream['user_agent'],
          stream['referrer'],
        ]);
      }
      add.close();
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    db.close();
  }
}

Database _openForWriting(String path) {
  try {
    return _create(path);
  } on SqliteException {
    // Base abîmée : ce n'est qu'une copie, on la refait.
    for (final suffix in const ['', '-journal']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.deleteSync();
    }
    return _create(path);
  }
}

Database _create(String path) {
  final db = sqlite3.open(path);
  try {
    db.execute('PRAGMA busy_timeout = 5000');
    if (db.userVersion != _version) {
      db.execute('''
        DROP TABLE IF EXISTS channel;
        DROP TABLE IF EXISTS name;
        DROP TABLE IF EXISTS stream;
        CREATE TABLE channel (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, country TEXT NOT NULL,
          logo TEXT
        ) WITHOUT ROWID;
        CREATE TABLE name (
          name TEXT NOT NULL, channel TEXT NOT NULL,
          PRIMARY KEY (name, channel)
        ) WITHOUT ROWID;
        CREATE TABLE stream (
          channel TEXT NOT NULL, feed TEXT, title TEXT, url TEXT NOT NULL,
          height INTEGER, notes TEXT NOT NULL, user_agent TEXT, referrer TEXT
        );
        CREATE INDEX stream_channel ON stream (channel);
      ''');
      db.userVersion = _version;
    }
    return db;
  } on SqliteException {
    db.close();
    rethrow;
  }
}

/// Lecture de l'annuaire, à utiliser hors du fil d'affichage.
class IndexReader {
  IndexReader._(this._db);

  /// `null` si l'annuaire est absent, illisible ou d'une autre version.
  static IndexReader? open(String path) {
    if (!File(path).existsSync()) return null;
    Database? db;
    try {
      db = sqlite3.open(path, mode: OpenMode.readOnly)
        ..execute('PRAGMA busy_timeout = 5000');
      if (db.userVersion == _version) return IndexReader._(db);
    } on SqliteException catch (e) {
      debugPrint('Annuaire des chaînes : $e');
    }
    db?.close();
    return null;
  }

  /// Au-delà, une chaîne en panne ferait patienter trop longtemps.
  static const _maxBackups = 3;

  final Database _db;
  late final _channel = _db.prepare('SELECT * FROM channel WHERE id = ?');
  late final _named = _db.prepare(
    'SELECT channel.* FROM name JOIN channel ON channel.id = name.channel '
    'WHERE name.name = ?',
  );
  late final _streams = _db.prepare('SELECT * FROM stream WHERE channel = ?');

  void close() => _db.close();

  /// [channel] sous son identifiant public, quand son nom et son pays ne
  /// laissent aucun doute. Sinon, telle quelle.
  Channel identify(Channel channel) {
    final id = _baseId(channel.tvgId);
    if (id.isNotEmpty && _channel.select([id]).isNotEmpty) return channel;
    final country = _countryOf(channel);
    for (final name in {
      _matchable(channel.name),
      _matchable(channel.name.replaceFirst(_number, '')),
    }) {
      if (name.isEmpty) continue;
      final found = [
        for (final row in _named.select([name]))
          if (country == null || row['country'] == country) row,
      ];
      if (found.length > 1) return channel;
      if (found.isEmpty) continue;
      return Channel(
        name: found.single['name'] as String,
        tvgId: found.single['id'] as String,
        logo: channel.logo,
        categories: channel.categories,
        sources: channel.sources,
        aliases: [channel.key, ...channel.aliases],
      );
    }
    return channel;
  }

  /// [channel] avec le logo qui lui manque et ses flux de secours.
  Channel complete(Channel channel) {
    final id = _baseId(channel.tvgId);
    if (id.isEmpty) return channel;
    var logo = channel.logo;
    if (logo == null) {
      final url = _channel.select([id]).firstOrNull?['logo'] as String?;
      logo = url == null ? null : Uri.tryParse(url);
    }
    final backups = _backups(channel, id);
    if (backups.isEmpty && logo == channel.logo) return channel;
    return Channel(
      name: channel.name,
      tvgId: channel.tvgId,
      logo: logo,
      categories: channel.categories,
      sources: [...channel.sources, ...backups],
      aliases: channel.aliases,
    );
  }

  List<StreamSource> _backups(Channel channel, String id) {
    final rows = _streams.select([id]);
    if (rows.isEmpty) return const [];
    // « France 24 » en arabe n'est pas un secours pour la version française :
    // il faut la même déclinaison, ou qu'il n'y en ait qu'une.
    final keys = {channel.tvgId, ...channel.aliases};
    final single = rows.map((r) => r['feed']).toSet().length == 1;
    final known = {for (final source in channel.sources) source.url};
    final backups = <StreamSource>[];
    for (final row in rows) {
      final feed = row['feed'] as String?;
      final sameFeed =
          keys.contains(feed == null ? id : '$id@$feed') ||
          (single && keys.contains(id));
      final url = Uri.tryParse(row['url'] as String);
      if (!sameFeed || url == null || !known.add(url)) continue;
      backups.add(
        StreamSource(
          name: row['title'] as String? ?? channel.name,
          url: url,
          height: row['height'] as int?,
          notes: [
            for (final note in (row['notes'] as String).split(';'))
              if (note.isNotEmpty) note,
          ],
          userAgent: row['user_agent'] as String?,
          referrer: row['referrer'] as String?,
          backup: true,
        ),
      );
    }
    backups.sort((a, b) {
      final byNotes = a.notes.length.compareTo(b.notes.length);
      return byNotes != 0 ? byNotes : b.rank.compareTo(a.rank);
    });
    return backups.take(_maxBackups).toList();
  }

  static String _baseId(String tvgId) => tvgId.split('@').first;
}

/// « 2 - France 2 », comme dans les listes des box.
final _number = RegExp(r'^\s*\d{1,3}\s*[-.]\s+');

/// « FR | TF1 », « FR: TF1 » ou un groupe « FR | HD ».
final _prefix = RegExp(r'^\W*([A-Za-z]{2})\s*[|:]\s*');
final _bracketed = RegExp(r'\s*[(\[].*?[)\]]');
final _separators = RegExp(r'[^\p{L}\p{N}+]', unicode: true);

String _matchable(String name) =>
    normalize(splitQuality(name.replaceFirst(_prefix, '')).name)
        .replaceAll(_bracketed, '')
        .replaceAll('&', '+')
        .replaceAll(_separators, '');

String? _countryOf(Channel channel) {
  if (channel.country case final country?) return country;
  for (final text in [channel.name, ...channel.categories]) {
    final code = _prefix.firstMatch(text)?.group(1)!.toLowerCase();
    if (code == 'gb') return 'uk';
    if (code != null && isCountry(code)) return code;
    if (countryCode(text) case final code?) return code;
  }
  return null;
}
