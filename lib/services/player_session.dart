import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/channel.dart';
import 'diagnostics.dart';
import 'labels.dart';
import 'picture_check.dart';
import 'time_shift.dart';
import 'tracks.dart';

enum PlayerMode { mini, expanded, fullscreen }

/// Options libVLC propres à un flux. Le préfixe `:` les applique au média,
/// comme VLC le fait lui-même pour les lignes `#EXTVLCOPT`.
List<String> vlcOptionsFor(
  StreamSource source,
  StreamQuality quality, {
  bool debug = false,
}) => [
  '--network-caching=2000',
  if (debug) '--verbose=2',
  if (source.userAgent != null) ':http-user-agent=${source.userAgent}',
  if (source.referrer != null) ':http-referrer=${source.referrer}',
  ...quality.vlcOptions,
];

/// La lecture en cours, partagée entre la page de lecture et le mini-lecteur.
///
/// En qualité automatique, on part de la meilleure version. Si l'image se fige
/// trop souvent, on descend d'un cran ; après une période stable, on propose
/// de remonter, sans l'imposer puisque changer de version coupe l'image.
class PlayerSession extends ChangeNotifier {
  PlayerSession({
    required this.onOpened,
    this._quality = StreamQuality.auto,
    this.onQualityChanged,
    this.debug = false,
    this.newTimeShift,
    this.findPicture,
    this.onStarted,
    this.onFailed,
    this.isRecorded,
    this.savedPosition,
    this.onPosition,
    this.onVideo,
    this.onWatched,
    this.nextOf,
    this._savedAudio,
    this._savedSubtitles,
    this.onTracksChosen,
  }) : _audioChoice = _savedAudio,
       _subtitlesChoice = _savedSubtitles;

  /// Appelé à chaque nouvelle chaîne lancée.
  final void Function(Channel channel) onOpened;
  final void Function(StreamQuality quality)? onQualityChanged;

  /// La chaîne se lit, ou aucune de ses versions n'a fonctionné.
  final void Function(Channel channel)? onStarted;
  final void Function(Channel channel)? onFailed;

  /// Reconnaît une vidéo enregistrée. Voir `video_check.dart`.
  final Future<bool> Function(StreamSource source)? isRecorded;

  /// Où une vidéo avait été arrêtée, et où elle en est. `null` : au début.
  final Duration? Function(Channel channel)? savedPosition;
  final void Function(Channel channel, Duration? position)? onPosition;

  /// [channel] est une vidéo de cette durée.
  final void Function(Channel channel, Duration duration)? onVideo;

  /// La vidéo a été vue jusqu'au bout, ou presque.
  final void Function(Channel channel)? onWatched;

  /// L'épisode à enchaîner.
  final Channel? Function(Channel channel)? nextOf;

  /// Langue et sous-titres choisis, à retrouver aux prochains lancements.
  final void Function(String? audio, String? subtitles)? onTracksChosen;

  /// Prépare la copie d'un direct pendant une pause. Sans elle, la lecture
  /// reprend au direct.
  final TimeShift Function(StreamSource source, int? height)? newTimeShift;

  /// Cherche une qualité dont l'image est lisible, quand celle de VLC ne l'est
  /// pas. Voir `picture_check.dart`.
  final Future<Uri?> Function(StreamSource source, StreamQuality quality)?
  findPicture;

  /// Mode diagnostic : VLC détaille ce qu'il fait dans le journal d'Android.
  bool debug;

  /// Au-delà, on considère que la chaîne ne démarrera pas : beaucoup de
  /// flux morts ne renvoient aucune erreur.
  static const startTimeout = Duration(seconds: 25);

  /// Délai plus court quand une autre version peut prendre le relais.
  static const switchTimeout = Duration(seconds: 12);

  static const _slowSeconds = 6;

  /// Une image immobile aussi longtemps est une coupure.
  static const _stallSeconds = 2;

  /// Coupures qui font baisser la qualité : une longue, ou plusieurs
  /// rapprochées.
  static const _longStallSeconds = 8;
  static const _maxStalls = 3;
  static const _stallWindowSeconds = 60;

  /// Sans image depuis ce délai, la version est abandonnée.
  static const _deadSeconds = 25;

  /// Lecture stable avant de proposer mieux. Double à chaque essai, pour ne
  /// pas insister sur une connexion trop faible.
  static const _firstUpgradeSeconds = 60;
  static const _maxUpgradeSeconds = 600;

