import 'dart:math';

import '../../models/channel.dart';

/// Choisit la version d'une chaîne à lire.
///
/// En qualité automatique, on part de la meilleure. Si l'image se fige trop
/// souvent, on descend d'un cran ; après une période stable, on propose de
/// remonter, sans l'imposer puisque changer de version coupe l'image.
class VersionChoice {
  VersionChoice(this._quality);

  /// Coupures qui font baisser la qualité : une longue, ou plusieurs
  /// rapprochées.
  static const longStallSeconds = 8;
  static const _maxStalls = 3;
  static const _stallWindowSeconds = 60;

  /// Lecture stable avant de proposer mieux. Double à chaque essai, pour ne
  /// pas insister sur une connexion trop faible.
  static const _firstUpgradeSeconds = 60;
  static const _maxUpgradeSeconds = 600;

  StreamQuality _quality;

  /// Limite que l'automatisme s'impose. Conservée d'une chaîne à l'autre :
  /// c'est la connexion qui est en cause, pas la chaîne.
  StreamQuality _ceiling = StreamQuality.auto;

  List<StreamSource> _sources = const [];

  /// Version choisie à la main, pour cette chaîne seulement.
  StreamSource? _pinned;

  /// Versions qui n'ont pas fonctionné depuis l'ouverture de la chaîne.
  final _broken = <StreamSource>{};

  int _stable = 0;
  final _stalls = <int>[];
  int _upgradeAfter = _firstUpgradeSeconds;

  /// La connexion est redevenue stable : on peut proposer mieux.
  bool canUpgrade = false;

  /// Qualité demandée par l'utilisateur.
  StreamQuality get quality => _quality;
  set quality(StreamQuality value) {
    _quality = value;
    _ceiling = StreamQuality.auto;
    _upgradeAfter = _firstUpgradeSeconds;
    _pinned = null;
    _broken.clear();
  }

  bool get isPinned => _pinned != null;
  bool get _isAutomatic => _quality == StreamQuality.auto && !isPinned;

  /// Qualité appliquée : la demande, ou la limite de l'automatisme.
  StreamQuality get effective =>
      _quality == StreamQuality.auto ? _ceiling : _quality;

  void openChannel(Channel channel) {
    _sources = channel.sources;
    _pinned = null;
    _broken.clear();
  }

  void pin(StreamSource source) => _pinned = source;
  void reject(StreamSource source) => _broken.add(source);
  void forgive() => _broken.clear();

  StreamSource choose() => _pinned ?? effective.pick(_working);

  List<StreamSource> get _working {
    final working = _sources.where((s) => !_broken.contains(s)).toList();
    return working.isEmpty ? _sources : working;
  }

  /// Une autre version que [current] peut prendre le relais.
  bool hasSpare(StreamSource? current) =>
      !isPinned && _sources.any((s) => s != current && !_broken.contains(s));

  /// Un nouveau flux démarre.
  void startWatching() {
    canUpgrade = false;
    _stable = 0;
    _stalls.clear();
  }

  /// Une seconde de lecture sans accroc. Renvoie `true` si c'est le moment de
  /// proposer mieux, ce que [offer] permet.
  bool onSmooth(StreamSource current, {required bool offer}) {
    _stable++;
    if (canUpgrade ||
        !offer ||
        !_isAutomatic ||
        _stable < _upgradeAfter ||
        _nextCeiling(current, up: true) == null) {
      return false;
    }
    return canUpgrade = true;
  }

  /// L'image s'est figée à la seconde [second]. Renvoie `true` si c'est arrivé
  /// trop souvent.
  bool onStall(int second) {
    _stable = 0;
    canUpgrade = false;
    _stalls
      ..removeWhere((former) => second - former > _stallWindowSeconds)
      ..add(second);
    return _stalls.length >= _maxStalls;
  }

  void upgrade(StreamSource current) {
    _ceiling = _nextCeiling(current, up: true) ?? _ceiling;
    _upgradeAfter = min(_upgradeAfter * 2, _maxUpgradeSeconds);
  }

  void dismissUpgrade() {
    canUpgrade = false;
    _stable = 0;
    _upgradeAfter = _maxUpgradeSeconds;
  }

  /// Descend d'un cran, et le renvoie, ou `null` si c'est impossible.
  StreamQuality? downgrade(StreamSource current) {
    final next = _isAutomatic ? _nextCeiling(current, up: false) : null;
    if (next != null) _ceiling = next;
    return next;
  }

  /// Le cran suivant qui change vraiment quelque chose pour cette chaîne, ou
  /// `null` : inutile de couper l'image pour relancer le même flux.
  StreamQuality? _nextCeiling(StreamSource current, {required bool up}) {
    const ladder = [
      StreamQuality.auto,
      StreamQuality.medium,
      StreamQuality.low,
    ];
    final index = ladder.indexOf(_ceiling);
    final steps = up
        ? ladder.take(index).toList().reversed
        : ladder.skip(index + 1);
    // Un flux HLS peut contenir plusieurs qualités : chaque cran compte.
    if (current.url.path.endsWith('.m3u8')) return steps.firstOrNull;
    return steps.where((q) => q.pick(_working) != current).firstOrNull;
  }
}
