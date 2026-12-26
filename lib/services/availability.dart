import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/channel.dart';
import 'device.dart';

enum ChannelState { working, blocked, down }

/// Ce que l'on sait des chaînes : elles marchent, sont bloquées ou en panne.
///
/// Seules les chaînes affichées sont testées, en Wi-Fi, avec une ou deux
/// demandes de quelques Ko. Dans le doute, une chaîne n'est jamais déclarée
/// indisponible.
class Availability extends ChangeNotifier {
  Availability({
    required this.preferences,
    http.Client? client,
    this.device = readDevice,
    this.now = DateTime.now,
  }) : _client =
           client ?? IOClient(HttpClient()..connectionTimeout = _timeout) {
    _restore();
  }

  static const _stateKey = 'availability';
  static const _hideKey = 'availability.hide';
  static const _timeout = Duration(seconds: 8);
  static const _maxRunning = 4;
  static const _maxStored = 3000;
  static const _maxSources = 6;

  /// Une chaîne en panne peut revenir : on la reteste plus tôt.
  static const _workingAge = Duration(hours: 24);
  static const _unavailableAge = Duration(hours: 6);
  static const _undecidedAge = Duration(minutes: 10);

  final SharedPreferences preferences;
  final Future<DeviceState?> Function() device;
  final DateTime Function() now;
  final http.Client _client;

  final _known = <String, (ChannelState, DateTime)>{};
  final _undecided = <String, DateTime>{};
  final _queue = <String, Channel>{};
  int _running = 0;
  bool _pumping = false;
  bool _closed = false;

  /// Dernière réponse d'un serveur, quelle qu'elle soit : preuve que la
  /// connexion du téléphone fonctionne.
  DateTime? _lastAnswer;
  (bool, DateTime)? _wifi;

  /// `null` tant que la chaîne n'a pas été testée récemment.
  ChannelState? stateOf(Channel channel) {
    final known = _known[channel.key];
    if (known == null) return null;
    final (state, date) = known;
    final age = state == ChannelState.working ? _workingAge : _unavailableAge;
    return now().difference(date).abs() < age ? state : null;
  }

  bool isUnavailable(Channel channel) => switch (stateOf(channel)) {
    ChannelState.blocked || ChannelState.down => true,
    _ => false,
  };

  /// Masque les chaînes indisponibles dans les listes, sauf les favoris.
  bool get hideUnavailable => preferences.getBool(_hideKey) ?? false;

  Future<void> saveHideUnavailable(bool value) async {
    await preferences.setBool(_hideKey, value);
    if (!_closed) notifyListeners();
  }

  /// Celles de [channels] à montrer, selon [hideUnavailable].
  List<Channel> shown(List<Channel> channels) => hideUnavailable
      ? channels.where((c) => !isUnavailable(c)).toList()
      : channels;

  /// La chaîne est à l'écran : la teste si on ne sait rien d'elle.
  void want(Channel channel) {
    if (_closed || channel.isVideo || stateOf(channel) != null) return;
    final undecided = _undecided[channel.key];
    if (undecided != null &&
        now().difference(undecided).abs() < _undecidedAge) {
      return;
    }
    _queue[channel.key] = channel;
    unawaited(_pump());
  }

  /// La chaîne a quitté l'écran avant d'être testée.
  void unwant(Channel channel) => _queue.remove(channel.key);

  /// La lecture a démarré.
  void played(Channel channel) {
    _lastAnswer = now();
    _set(channel, ChannelState.working);
    _save();
  }

  /// La lecture a échoué. Le serveur peut répondre sans donner de vidéo : seul
  /// un téléphone sans connexion disculpe la chaîne.
  Future<void> failed(Channel channel) async {
    final state = await _probe(channel);
    if (_closed || !_online) return;
    _set(
      channel,
      state == ChannelState.blocked ? ChannelState.blocked : ChannelState.down,
    );
    _save();
  }

  @override
  void dispose() {
    _closed = true;
    _queue.clear();
    _client.close();
    super.dispose();
  }

  bool get _online {
    final last = _lastAnswer;
    return last != null &&
        now().difference(last).abs() < const Duration(minutes: 2);
  }