  /// Une pause aussi courte tient dans l'avance de VLC.
  static const _shortPauseSeconds = 5;

  /// Au-delà, sans copie, VLC n'a plus rien d'utile en réserve.
  static const _staleSeconds = 30;

  /// Trop peu vu, ou presque fini : rien à reprendre.
  static const _edge = Duration(seconds: 30);

  /// Part de la fin, souvent un générique, que l'on peut quitter en ayant vu
  /// la vidéo.
  static const _creditsShare = 0.03;

  /// L'épisode suivant est annoncé juste avant la fin.
  static const _nextNotice = Duration(seconds: 10);

  /// VLC s'arrête parfois un peu avant la durée annoncée.
  static const _endMargin = Duration(seconds: 15);

  /// Choix qui vaut pour toutes les vidéos : le nom d'une piste dont la langue
  /// est connue, ou [noSubtitles].
  String? _savedAudio;
  String? _savedSubtitles;

  /// Choix pour la vidéo en cours.
  String? _audioChoice;
  String? _subtitlesChoice;

  static const noSubtitles = '-';

  List<Track> _audioTracks = const [];
  List<Track> _subtitleTracks = const [];
  int _audioTrack = -1;
  int _subtitleTrack = -1;

  /// Le choix a été transmis à VLC : ne plus y revenir.
  bool _audioApplied = false;
  bool _subtitlesApplied = false;

  Channel? _channel;
  StreamSource? _source;
  VlcPlayerController? _controller;
  PlayerMode _mode = PlayerMode.mini;
  bool _inPictureInPicture = false;
  bool _started = false;
  bool _muted = false;
  String? _failure;
  String? _notice;
  Object? _lastShown;
  String? _lastState;
  Timer? _startTimer;
  Timer? _noticeTimer;
  Timer? _ticker;

  StreamQuality _quality;

  /// Limite que l'automatisme s'impose. Conservée d'une chaîne à l'autre :
  /// c'est la connexion qui est en cause, pas la chaîne.
  StreamQuality _ceiling = StreamQuality.auto;

  /// Version choisie à la main, pour cette chaîne seulement.
  StreamSource? _pinned;

  /// Versions qui n'ont pas fonctionné depuis l'ouverture de la chaîne.
  final _broken = <StreamSource>{};

  Duration _lastPosition = Duration.zero;
  bool _progressed = false;
  int _seconds = 0;
  int _waited = 0;
  int _still = 0;
  int _stable = 0;
  final _stalls = <int>[];
  int _upgradeAfter = _firstUpgradeSeconds;
  bool _canUpgrade = false;

  /// Une vidéo avec un début et une fin, pas un direct.
  bool _recorded = false;
  bool _canSeek = false;
  bool _finished = false;

  /// L’enchaînement a été refusé pour cette vidéo.
  bool _nextRefused = false;
  bool _reported = false;
  Duration _duration = Duration.zero;

  /// Où la vidéo avait été arrêtée la dernière fois.
  Duration _resumeAt = Duration.zero;

  TimeShift? _shift;

  /// VLC lit la copie gardée sur le téléphone.
  bool _delayed = false;

  /// VLC a perdu le direct pendant la pause.
  bool _liveLost = false;

  /// Secondes de retard sur le direct.
  int _behind = 0;

  Channel? get channel => _channel;

  /// Version en cours de lecture.
  StreamSource? get source => _source;
  VlcPlayerController? get controller => _controller;
  PlayerMode get mode => _mode;

  /// La vidéo est seule, dans une petite fenêtre par-dessus les autres
  /// applications.
  bool get inPictureInPicture => _inPictureInPicture;
  set inPictureInPicture(bool value) {
    if (value == _inPictureInPicture) return;
    _inPictureInPicture = value;
    notifyListeners();
  }

  bool get muted => _muted;
  bool get started => _started;

  /// Qualité demandée par l'utilisateur.
  StreamQuality get quality => _quality;

  /// Une version a été choisie à la main dans la liste.
  bool get isPinned => _pinned != null;

  /// La connexion est redevenue stable : on peut proposer mieux.
  bool get canUpgrade => _canUpgrade;

  /// En pause, avec la suite gardée sur le téléphone quand c'est possible.
  bool get isPaused => _shift != null && _started && !isPlaying;

