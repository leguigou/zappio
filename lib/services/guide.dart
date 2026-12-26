import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import '../models/programme.dart';
import 'device.dart';
import 'guide_store.dart';
import 'search.dart';
import 'labels.dart';
import 'playlist_repository.dart';
import 'variants.dart';

/// Le guide TV : ce qui passe maintenant et ensuite sur les chaînes françaises.
class Guide extends ChangeNotifier {
  Guide({
    required this.path,
    required this.preferences,
    http.Client? client,
    this.device = readDevice,
    this.now = DateTime.now,
  }) : _client = client ?? http.Client();

  static const sourceName = 'XML TV Fr';

  /// Près de 400 chaînes, mais 12 Mo : en Wi-Fi seulement.
  static final fullSource = Uri.parse(
    'https://xmltvfr.fr/xmltv/xmltv_fr.xml.gz',
  );

  /// Les 30 chaînes de la TNT, 1 Mo.
  static final source = Uri.parse('https://xmltvfr.fr/xmltv/xmltv_tnt.xml.gz');

  /// Le guide en ligne change une fois par jour et couvre plusieurs jours.
  static const _maxAge = Duration(hours: 20);
  static const _retryDelay = Duration(minutes: 15);
  static const _updatedKey = 'guide.updated';
  static const _fullKey = 'guide.full';

  /// Après un échec, le guide complet laisse la place à celui de la TNT.
  static const _fullRetryDelay = Duration(hours: 6);

  /// Emplacement de la base de données.
  final String path;
  final SharedPreferences preferences;
  final Future<DeviceState?> Function() device;
  final DateTime Function() now;
  final http.Client _client;

  GuideStore? _store;
  Timer? _timer;
  Future<void>? _refreshing;
  DateTime? _lastAttempt;
  DateTime? _fullFailure;
  Map<String, Programme> _airing = const {};
  DateTime? _end;

  /// Les chaînes de l'utilisateur, seules gardées du guide complet.
  List<Channel> _channels = const [];
  late _Wanted _wanted = _Wanted.of(_channels);

  /// Chaînes du guide complet dont le programme n'a pas été gardé.
  Map<String, String> _skipped = const {};

  /// Une chaîne ajoutée depuis a son programme dans le guide complet.
  var _incomplete = false;

  /// Identifiants du guide, la TNT d'abord, dans l'ordre de ses numéros.
  List<String> _ids = const [];
  Map<String, String> _idByName = {};
  Map<String, String> _idByLowerId = const {};
  final _idByChannel = <String, String?>{};
  (List<Channel>, List<Channel>)? _covered;

  static const _maxFound = 40;

  DateTime? get updatedAt => _date(_updatedKey);

  /// Vrai si le guide va plus loin que la TNT.
  bool get isFull => _date(_fullKey) != null;

  DateTime? _date(String key) {
    final value = preferences.getInt(key);
    return value == null ? null : DateTime.fromMillisecondsSinceEpoch(value);
  }

  /// Indique les chaînes de l'utilisateur, dont il faut le programme.
  void follow(List<Channel> channels) {
    if (identical(channels, _channels)) return;
    _channels = channels;
    _wanted = _Wanted.of(channels);
    _checkComplete();
  }

