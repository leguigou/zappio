import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import '../models/programme.dart';
import 'guide_store.dart';
import 'labels.dart';
import 'playlist_repository.dart';
import 'variants.dart';

/// Le guide TV : ce qui passe maintenant et ensuite sur les chaînes françaises.
class Guide extends ChangeNotifier {
  Guide({
    required this.path,
    required this.preferences,
    http.Client? client,
    this.now = DateTime.now,
  }) : _client = client ?? http.Client();

  static const sourceName = 'XML TV Fr';
  static final source = Uri.parse('https://xmltvfr.fr/xmltv/xmltv_tnt.xml.gz');

  /// Le guide en ligne change une fois par jour et couvre plus d'une semaine.
  static const _maxAge = Duration(hours: 20);
  static const _retryDelay = Duration(minutes: 15);
  static const _updatedKey = 'guide.updated';

  /// Emplacement de la base de données.
  final String path;
  final SharedPreferences preferences;
  final DateTime Function() now;
  final http.Client _client;

  GuideStore? _store;
  Timer? _timer;
  Future<void>? _refreshing;
  DateTime? _lastAttempt;
  Map<String, Programme> _airing = const {};
  DateTime? _end;

  /// Identifiants du guide, dans l'ordre des numéros de chaîne.
  List<String> _ids = const [];
  Map<String, String> _idByName = const {};
  Map<String, String> _idByLowerId = const {};
  final _idByChannel = <String, String?>{};
  (List<Channel>, List<Channel>)? _covered;

  DateTime? get updatedAt {
    final value = preferences.getInt(_updatedKey);
    return value == null ? null : DateTime.fromMillisecondsSinceEpoch(value);
  }

  /// Ouvre le guide enregistré, puis le tient à jour.
  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
    _store ??= GuideStore(path);
    _readChannels();
    _tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    _store?.close();
    _store = null;
    super.dispose();
  }

  void _tick() {
    final store = _store;
    if (store == null) return;
    final time = now();
    _airing = store.airing(time);
    notifyListeners();
    bool older(DateTime? date, Duration age) =>
        date == null || time.difference(date).abs() > age;
    if ((_ids.isEmpty || older(updatedAt, _maxAge)) &&
        older(_lastAttempt, _retryDelay)) {
      // Sans réseau, on garde l'ancien guide et on réessaiera plus tard.
      refresh().ignore();
    }
  }

  /// Télécharge le guide. Lève une [PlaylistException] en cas d'échec.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    _lastAttempt = now();
    final int count;
    try {
      final response = await _client
          .get(source)
          .timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) {
        throw HttpException('code ${response.statusCode}');
      }
      count = await _import(path, response.bodyBytes);
    } catch (e) {
      debugPrint('Guide TV : $e');
      throw const PlaylistException(
        'Le guide TV n’a pas pu être mis à jour. Réessayez plus tard.',
      );
    }
    if (count == 0) {
      throw const PlaylistException('Le guide TV reçu est vide.');
    }
    await preferences.setInt(_updatedKey, now().millisecondsSinceEpoch);
    if (_store == null) return;
    _readChannels();
    _tick();
  }

  /// Hors du fil d'affichage, avec sa propre connexion à la base.
  static Future<int> _import(String path, List<int> bytes) => Isolate.run(() {
    final compressed = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
    final xmltv = utf8.decode(compressed ? gzip.decode(bytes) : bytes);
    final store = GuideStore(path);
    try {
      return store.replaceWith(xmltv);
    } finally {
      store.close();
    }
  });

  void _readChannels() {
    final channels = _store!.channels();
    _end = _store!.end();
    _ids = channels.keys.toList();
    _idByName = {
      for (final MapEntry(:key, :value) in channels.entries)
        _matchable(value): key,
    };
    _idByLowerId = {for (final id in _ids) id.toLowerCase(): id};
    _idByChannel.clear();
    _covered = null;
  }

  /// L'émission en cours sur [channel], si le guide la connaît.
  Programme? current(Channel channel) => _airing[_idOf(channel)];

  /// L'émission en cours puis les suivantes.
  ///
  /// Sans [limit], jusqu'à la fin du guide. [from] remplace l'heure actuelle.
  List<Programme> upcoming(Channel channel, {DateTime? from, int? limit}) {
    final id = _idOf(channel);
    return id == null
        ? const []
        : _store?.from(id, from ?? now(), limit: limit) ?? const [];
  }

  /// Fin de la dernière émission connue, ou `null` si le guide est vide.
  DateTime? get end => _end;

  /// Celles de [channels] que le guide connaît, dans son ordre.
  List<Channel> covered(List<Channel> channels) {
    if (_covered case (final known, final result)
        when identical(known, channels)) {
      return result;
    }
    final byId = <String, List<Channel>>{};
    for (final channel in channels) {
      final id = _idOf(channel);
      if (id != null) byId.putIfAbsent(id, () => []).add(channel);
    }
    final result = [for (final id in _ids) ...?byId[id]];
    _covered = (channels, result);
    return result;
  }

  String? _idOf(Channel channel) =>
      _idByChannel.putIfAbsent(channel.key, () => _match(channel));

  /// D'abord par le nom : les identifiants diffèrent souvent d'une source à
  /// l'autre, et « France 3 Lorraine » a celui de France 3 sans en avoir le
  /// programme.
  String? _match(Channel channel) {
    final country = channel.country;
    if (_ids.isEmpty || (country != null && country != 'fr')) return null;
    return _idByName[_matchable(channel.name)] ??
        // Un « @ » annonce une région ou une langue : le nom doit suffire.
        (channel.tvgId.contains('@')
            ? null
            : _idByLowerId[channel.tvgId.toLowerCase()]);
  }

  static final _countryPrefix = RegExp(r'^\s*(fr|france)\s*[:|]\s*');
  static final _bracketed = RegExp(r'\s*[(\[].*?[)\]]');
  static final _separators = RegExp(r'[^a-z0-9+]');

  /// « FR | TF1 Séries-Films HD » et « TF1 Series Films » se valent.
  static String _matchable(String name) =>
      normalize(splitQuality(name).name)
          .replaceFirst(_countryPrefix, '')
          .replaceAll(_bracketed, '')
          .replaceAll(_separators, '');
}

/// Donne accès au guide, et redessine quand l'émission en cours change.
class GuideScope extends InheritedNotifier<Guide> {
  const GuideScope({super.key, required Guide guide, required super.child})
    : super(notifier: guide);

  static Guide of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GuideScope>()!.notifier!;

  /// Comme [of], sans redessiner ensuite.
  static Guide read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<GuideScope>()!.notifier!;
}