  /// Ce que devient le direct pendant la pause.
  String get pauseStatus =>
      _shift?.stopped ??
      (_shift?.ready ?? false
          ? 'La suite est gardée en attendant'
          : 'Préparation de la pause…');

  /// Retard sur le direct, ou `null` quand on y est.
  Duration? get behind => _shift == null || _behind < _shortPauseSeconds
      ? null
      : Duration(seconds: _behind);

  /// Une vidéo enregistrée est en cours, et sa durée est connue.
  bool get isVideo => _recorded && _started && _duration > Duration.zero;

  /// Le serveur permet de se déplacer dans la vidéo.
  bool get canSeek => isVideo && _canSeek && _controller != null;

  /// Épisode sur le point de s'enchaîner, ou `null`.
  Channel? get next =>
      _nextRefused || !isVideo || _duration < _nextNotice * 3 || !_nearEnd
      ? null
      : nextOf?.call(_channel!);
  bool get _nearEnd => _duration - _lastPosition <= _nextNotice;

  /// Secondes avant cet enchaînement.
  int get nextIn => max(1, (_duration - _lastPosition).inSeconds);

  /// Lance tout de suite l'épisode annoncé.
  void playNext() {
    if (next case final next?) open(next, keepSize: true);
  }

  void refuseNext() {
    _nextRefused = true;
    notifyListeners();
  }

  /// La vidéo a été lue jusqu'au bout.
  bool get isFinished => _finished;

  /// Message bref à afficher sur la vidéo.
  String? get notice => _notice;

  /// Message à afficher quand la lecture a échoué.
  String? get failure => _failure;
  bool get isPlaying => _controller?.value.isPlaying ?? false;
  bool get isWaiting => _failure == null && (!_started || _isStalled);

  /// Le démarrage traîne : mieux vaut le dire.
  bool get isSlow => _failure == null && !_started && _waited >= _slowSeconds;
  bool get _isStalled => _still >= _stallSeconds;

  /// Langues proposées, et numéro de celle que l'on entend.
  List<Track> get audioTracks => _audioTracks;
  int get audioTrack => _audioTrack;

  /// Sous-titres proposés, et numéro de ceux affichés, ou -1.
  List<Track> get subtitleTracks => _subtitleTracks;
  int get subtitleTrack => _subtitleTrack;

  /// Il y a une langue ou des sous-titres à choisir.
  bool get hasTracks => _audioTracks.length > 1 || _subtitleTracks.isNotEmpty;

  /// Relit les langues et les sous-titres, qui peuvent arriver en cours de route.
  Future<void> refreshTracks() => _readTracks();

  /// Hauteur d'image réelle, ou annoncée tant qu'elle n'est pas connue.
  int? get height {
    final actual = _controller?.value.size.height.round() ?? 0;
    return actual > 0 ? actual : _source?.height;
  }

  double get aspectRatio {
    final size = _controller?.value.size ?? Size.zero;
    return size.width > 0 && size.height > 0
        ? size.width / size.height
        : 16 / 9;
  }

  void open(Channel channel, {bool fromStart = false, bool keepSize = false}) {
    if (channel.key != _channel?.key ||
        _failure != null ||
        _finished ||
        fromStart) {
      _savePosition();
      _forgetVideo();
      _recorded = channel.isVideo;
      _resumeAt = fromStart
          ? Duration.zero
          : savedPosition?.call(channel) ?? Duration.zero;
      _lastPosition = _resumeAt;
      _channel = channel;
      _pinned = null;
      _broken.clear();
      _audioChoice = _savedAudio;
      _subtitlesChoice = _savedSubtitles;
      _restart();
      if (_resumeAt > Duration.zero) {
        _setNotice('Reprise à ${playTime(_resumeAt)}');
      }
      onOpened(channel);
    }
    if (_mode == PlayerMode.mini && !keepSize) _mode = PlayerMode.expanded;
    notifyListeners();
  }

  void retry() {
    if (_channel == null) return;
    _broken.clear();
    _restart();
    notifyListeners();
  }

  /// Change la qualité pour cette chaîne et toutes les suivantes.
  void setQuality(StreamQuality quality) {
    _quality = quality;
    _ceiling = StreamQuality.auto;
    _upgradeAfter = _firstUpgradeSeconds;
    _pinned = null;
    _broken.clear();
    onQualityChanged?.call(quality);
    if (_channel != null) _restart();
    notifyListeners();
  }