  void _checkComplete() =>
      _incomplete = _skipped.entries.any((e) => _wanted.has(e.key, e.value));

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
    if ((_isOld || _isFullOld) && _isOlder(_lastAttempt, _retryDelay)) {
      // Sans réseau, on garde l'ancien guide et on réessaiera plus tard.
      _start(onlyIfOld: true).ignore();
    }
  }

  bool _isOlder(DateTime? date, Duration age) =>
      date == null || now().difference(date).abs() > age;

  bool get _isEmpty => _ids.isEmpty && _skipped.isEmpty;

  bool get _isOld => _isEmpty || _isOlder(updatedAt, _maxAge);

  bool get _isFullOld =>
      _isEmpty || _incomplete || _isOlder(_date(_fullKey), _maxAge);

  /// Télécharge le guide, complet en Wi-Fi et réduit à la TNT sinon. Lève une
  /// [PlaylistException] en cas d'échec.
  Future<void> refresh() => _start(onlyIfOld: false);

  Future<void> _start({required bool onlyIfOld}) =>
      _refreshing ??= _refresh(onlyIfOld: onlyIfOld)
          .whenComplete(() => _refreshing = null);

  Future<void> _refresh({required bool onlyIfOld}) async {
    _lastAttempt = now();
    final wifi = (await device())?.wifi ?? false;
    if (wifi &&
        (!onlyIfOld || _isFullOld) &&
        _isOlder(_fullFailure, _fullRetryDelay)) {
      try {
        await _download(full: true);
        return;
      } on PlaylistException {
        _fullFailure = now();
      }
    }
    if (!onlyIfOld || _isOld) await _download(full: false);
  }

  Future<void> _download({required bool full}) async {
    final int count;
    try {
      final response = await _client
          .get(full ? fullSource : source)
          .timeout(Duration(minutes: full ? 5 : 1));
      if (response.statusCode != 200) {
        throw HttpException('code ${response.statusCode}');
      }
      count = await _import(
        path,
        response.bodyBytes,
        full ? _wanted : null,
        now().subtract(const Duration(days: 1)),
      );
    } catch (e) {
      debugPrint('Guide TV : $e');
      throw const PlaylistException(
        'Le guide TV n’a pas pu être mis à jour. Réessayez plus tard.',
      );
    }
    if (count == 0) {
      throw const PlaylistException('Le guide TV reçu est vide.');
    }
    final date = now().millisecondsSinceEpoch;
    await preferences.setInt(_updatedKey, date);
    if (full) await preferences.setInt(_fullKey, date);
    if (_store == null) return;
    _readChannels();
    _tick();
  }

  /// Hors du fil d'affichage, avec sa propre connexion à la base.
  ///
  /// Sans [wanted], c'est le guide de la TNT : il s'ajoute à l'ancien.
  static Future<int> _import(
    String path,
    List<int> bytes,
    _Wanted? wanted,
    DateTime since,
  ) => Isolate.run(() {
    final store = GuideStore(path);
    try {
      return wanted == null
          ? store.mergeWith(bytes, since: since)
          : store.replaceWith(bytes, keep: wanted.has);
    } finally {
      store.close();
    }
  });

  void _readChannels() {
    final channels = _store!.channels();
    _end = _store!.end();
    _ids = {..._tnt.where(channels.containsKey), ...channels.keys}.toList();
    // Le guide a aussi « Arte » en Belgique et « M6 4K » : la TNT d'abord,
    // puis les autres chaînes françaises.
    _idByName = {};
    for (final id in [
      ..._ids.where((id) => id.endsWith('.fr')),
      ..._ids.where((id) => !id.endsWith('.fr')),
    ]) {
      _idByName.putIfAbsent(_matchable(channels[id]!), () => id);
    }
    _skipped = _store!.skipped();
    _checkComplete();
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

  /// Émissions en cours ou à venir sur [channels] qui correspondent à [query].
  /// Chacune n'apparaît qu'une fois, à sa prochaine diffusion.
  List<Broadcast> search(String query, List<Channel> channels) {
    final byId = <String, Channel>{};
    for (final channel in channels) {
      if (_idOf(channel) case final id?) byId.putIfAbsent(id, () => channel);
    }
    final found = <(String, String?), Broadcast>{};
    for (final (id, programme)
        in _store?.search(query, now()) ?? const <(String, Programme)>[]) {
      final channel = byId[id];
      if (channel == null) continue;
      found.putIfAbsent((
        programme.title,
        programme.subtitle,
      ), () => (channel: channel, programme: programme));
      if (found.length == _maxFound) break;
    }
    return found.values.toList();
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
    if (_ids.isEmpty || !_isFrench(channel)) return null;
    return _idByName[_matchable(channel.name)] ??
        _idByLowerId[_plainId(channel)];
  }

  static bool _isFrench(Channel channel) =>
      channel.country == null || channel.country == 'fr';

  /// Un « @ » annonce une région ou une langue : le nom doit alors suffire.
  static String? _plainId(Channel channel) =>
      channel.tvgId.isEmpty || channel.tvgId.contains('@')
      ? null
      : channel.tvgId.toLowerCase();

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

/// Ce qui permet de reconnaître les chaînes de l'utilisateur dans un guide.
class _Wanted {
  _Wanted.of(List<Channel> channels) {
    for (final channel in channels.where(Guide._isFrench)) {
      _names.add(Guide._matchable(channel.name));
      if (Guide._plainId(channel) case final id?) _ids.add(id);
    }
  }

  final _names = <String>{};
  final _ids = <String>{};

  bool has(String id, String name) =>
      _ids.contains(id.toLowerCase()) ||
      _names.contains(Guide._matchable(name));
}

/// Les chaînes de la TNT dans l'ordre : le guide complet est alphabétique.
const _tnt = [
  'TF1.fr',
  'France2.fr',
  'France3.fr',
  'CanalPlus.fr',
  'France5.fr',
  'M6.fr',
  'Arte.fr',
  'W9.fr',
  'TMC.fr',
  'NT1.fr',
  'LaChaineParlementaire.fr',
  'France4.fr',
  'BFMTV.fr',
  'CNews.fr',
  'CStar.fr',
  'Gulli.fr',
  'T18.fr',
  'NOVO19.fr',
  'TF1SeriesFilms.fr',
  'LEquipe21.fr',
  '6ter.fr',
  'Numero23.fr',
  'RMCDecouverte.fr',
  'Cherie25.fr',
  'LCI.fr',
  'FranceInfo.fr',
  'ParisPremiere.fr',
  'CanalPlusSport.fr',
  'CanalPlusCinema.fr',
  'PlanetePlus.fr',
];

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
