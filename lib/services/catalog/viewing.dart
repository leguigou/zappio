import '../../models/channel.dart';
import '../sync/shared_data.dart';
import 'catalog_base.dart';
import 'video_library.dart';

/// Ce que l'on a vu des vidéos : position, durée, vidéos terminées.
mixin Viewing on CatalogBase {
  static const _shortestVideo = Duration(minutes: 1);

  late final Map<String, Duration> _positions = user.positions;
  late final Map<String, Duration> _durations = user.durations;
  late final List<String> _watched = user.watched;

  /// La lecture vient de montrer qu'une chaîne est en fait une vidéo.
  void onVideoLearned();

  /// L'adresse d'un `.m3u8` ne dit pas s'il s'agit d'une vidéo : on le sait
  /// après l'avoir lu. Une chaîne identifiée reste une chaîne, car certaines
  /// remplacent leur direct par une courte vidéo d'attente.
  bool isLearned(Channel channel) =>
      channel.tvgId.isEmpty &&
      (_durations[channel.key] ?? Duration.zero) >= _shortestVideo;

  /// Où la vidéo a été arrêtée la dernière fois.
  Duration? positionOf(Channel video) => _positions[video.key];

  Future<void> savePosition(Channel video, Duration? position) async {
    final former = _positions.remove(video.key);
    if (former == null && position == null) return;
    if (position != null) _positions[video.key] = position;
    notifyListeners();
    await user.savePositions(_positions);
  }

  /// Durée réelle si la vidéo a déjà été lue, sinon celle de la playlist.
  Duration? durationOf(Channel video) =>
      _durations[video.key] ?? video.duration;

  /// La lecture a montré que [channel] est une vidéo de cette durée.
  Future<void> saveDuration(Channel channel, Duration duration) async {
    if (_durations[channel.key]?.inSeconds == duration.inSeconds) return;
    _durations.remove(channel.key);
    _durations[channel.key] = duration;
    if (!isVideo(channel) && isLearned(channel)) onVideoLearned();
    notifyListeners();
    await user.saveDurations(_durations);
  }

  /// Part déjà vue, de 0 à 1, ou `null` si la vidéo n'est pas commencée.
  double? progressOf(Channel video) {
    final position = positionOf(video), duration = durationOf(video);
    if (position == null || duration == null || duration <= Duration.zero) {
      return null;
    }
    return (position.inSeconds / duration.inSeconds).clamp(0.0, 1.0);
  }

  bool isWatched(Channel video) => _watched.contains(video.key);

  Future<void> addWatched(Channel video) async {
    _watched
      ..remove(video.key)
      ..add(video.key);
    notifyListeners();
    await user.saveWatched(_watched);
  }

  /// Vidéos commencées, la dernière regardée en premier.
  List<Channel> get inProgress => [
    for (final video in resolve(_positions.keys.toList().reversed))
      if (video.isVideo) video,
  ];

  /// L'épisode commencé, sinon celui qui suit le dernier vu.
  Episode resumeOf(Show show) {
    Episode? find(String key) =>
        show.episodes.where((e) => e.video.key == key).firstOrNull;
    final started = _positions.keys.toList().reversed.map(find).nonNulls;
    if (started.isNotEmpty) return started.first;
    final seen = _watched.reversed.map(find).nonNulls.firstOrNull;
    return (seen == null ? null : show.after(seen)) ?? show.episodes.first;
  }

  /// La série est entamée. Une fois vue en entier, elle repart du début.
  bool isStarted(Show show) {
    final resume = resumeOf(show);
    return positionOf(resume.video) != null || resume != show.episodes.first;
  }

  /// En secondes, comme elles sont échangées.
  Map<String, int> get sharedPositions => _seconds(_positions);
  Map<String, int> get sharedDurations => _seconds(_durations);
  List<String> get sharedWatched => [..._watched];

  /// Applique ce qui a changé sur l'autre appareil.
  void mergeViewing(SharedData before, SharedData after) {
    replaceAll(_watched, mergeLists(_watched, before.watched, after.watched));
    _merge(_positions, before.positions, after.positions);
    _merge(_durations, before.durations, after.durations);
  }

  Future<void> saveViewing() async {
    await user.saveWatched(_watched);
    await user.savePositions(_positions);
    await user.saveDurations(_durations);
  }

  static Map<String, int> _seconds(Map<String, Duration> times) =>
      times.map((key, value) => MapEntry(key, value.inSeconds));

  static void _merge(
    Map<String, Duration> mine,
    Map<String, int> before,
    Map<String, int> after,
  ) {
    final merged = mergeMaps(_seconds(mine), before, after);
    mine
      ..clear()
      ..addAll(merged.map((k, v) => MapEntry(k, Duration(seconds: v))));
  }
}