  /// Lit une version précise de la chaîne en cours.
  void playSource(StreamSource source) {
    _pinned = source;
    _broken.clear();
    _restart();
    notifyListeners();
  }

  void selectAudio(Track track) {
    _audioChoice = track.label;
    // « Piste 2 » ne voudrait rien dire pour une autre vidéo.
    if (track.language != null) {
      _savedAudio = track.label;
      onTracksChosen?.call(_savedAudio, _savedSubtitles);
    }
    _applyAudio(track);
    notifyListeners();
  }

  /// `null` : aucun sous-titre.
  void selectSubtitles(Track? track) {
    _subtitlesChoice = track?.label ?? noSubtitles;
    if (track == null || track.language != null) {
      _savedSubtitles = _subtitlesChoice;
      onTracksChosen?.call(_savedAudio, _savedSubtitles);
    }
    _applySubtitles(track);
    notifyListeners();
  }

  void _applyAudio(Track track) {
    _audioApplied = true;
    if (_controller == null || track.id == _audioTrack) return;
    _audioTrack = track.id;
    journal.add('Langue : ${track.label}');
    unawaited(_controller!.setAudioTrack(track.id));
  }

  void _applySubtitles(Track? track) {
    _subtitlesApplied = true;
    final id = track?.id ?? -1;
    if (_controller == null || id == _subtitleTrack) return;
    _subtitleTrack = id;
    journal.add('Sous-titres : ${track?.label ?? 'aucun'}');
    unawaited(_controller!.setSpuTrack(id));
  }

  /// Demande à VLC ce que la vidéo propose, et y retrouve les choix faits.
  Future<void> _readTracks() async {
    final opened = _controller;
    final List<Track> audio, subtitles;
    final int audioTrack, subtitleTrack;
    try {
      audio = readTracks(await opened!.getAudioTracks());
      subtitles = readTracks(await opened.getSpuTracks());
      audioTrack = await opened.getAudioTrack() ?? -1;
      subtitleTrack = await opened.getSpuTrack() ?? -1;
    } on Object catch (e) {
      return journal.add('Pistes illisibles : $e');
    }
    if (_controller != opened) return;
    _audioTracks = audio;
    _subtitleTracks = subtitles;
    _audioTrack = audioTrack;
    _subtitleTrack = subtitleTrack;
    if (_audioChoice case final choice? when !_audioApplied) {
      final track = matchTrack(audio, choice);
      if (track != null) _applyAudio(track);
    }
    if (_subtitlesChoice case final choice?
        when !_subtitlesApplied && subtitles.isNotEmpty) {
      final track = matchTrack(subtitles, choice);
      if (track != null || choice == noSubtitles) _applySubtitles(track);
    }
    notifyListeners();
  }

  /// Accepte la qualité supérieure proposée.
  void upgrade() {
    if (!_canUpgrade) return;
    _ceiling = _nextCeiling(up: true) ?? _ceiling;
    _upgradeAfter = min(_upgradeAfter * 2, _maxUpgradeSeconds);
    _broken.clear();
    _restart();
    notifyListeners();
  }

  void dismissUpgrade() {
    _canUpgrade = false;
    _stable = 0;
    _upgradeAfter = _maxUpgradeSeconds;
    notifyListeners();
  }

  /// Arrête la lecture et ferme le lecteur.
  void close() {
    _savePosition();
    _forgetVideo();
    setMode(PlayerMode.mini);
    _release();
    _dropShift();
    _channel = null;
    _source = null;
    _failure = null;
    _setNotice(null);
    unawaited(WakelockPlus.disable());
    notifyListeners();
  }