  Future<bool> _onWifi() async {
    if (_wifi case (final wifi, final date)
        when now().difference(date).abs() < const Duration(seconds: 30)) {
      return wifi;
    }
    final wifi = (await device())?.wifi ?? false;
    _wifi = (wifi, now());
    return wifi;
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_queue.isNotEmpty && _running < _maxRunning) {
        if (!await _onWifi()) return _queue.clear();
        if (_queue.isEmpty) return;
        final channel = _queue.remove(_queue.keys.first)!;
        _running++;
        unawaited(
          _check(channel).whenComplete(() {
            _running--;
            if (_queue.isNotEmpty) {
              unawaited(_pump());
            } else if (_running == 0) {
              _save();
            }
          }),
        );
      }
    } finally {
      _pumping = false;
    }
  }

  Future<void> _check(Channel channel) async {
    final state = await _probe(channel);
    if (_closed) return;
    if (state == null) {
      _undecided[channel.key] = now();
    } else {
      _set(channel, state);
    }
  }

  void _set(Channel channel, ChannelState state) {
    _undecided.remove(channel.key);
    final before = stateOf(channel);
    _known[channel.key] = (state, now());
    if (before != state) notifyListeners();
  }

  /// Une seule version qui répond suffit.
  Future<ChannelState?> _probe(Channel channel) async {
    final states = <ChannelState?>{};
    for (final source in channel.sources.take(_maxSources)) {
      final state = await _probeSource(source);
      if (state == ChannelState.working || _closed) return state;
      states.add(state);
    }
    if (states.contains(null) || channel.sources.length > _maxSources) {
      return null;
    }
    return states.contains(ChannelState.blocked)
        ? ChannelState.blocked
        : ChannelState.down;
  }

  Future<ChannelState?> _probeSource(StreamSource source) async {
    var url = source.url;
    if (!url.isScheme('http') && !url.isScheme('https')) return null;
    try {
      // La playlist, puis celle d'une qualité : la première répond parfois
      // encore quand la chaîne est arrêtée.
      for (var step = 0; step < 2; step++) {
        final request = http.Request('GET', url)
          ..headers['User-Agent'] =
              source.userAgent ?? 'VLC/3.0.21 LibVLC/3.0.21';
        if (source.referrer != null) {
          request.headers['Referer'] = source.referrer!;
        }
        final response = await _client.send(request).timeout(_timeout);
        _lastAnswer = now();
        final code = response.statusCode;
        if (code != 200 && code != 206) {
          response.stream.listen(null).cancel().ignore();
          return switch (code) {
            401 || 403 || 451 => ChannelState.blocked,
            404 || 410 || >= 500 => ChannelState.down,
            _ => null,
          };
        }
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(_timeout)) {
          bytes.addAll(chunk);
          // Vidéo directe, ou playlist : le début suffit.
          if (bytes.length >= 16 * 1024 || bytes.first == 0x47) break;
        }
        if (bytes.isEmpty) return ChannelState.down;
        final text = utf8.decode(bytes, allowMalformed: true).trimLeft();
        // Une page web : chaîne arrêtée, ou portail d'un Wi-Fi public.
        if (text.startsWith('<')) return null;
        if (!text.contains('#EXT-X-STREAM-INF')) return ChannelState.working;
        final next = const LineSplitter()
            .convert(text)
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty && !line.startsWith('#'))
            .firstOrNull;
        if (next == null) return null;
        final base = switch (response) {
          http.BaseResponseWithUrl(:final url) => url,
          _ => url,
        };
        url = base.resolve(next);
      }
      return ChannelState.working;
    } on TimeoutException {
      return _online ? ChannelState.down : null;
    } on HandshakeException {
      return null;
    } on SocketException {
      return _online ? ChannelState.down : null;
    } on http.ClientException {
      return _online ? ChannelState.down : null;
    } on Exception {
      return null;
    }
  }

  void _restore() {
    try {
      final stored = jsonDecode(preferences.getString(_stateKey) ?? '{}');
      for (final MapEntry(:key, :value) in (stored as Map).entries) {
        final [int state, int date] = value as List;
        _known[key as String] = (
          ChannelState.values[state],
          DateTime.fromMillisecondsSinceEpoch(date),
        );
      }
    } on Object catch (e) {
      // Ce ne sont que des résultats de tests : on repart de zéro.
      debugPrint('Disponibilité des chaînes : $e');
      _known.clear();
    }
  }

  void _save() {
    if (_closed) return;
    final recent =
        _known.entries
            .where((e) => now().difference(e.value.$2).abs() < _workingAge)
            .toList()
          ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    preferences
        .setString(
          _stateKey,
          jsonEncode({
            for (final MapEntry(:key, :value) in recent.take(_maxStored))
              key: [value.$1.index, value.$2.millisecondsSinceEpoch],
          }),
        )
        .ignore();
  }
}

/// Donne accès à l'état des chaînes, et redessine quand il change.
class AvailabilityScope extends InheritedNotifier<Availability> {
  const AvailabilityScope({
    super.key,
    required Availability availability,
    required super.child,
  }) : super(notifier: availability);

  static Availability of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<AvailabilityScope>()!
      .notifier!;
}
