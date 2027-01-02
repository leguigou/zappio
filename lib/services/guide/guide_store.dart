import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../models/programme.dart';
import 'xmltv_parser.dart';

/// Le guide TV dans une base SQLite. Ce n'est qu'une copie du guide en ligne :
/// en cas de base illisible ou ancienne, on la refait.
class GuideStore {
  GuideStore(this.path) : _db = _open(path);

  static const _version = 4;

  final String path;
  final Database _db;

  late final _airing = _db.prepare(
    'SELECT * FROM programme WHERE start <= ?1 AND stop > ?1 ORDER BY start',
  );
  late final _following = _db.prepare(
    'SELECT * FROM programme WHERE channel = ? AND stop > ? '
    'ORDER BY start LIMIT ?',
  );

  late final _search = _db.prepare(
    'SELECT p.* FROM programme_text t '
    'JOIN programme p ON p.channel = t.channel AND p.start = t.start '
    'WHERE programme_text MATCH ? AND p.stop > ? ORDER BY p.start LIMIT 500',
  );

  static Database _open(String path) {
    try {
      return _connect(path);
    } on SqliteException {
      for (final suffix in const ['', '-wal', '-shm']) {
        final file = File('$path$suffix');
        if (file.existsSync()) file.deleteSync();
      }
      return _connect(path);
    }
  }

  static Database _connect(String path) {
    final db = sqlite3.open(path);
    try {
      // WAL : on peut lire l'ancien guide pendant l'écriture du nouveau.
      db.execute('PRAGMA journal_mode = WAL; PRAGMA busy_timeout = 5000;');
      if (db.userVersion != _version) {
        db.execute('''
          DROP TABLE IF EXISTS channel;
          DROP TABLE IF EXISTS programme;
          DROP TABLE IF EXISTS programme_text;
          CREATE TABLE channel (
            position INTEGER PRIMARY KEY,
            id TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            kept INTEGER NOT NULL
          );
          CREATE TABLE programme (
            channel TEXT NOT NULL,
            start INTEGER NOT NULL,
            stop INTEGER NOT NULL,
            title TEXT NOT NULL,
            subtitle TEXT,
            description TEXT,
            category TEXT,
            image TEXT,
            minimum_age INTEGER,
            season INTEGER,
            episode INTEGER,
            PRIMARY KEY (channel, start)
          ) WITHOUT ROWID;
          CREATE INDEX programme_time ON programme (stop, start);
          CREATE VIRTUAL TABLE programme_text USING fts5(
            title, subtitle, channel UNINDEXED, start UNINDEXED,
            tokenize = 'unicode61 remove_diacritics 2'
          );
        ''');
        db.userVersion = _version;
      }
      return db;
    } on SqliteException {
      db.close();
      rethrow;
    }
  }

  /// Remplace tout le guide, et renvoie le nombre d'émissions lues. En cas
  /// d'erreur, ou si [xmltv] n'en contient aucune, l'ancien guide est gardé.
  ///
  /// Seules les émissions des chaînes acceptées par [keep] sont enregistrées.
  int replaceWith(
    List<int> xmltv, {
    bool Function(String id, String name)? keep,
  }) => _write(
    xmltv,
    before: 'DELETE FROM channel; DELETE FROM programme;',
    keep: keep,
  );

  /// Comme [replaceWith], sans toucher aux chaînes absentes de [xmltv], sauf
  /// à leurs émissions finies avant [since].
  int mergeWith(List<int> xmltv, {required DateTime since}) => _write(
    xmltv,
    before: 'DELETE FROM programme WHERE stop < ${_seconds(since)};',
  );

  int _write(
    List<int> xmltv, {
    required String before,
    bool Function(String id, String name)? keep,
  }) {
    var count = 0;
    final kept = <String>{};
    _db.execute('BEGIN IMMEDIATE; $before');
    try {
      final channel = _db.prepare(
        'INSERT INTO channel (id, name, kept) VALUES (?1, ?2, ?3) '
        'ON CONFLICT (id) DO UPDATE SET name = ?2, kept = ?3',
      );
      final outdated = _db.prepare('DELETE FROM programme WHERE channel = ?');
      final programme = _db.prepare(
        'INSERT OR REPLACE INTO programme '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      );
      parseXmltv(
        xmltv,
        onChannel: (id, name) {
          final wanted = keep?.call(id, name) ?? true;
          channel.execute([id, name, wanted ? 1 : 0]);
          if (!wanted) return;
          kept.add(id);
          outdated.execute([id]);
        },
        onProgramme: (id, p) {
          count++;
          if (!kept.contains(id)) return;
          programme.execute([
            id,
            _seconds(p.start),
            _seconds(p.stop),
            p.title,
            p.subtitle,
            p.description,
            p.category,
            p.image,
            p.minimumAge,
            p.season,
            p.episode,
          ]);
        },
      );
      channel.close();
      outdated.close();
      programme.close();
      if (count > 0) {
        _db.execute(
          'DELETE FROM programme_text; '
          'INSERT INTO programme_text '
          'SELECT title, subtitle, channel, start FROM programme;',
        );
      }
      _db.execute(count == 0 ? 'ROLLBACK' : 'COMMIT');
      return count;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Nom de chaque chaîne qui a un programme, dans l'ordre du guide.
  Map<String, String> channels() => _names(
    'WHERE EXISTS (SELECT 1 FROM programme WHERE programme.channel = channel.id)',
  );

  /// Nom des chaînes dont le programme n'a pas été enregistré.
  Map<String, String> skipped() => _names('WHERE kept = 0');

  Map<String, String> _names(String where) => {
    for (final row in _db.select(
      'SELECT id, name FROM channel $where ORDER BY position',
    ))
      row['id'] as String: row['name'] as String,
  };

  /// L'émission en cours sur chaque chaîne.
  Map<String, Programme> airing(DateTime now) => {
    for (final row in _airing.select([_seconds(now)]))
      row['channel'] as String: _programme(row),
  };

  /// L'émission en cours puis les suivantes, toutes si [limit] est absent.
  List<Programme> from(String channelId, DateTime now, {int? limit}) => [
    for (final row in _following.select([
      channelId,
      _seconds(now),
      limit ?? -1,
    ]))
      _programme(row),
  ];

  /// Les émissions en cours ou à venir dont le titre ou le sous-titre contient
  /// tous ces mots, ou leur début, avec leur chaîne.
  List<(String, Programme)> search(String query, DateTime now) {
    final words = _words.allMatches(query).map((m) => '"${m[0]}"*').join(' ');
    if (words.isEmpty) return const [];
    return [
      for (final row in _search.select([words, _seconds(now)]))
        (row['channel'] as String, _programme(row)),
    ];
  }

  /// Sans ponctuation : elle a un sens pour SQLite.
  static final _words = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  /// Fin de la dernière émission.
  DateTime? end() {
    final seconds = _db
        .select('SELECT MAX(stop) AS stop FROM programme')
        .single['stop'];
    return seconds == null ? null : _time(seconds);
  }

  void close() => _db.close();

  static int _seconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

  static DateTime _time(Object? seconds) =>
      DateTime.fromMillisecondsSinceEpoch((seconds! as int) * 1000);

  static Programme _programme(Row row) => Programme(
    title: row['title'] as String,
    start: _time(row['start']),
    stop: _time(row['stop']),
    subtitle: row['subtitle'] as String?,
    description: row['description'] as String?,
    category: row['category'] as String?,
    image: row['image'] as String?,
    minimumAge: row['minimum_age'] as int?,
    season: row['season'] as int?,
    episode: row['episode'] as int?,
  );
}