  void setMode(PlayerMode mode) {
    if (mode == _mode) return;
    final wasFullscreen = _mode == PlayerMode.fullscreen;
    _mode = mode;
    if (mode == PlayerMode.fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else if (wasFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(const []);
    }
    notifyListeners();
  }

  /// Se déplace dans une vidéo enregistrée.
  void seek(Duration position) {
    if (!canSeek) return;
    final target = position < Duration.zero
        ? Duration.zero
        : position > _duration
        ? _duration
        : position;
    _lastPosition = target;
    // L'attente qui suit n'est pas une coupure.
    _progressed = false;
    _still = 0;
    _nextRefused = false;
    unawaited(_controller!.seekTo(target));
    _savePosition();
    notifyListeners();
  }

  void seekBy(Duration offset) => seek(_lastPosition + offset);

  void _replay() {
    _lastPosition = Duration.zero;
    _broken.clear();
    _restart();
    notifyListeners();
  }

  void _savePosition() {
    if (!isVideo || _finished) return;
    final left = _duration - _lastPosition;
    final nearEnd = left < _edge || left < _duration * _creditsShare;
    // Une vidéo très courte est « presque finie » dès le début.
    if (nearEnd && _duration >= _edge * 2) onWatched?.call(_channel!);
    onPosition?.call(
      _channel!,
      _lastPosition < _edge || nearEnd ? null : _lastPosition,
    );
  }

  void _forgetVideo() {
    _recorded = _canSeek = _finished = _nextRefused = false;
    _duration = Duration.zero;
  }

  void togglePlay() {
    if (_failure != null) return retry();
    if (_finished) return _replay();
    if (!_started) return;
    if (isPlaying) {
      unawaited(_controller!.pause());
      _savePosition();
      if (_shift == null && !_recorded) _startShift();
    } else {
      _resume();
    }
  }

  void _startShift() {
    final shift = _shift = newTimeShift?.call(_source!, height);
    if (shift == null) return;
    journal.add('Pause');
    _canUpgrade = false;
    shift.addListener(notifyListeners);
    unawaited(shift.start());
    notifyListeners();
  }

  void _resume() {
    final shift = _shift;
    if (shift == null || _delayed) {
      unawaited(_controller!.play());
    } else if (_behind < _shortPauseSeconds && !_liveLost) {
      _dropShift();
      unawaited(_controller!.play());
      notifyListeners();
    } else if (shift.ready) {
      journal.add('Reprise avec $_behind s de retard');
      _release();
      _delayed = true;
      _open('${shift.url}', [
        '--network-caching=2000',
        if (debug) '--verbose=2',
      ]);
      notifyListeners();
    } else if (_behind < _staleSeconds && !_liveLost) {
      _dropShift();
      unawaited(_controller!.play());
      notifyListeners();
    } else {
      backToLive();
    }
  }

  /// Abandonne ce qui a été gardé et rejoint le direct.
  void backToLive() {
    if (_channel == null) return;
    _restart();
    _setNotice('Retour au direct');
    notifyListeners();
  }

  void _dropShift() {
    _shift
      ?..removeListener(notifyListeners)
      ..dispose();
    _shift = null;
    _delayed = _liveLost = false;
    _behind = 0;
  }

  void toggleMute() {
    _muted = !_muted;
    if (_started) _applyVolume();
    notifyListeners();
  }

  void _applyVolume() => unawaited(_controller!.setVolume(_muted ? 0 : 100));

  /// Qualité appliquée : la demande, ou la limite de l'automatisme.
  StreamQuality get _effective =>
      _quality == StreamQuality.auto ? _ceiling : _quality;

  StreamSource _choose() {
    return _pinned ?? _effective.pick(_working);
  }

  List<StreamSource> get _working {
    final sources = _channel!.sources;
    final working = sources.where((s) => !_broken.contains(s)).toList();
    return working.isEmpty ? sources : working;
  }

  /// Le cran suivant qui change vraiment quelque chose pour cette chaîne, ou
  /// `null` : inutile de couper l'image pour relancer le même flux.
  StreamQuality? _nextCeiling({required bool up}) {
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
    if (_source!.url.path.endsWith('.m3u8')) return steps.firstOrNull;
    return steps.where((q) => q.pick(_working) != _source).firstOrNull;
  }

  bool get _hasSpare =>
      _pinned == null &&
      _channel!.sources.any((s) => s != _source && !_broken.contains(s));

  /// Relance la chaîne. Une vidéo reprend où elle en était.
  void _restart() {
    final from = _from;
    _release();
    _dropShift();
    final source = _source = _choose();
    journal.add(
      'Ouverture : ${source.name} ${source.url} (${_effective.name})',
    );
    _openFrom(source.url, from);
    if (isRecorded != null && !_channel!.isVideo) {
      unawaited(_checkRecorded(source));
    }
    if (findPicture != null && source.url.path.endsWith('.m3u8')) {
      unawaited(_checkPicture(source));
    }
  }

  /// Un direct, lui, n'a pas d'endroit où reprendre.
  Duration get _from => _recorded ? _lastPosition : _resumeAt;

  void _openFrom(Uri url, Duration from) {
    _open('$url', [
      ...vlcOptionsFor(_source!, _effective, debug: debug),
      if (from > Duration.zero) ':start-time=${from.inSeconds}',
    ]);
    _lastPosition = from;
  }

  Future<void> _checkRecorded(StreamSource source) async {
    final bool recorded;
    try {
      recorded = await isRecorded!(source);
    } on Exception catch (e) {
      return journal.add('Direct ou vidéo, impossible à dire : $e');
    }
    if (_source != source || _recorded == recorded || _delayed) return;
    _recorded = recorded;
    if (recorded) {
      journal.add('Vidéo enregistrée');
      _dropShift();
      _reportVideo();
    }
    notifyListeners();
  }

  void _reportVideo() {
    if (_reported || !isVideo) return;
    _reported = true;
    onVideo?.call(_channel!, _duration);
  }

  /// Pendant que la chaîne démarre, pour ne pas la retarder.
  Future<void> _checkPicture(StreamSource source) async {
    final opened = _controller;
    final Uri? better;
    try {
      better = await findPicture!(source, _effective);
    } on NoPicture {
      if (_controller == opened) _fail('Cette chaîne n’envoie pas d’image.');
      return;
    } on Exception catch (e) {
      journal.add('Contrôle de l’image impossible : $e');
      return;
    }
    if (better == null || _controller != opened || _shift != null) return;
    journal.add('Pas d’image dans cette qualité, passage à $better');
    final from = _from;
    _release();
    _openFrom(better, from);
    _setNotice('Image absente : passage à une autre qualité');
    notifyListeners();
  }

  void _open(String url, List<String> options) {
    _started = _progressed = _canUpgrade = _canSeek = _finished = false;
    _reported = false;
    _duration = Duration.zero;
    _failure = null;
    _lastShown = null;
    _lastPosition = Duration.zero;
    _seconds = _still = _stable = _waited = 0;
    _stalls.clear();
    _lastState = null;
    _audioTracks = _subtitleTracks = const [];
    _audioTrack = _subtitleTrack = -1;
    _audioApplied = _subtitlesApplied = false;
    _controller = VlcPlayerController.network(
      url,
      options: VlcPlayerOptions(extras: options),
    )..addListener(_onPlayerChanged);
    _startTimer = Timer(
      _hasSpare && !_delayed ? switchTimeout : startTimeout,
      () => _fail('La $kind ne répond pas.'),
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    unawaited(WakelockPlus.enable());
  }

  void _onPlayerChanged() {
    final value = _controller!.value;
    final size = value.size;
    final state =
        '${value.playingState.name}, '
        'image ${size.width.round()}×${size.height.round()}, '
        '${value.audioTracksCount} piste(s) audio';
    if (state != _lastState) {
      _lastState = state;
      journal.add('VLC : $state');
    }
    if ((value.hasError || value.isEnded) && _shift != null && !_delayed) {
      // La copie prendra le relais à la reprise.
      _liveLost = true;
      return;
    }
    if (value.hasError) return _fail('Cette $kind est indisponible.');
    if (value.isEnded) {
      final left = _duration - _lastPosition;
      if (isVideo && left < _endMargin) return _finish();
      return _fail('La diffusion est terminée.');
    }
    if (value.duration > Duration.zero) _duration = value.duration;
    if (value.isPlaying && !_started) {
      _startTimer?.cancel();
      _started = true;
      if (!_delayed) onStarted?.call(_channel!);
      if (_muted) _applyVolume();
      unawaited(_readTracks());
    }
    _reportVideo();
    // VLC signale la position plusieurs fois par seconde : on ne redessine
    // que si quelque chose de visible a changé.
    final shown = (_started, value.isPlaying, value.size, isVideo);
    if (shown == _lastShown) return;
    _lastShown = shown;
    notifyListeners();
  }

  void _finish() {
    final next = _nextRefused || _duration < _nextNotice * 3
        ? null
        : nextOf?.call(_channel!);
    onWatched?.call(_channel!);
    _finished = true;
    _still = 0;
    _canUpgrade = false;
    onPosition?.call(_channel!, null);
    if (next != null) return open(next, keepSize: true);
    _release();
    unawaited(WakelockPlus.disable());
    notifyListeners();
  }

  Future<void> _checkSeek() async {
    final opened = _controller;
    final bool seekable;
    try {
      seekable = await opened!.isSeekable() ?? false;
    } on Object catch (e) {
      return journal.add('Déplacement impossible à vérifier : $e');
    }
    if (!seekable || _controller != opened) return;
    _canSeek = true;
    notifyListeners();
  }

  /// Surveille la fluidité, chaque seconde. Sur Android, le plugin ne signale
  /// pas les coupures : on les reconnaît à la position qui n'avance plus.
  void _tick() {
    if (_shift != null && !isPlaying) {
      _behind++;
      notifyListeners();
    }
    if (!_started) {
      if (++_waited == _slowSeconds) notifyListeners();
      return;
    }
    if (!isPlaying) return;
    _seconds++;
    // Certaines pistes ne sont connues qu'après quelques secondes.
    if (_seconds == 2 || _seconds == 6 || _seconds % 20 == 0) {
      unawaited(_readTracks());
    }
    final position = _controller!.value.position;
    if (position != _lastPosition) {
      _lastPosition = position;
      final wasStalled = _isStalled;
      _progressed = true;
      if (isVideo && !_canSeek) unawaited(_checkSeek());
      if (_seconds % 10 == 0) _savePosition();
      _still = 0;
      _stable++;
      final offer =
          !_canUpgrade &&
          _shift == null &&
          _pinned == null &&
          _quality == StreamQuality.auto &&
          _stable >= _upgradeAfter &&
          _nextCeiling(up: true) != null;
      if (offer) _canUpgrade = true;
      if (offer || wasStalled || isVideo && _nearEnd) notifyListeners();
      return;
    }
    // Certains flux n'indiquent jamais de position : rien à en déduire.
    if (!_progressed) return;
    _still++;
    if (_still == _stallSeconds) journal.add('Image figée');
    if (_still == _stallSeconds) {
      _stable = 0;
      _canUpgrade = false;
      _stalls
        ..removeWhere((second) => _seconds - second > _stallWindowSeconds)
        ..add(_seconds);
      notifyListeners();
      if (_stalls.length >= _maxStalls) _downgrade();
    } else if (_still == _longStallSeconds) {
      _downgrade();
    } else if (_still == _deadSeconds) {
      _fail('La diffusion s’est interrompue.');
    }
  }

  void _downgrade() {
    if (_quality != StreamQuality.auto || _pinned != null || _delayed) return;
    final next = _nextCeiling(up: false);
    if (next == null) return;
    _ceiling = next;
    _restart();
    _setNotice('Connexion lente : qualité ${qualityLabel(next).toLowerCase()}');
    notifyListeners();
  }

  void _setNotice(String? notice) {
    if (notice != null) journal.add(notice);
    _noticeTimer?.cancel();
    _notice = notice;
    if (notice == null) return;
    _noticeTimer = Timer(const Duration(seconds: 5), () {
      _notice = null;
      notifyListeners();
    });
  }

  /// « vidéo » ou « chaîne », pour les messages.
  String get kind => _recorded ? 'vidéo' : 'chaîne';

  void _fail(String message) {
    if (_failure != null) return;
    journal.add('Échec : $message');
    // La copie est finie ou illisible : le direct, lui, continue.
    if (_delayed) return backToLive();
    _broken.add(_source!);
    if (_hasSpare) {
      _restart();
      _setNotice('Essai d’une autre version de la $kind');
    } else {
      _failure = message;
      // Une version choisie à la main ne dit rien des autres.
      if (_pinned == null) onFailed?.call(_channel!);
      _release();
      _dropShift();
      unawaited(WakelockPlus.disable());
    }
    notifyListeners();
  }

  void _release() {
    _startTimer?.cancel();
    _ticker?.cancel();
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    controller.removeListener(_onPlayerChanged);
    // La vue doit d'abord quitter l'écran : elle écoute encore le lecteur.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_disposeController(controller)),
    );
  }

  /// Le plugin lève une erreur si on libère le lecteur avant la création de
  /// sa vue native (fermeture immédiate) : il n'y a alors rien à libérer.
  static Future<void> _disposeController(VlcPlayerController c) async {
    try {
      await c.dispose();
    } on Object catch (e) {
      debugPrint('Libération du lecteur : $e');
      journal.add('Libération du lecteur : $e');
    }
  }

  @override
  void dispose() {
    _savePosition();
    _release();
    _dropShift();
    _noticeTimer?.cancel();
    unawaited(WakelockPlus.disable());
    super.dispose();
  }
}
