import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/channel.dart';
import 'channel_index.dart';
import 'labels.dart';
import 'playlist_repository.dart';
import 'shared_data.dart';
import 'video_library.dart';

/// Une valeur de filtre et le nombre de chaînes concernées.
typedef Facet = ({String value, String label, int count});

/// Playlist publique chargée au premier lancement.
const defaultPlaylist = 'https://iptv-org.github.io/iptv/index.m3u';

/// État du catalogue : sources, chaînes réunies, filtres et favoris.
class Catalog extends ChangeNotifier {
  Catalog(this._repository, {this.index})
    : _sources = _repository.sources,
      _favorites = _repository.favorites,
      _groups = _repository.groups,
      _recents = _repository.recents,
      _positions = _repository.positions,
      _durations = _repository.durations,
      _watched = _repository.watched,
      _posters = _repository.posters;

  static const maxRecents = 30;

  /// Un peu moins d'un jour, pour ne pas sauter le lendemain à la même heure.
  static const _maxAge = Duration(hours: 20);
  static const _retryDelay = Duration(minutes: 15);
  static const _shortestVideo = Duration(minutes: 1);

  final PlaylistRepository _repository;

  /// Annuaire public qui complète les sources.
  final ChannelIndex? index;
  List<PlaylistSource> _sources;
  final Set<int> _unreachable = {};
  final List<String> _favorites;
  final Map<String, Set<String>> _groups;
  final List<String> _recents;
  final Map<String, Duration> _positions;
  final Map<String, Duration> _durations;
  final List<String> _watched;
  final Map<String, bool> _posters;
  Timer? _postersChanged;

  Playlist? _playlist;
  List<Channel> _channels = const [];
  VideoLibrary _library = VideoLibrary(const []);
  Map<String, Channel> _byKey = const {};
  List<(Channel, String)> _searchable = const [];
  List<Channel> _visible = const [];
  List<Facet> _categories = const [];
  List<Facet> _countries = const [];
  bool _loading = false;
  Future<void>? _last;
  bool _refreshing = false;
  final Map<int, DateTime> _lastAttempts = {};
  int _selection = 0;
  String _query = '';
  String? _category;
  String? _country;
  int? _origin;

  /// Tout le contenu des sources, ou `null` avant le premier import.
  Playlist? get playlist => _playlist;

  /// Les chaînes, sans les vidéos.
  List<Channel> get channels => _channels;
  VideoLibrary get library => _library;
  bool get loading => _loading;

  /// Sources dans l'ordre de préférence.
  List<PlaylistSource> get sources => List.unmodifiable(_sources);

  /// Le site n'a pas répondu la dernière fois : on utilise sa copie.
  bool isUnreachable(PlaylistSource source) => _unreachable.contains(source.id);

  /// Change quand l'utilisateur demande une autre liste, pas quand la sienne
  /// est actualisée.
  int get selection => _selection;
  List<Channel> get visible => _visible;
  List<Facet> get categories => _categories;
  List<Facet> get countries => _countries;
  String get query => _query;
  String? get category => _category;
  String? get country => _country;

  /// Seule source affichée, ou `null` pour toutes.
  PlaylistSource? get origin =>
      _sources.where((s) => s.id == _origin).firstOrNull;

  /// Les sources actives, avec leur nombre de chaînes.
  List<Facet> get origins => [
    for (final source in _sources)
      if (source.enabled)
        if (channelsOf(source) case final count when count > 0)
          (value: '${source.id}', label: source.label, count: count),
  ];

  int channelsOf(PlaylistSource source) =>
      _channels.where((c) => c.origins.contains(source.id)).length;

  List<Channel> videosOf(PlaylistSource source) => [
    for (final video in _library.videos)
      if (video.origins.contains(source.id)) video,
  ];
  bool get hasFilters =>
      _query.isNotEmpty ||
      _category != null ||
      _country != null ||
      _origin != null;

  /// Relit les copies gardées sur le téléphone.
  Future<void> restore() => _exclusive(() async {
    await _repository.adoptFormerPlaylist();
    _sources = _repository.sources;
    if (_sources.isNotEmpty) await _rebuild();
  });

  /// Ajoute une source, ou l'actualise si elle est déjà là.
  Future<void> importUrl(String input) => _exclusive(() async {
    final url = parseUserUrl(input);
    final received = await _repository.download(url);
    final known = _sources.where((s) => s.url == url).firstOrNull;
    await _receive(
      known ?? PlaylistSource(id: _newId, label: _newLabel(url), url: url),
      received,
      enable: true,
    );
    await _rebuild(keepFilters: false);
  });

  /// Ajoute un fichier, ou remplace celui du même nom.
  Future<void> importFile(String name, List<int> bytes) => _exclusive(() async {
    final received = await _repository.check(bytes);
    final known = _sources
        .where((s) => s.url == null && (s.file ?? s.label) == name)
        .firstOrNull;
    await _receive(
      known ?? PlaylistSource(id: _newId, label: name, file: name),
      received,
      enable: true,
    );
    await _rebuild(keepFilters: false);
  });

  /// Retélécharge toutes les sources actives. Celles qui échouent gardent
  /// leur ancienne copie, et sont nommées dans l'erreur.
  Future<void> refresh() => _exclusive(() async {
    final failed = await _download(_sources.where((s) => s.enabled));
    await _rebuild();
    if (failed.isEmpty) return;
    final (source, error) = failed.first;
    throw PlaylistException(
      _sources.length == 1
          ? error.message
          : failed.length == 1
          ? '${source.label} : ${error.message}'
          : '${failed.length} sources n’ont pas répondu. '
                'Leur ancienne liste est gardée.',
    );
  });

  /// Actualise en arrière-plan ce qui date de la veille. Sans réseau ou si un
  /// site est en panne, l'ancienne liste reste en place, sans message.
  Future<void> refreshIfOld() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final now = _repository.now();
      bool older(DateTime? date, Duration age) =>
          date == null || now.difference(date).abs() >= age;
      final old = [
        for (final source in _sources)
          if (source.enabled &&
              source.url != null &&
              older(_lastAttempts[source.id], _retryDelay) &&
              (older(source.updatedAt, _maxAge) ||
                  !_repository.hasCopy(source.id)))
            source,
      ];
      for (final source in old) {
        _lastAttempts[source.id] = now;
      }
      final failed = await _download(old);
      final completed = await index?.refreshIfOld() ?? false;
      if (completed || failed.length < old.length) await _exclusive(_rebuild);
    } finally {
      _refreshing = false;
    }
  }

  Future<List<(PlaylistSource, PlaylistException)>> _download(
    Iterable<PlaylistSource> sources,
  ) async {
    final failed = <(PlaylistSource, PlaylistException)>[];
    await Future.wait([
      for (final source in sources)
        if (source.url case final url?)
          () async {
            try {
              final received = await _repository.download(url);
              // Elle a pu être supprimée pendant le téléchargement.
              if (_sources.any((s) => s.id == source.id)) {
                await _receive(source, received);
              }
            } on PlaylistException catch (e) {
              debugPrint('Actualisation de ${source.label} : $e');
              _unreachable.add(source.id);
              failed.add((source, e));
            }
          }(),
    ]);
    return failed;
  }

  Future<void> _receive(
    PlaylistSource source,
    Received received, {
    bool? enable,
  }) async {
    await _repository.write(source.id, received.bytes);
    _unreachable.remove(source.id);
    // Relue maintenant : elle a pu être renommée entre-temps.
    final index = _sources.indexWhere((s) => s.id == source.id);
    final updated = (index < 0 ? source : _sources[index]).copyWith(
      updatedAt: source.url == null ? null : _repository.now(),
      count: received.count,
      videos: received.videos,
      enabled: enable,
    );
    index < 0 ? _sources.add(updated) : _sources[index] = updated;
    await _repository.saveSources(_sources);
  }

  int get _newId => _sources.fold(0, (id, s) => s.id > id ? s.id : id) + 1;

  /// L'hôte du site, précisé quand une autre source en vient déjà.
  String _newLabel(Uri url) {
    final file = url.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return _sources.any((s) => s.url?.host == url.host) && file != null
        ? '${url.host} · $file'
        : url.host;
  }

  Future<void> renameSource(PlaylistSource source, String label) async {
    final index = _sources.indexWhere((s) => s.id == source.id);
    if (index < 0) return;
    final former = _sources[index];
    _sources[index] = former.copyWith(
      label: label,
      // Les fichiers ajoutés avant la 0.9.3 n'ont que leur nom affiché.
      file: former.url == null ? former.file ?? former.label : null,
    );
    notifyListeners();
    await _repository.saveSources(_sources);
  }

  Future<void> enableSource(PlaylistSource source, bool enabled) =>
      _exclusive(() async {
        if (!enabled) _keepOne(source);
        final index = _sources.indexWhere((s) => s.id == source.id);
        if (index < 0) return;
        _sources[index] = _sources[index].copyWith(enabled: enabled);
        await _repository.saveSources(_sources);
        await _rebuild();
      });

  /// À qualité égale, les flux de [source] seront essayés en premier.
  Future<void> preferSource(PlaylistSource source) => _exclusive(() async {
    final index = _sources.indexWhere((s) => s.id == source.id);
    if (index <= 0) return;
    _sources.insert(0, _sources.removeAt(index));
    await _repository.saveSources(_sources);
    await _rebuild();
  });

  Future<void> removeSource(PlaylistSource source) => _exclusive(() async {
    _keepOne(source);
    _sources.removeWhere((s) => s.id == source.id);
    await _repository.saveSources(_sources);
    await _repository.delete(source.id);
    await _rebuild();
  });

  /// Ce que le téléphone et la télé partagent.
  SharedData get shared => SharedData(
    sources: [
      for (final source in _sources)
        if (source.url case final url?)
          (url: '$url', label: source.label, enabled: source.enabled),
    ],
    favorites: [..._favorites],
    groups: {
      for (final MapEntry(:key, :value) in _groups.entries) key: [...value],
    },
    positions: _seconds(_positions),
    durations: _seconds(_durations),
    watched: [..._watched],
  );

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

  /// Les noms possibles d'un favori ici. Voir [NamesOf].
  Set<String> namesOf(String key) => {
    key,
    if (_byKey[key] case final channel?) ...[
      channel.key,
      _favoriteKey(channel),
    ],
  };

  /// Applique ce qui a changé sur l'autre appareil entre [before] et [after],
  /// sans toucher à ce qui n'a été fait que sur celui-ci.
  Future<void> applyShared(SharedData before, SharedData after) async {
    if (!listEquals(before.sources, after.sources)) {
      return _exclusive(() async {
        final changed = await _mergeSources(before.sources, after.sources);
        await _mergeShared(before, after);
        if (changed) await _rebuild();
      });
    }
    // Sans source à relire, rien à attendre ni à montrer.
    await _mergeShared(before, after);
  }

  Future<void> _mergeShared(SharedData before, SharedData after) async {
    void merge(List<String> mine, List<String> before, List<String> after) {
      final merged = mergeLists(mine, before, after);
      mine
        ..clear()
        ..addAll(merged);
    }

    merge(_favorites, before.favorites, after.favorites);
    merge(_watched, before.watched, after.watched);
    for (final name in {...before.groups.keys, ...after.groups.keys}) {
      final merged = mergeLists(
        [...?_groups[name]],
        [...?before.groups[name]],
        [...?after.groups[name]],
      );
      merged.isEmpty && !after.groups.containsKey(name)
          ? _groups.remove(name)
          : _groups[name] = merged.toSet();
    }
    _merge(_positions, before.positions, after.positions);
    _merge(_durations, before.durations, after.durations);
    // Trier des milliers de chaînes prend du temps : seulement s'il le faut.
    if (_playlist case final playlist?
        when !listEquals(before.favorites, after.favorites) ||
            '${before.groups}' != '${after.groups}' ||
            !mapEquals(before.durations, after.durations)) {
      _sort(playlist.channels);
      _applyFilters();
    }
    notifyListeners();
    await _repository.saveFavorites(_favorites);
    await _repository.saveGroups(_groups);
    await _repository.saveWatched(_watched);
    await _repository.savePositions(_positions);
    await _repository.saveDurations(_durations);
  }

  /// Renvoie `true` si les chaînes sont à relire.
  Future<bool> _mergeSources(
    List<SharedSource> before,
    List<SharedSource> after,
  ) async {
    final old = {for (final s in before) s.url: s};
    final wanted = {for (final s in after) s.url: s};
    var changed = false;
    for (final source in after) {
      final index = _sources.indexWhere((s) => '${s.url}' == source.url);
      if (index >= 0) {
        if (old[source.url] == source) continue;
        changed |= _sources[index].enabled != source.enabled;
        _sources[index] = _sources[index].copyWith(
          label: source.label,
          enabled: source.enabled,
        );
      } else if (!old.containsKey(source.url)) {
        final added = PlaylistSource(
          id: _newId,
          label: source.label,
          url: parseUserUrl(source.url),
          enabled: source.enabled,
        );
        _sources.add(added);
        // Sans réponse, elle sera retentée avec l'actualisation quotidienne.
        if (source.enabled) await _download([added]);
        changed = true;
      }
    }
    final removed = [
      for (final source in _sources)
        if (old.containsKey('${source.url}') &&
            !wanted.containsKey('${source.url}'))
          source,
    ];
    // Un téléphone qui n'a que des fichiers ne vide pas la télé.
    if (removed.length == _sources.length) removed.clear();
    for (final source in removed) {
      _sources.remove(source);
      await _repository.delete(source.id);
      changed = true;
    }
    if (!listEquals([...old.keys], [...wanted.keys])) {
      final order = [...wanted.keys];
      int rank(PlaylistSource source) =>
          switch (order.indexOf('${source.url}')) {
            -1 => order.length + _sources.indexOf(source),
            final index => index,
          };
      final sorted = [..._sources]..sort((a, b) => rank(a).compareTo(rank(b)));
      changed |= !listEquals(sorted, _sources);
      _sources = sorted;
    }
    // Jamais de télé sans aucune chaîne.
    if (_sources.isNotEmpty && !_sources.any((s) => s.enabled)) {
      _sources[0] = _sources[0].copyWith(enabled: true);
      changed = true;
    }
    await _repository.saveSources(_sources);
    return changed;
  }

  void _keepOne(PlaylistSource source) {
    if (_sources.any((s) => s.enabled && s.id != source.id)) return;
    throw const PlaylistException(
      'Gardez au moins une source active : sans elle, plus aucune chaîne.',
    );
  }

  /// Une opération à la fois, dans l'ordre des demandes.
  Future<void> _exclusive(Future<void> Function() action) async {
    final previous = _last;
    final done = Completer<void>();
    _last = done.future;
    _loading = true;
    notifyListeners();
    await previous;
    try {
      await action();
    } finally {
      done.complete();
      if (identical(_last, done.future)) _loading = false;
      notifyListeners();
    }
  }

  Future<void> _rebuild({bool keepFilters = true}) async {
    final playlist = await _repository.merge(
      _sources.where((s) => s.enabled),
      index: index?.path,
    );
    if (playlist.channels.isEmpty) {
      // Copies perdues : l'application repart comme au premier lancement.
      _playlist = null;
      return;
    }
    _playlist = playlist;
    _sort(playlist.channels);
    // Source désactivée ou supprimée.
    if (!(origin?.enabled ?? false)) _origin = null;
    if (!keepFilters) {
      _query = '';
      _category = _country = _origin = null;
      _selection++;
    }
    _applyFilters();
  }

  /// Sépare les chaînes des vidéos, et prépare la recherche et les filtres.
  void _sort(List<Channel> all) {
    final channels = <Channel>[], videos = <Channel>[];
    for (final channel in all) {
      if (channel.isVideo) {
        videos.add(channel);
      } else if (_isLearned(channel)) {
        videos.add(channel.copyWith(isVideo: true));
      } else {
        channels.add(channel);
      }
    }
    _channels = channels;
    _library = VideoLibrary(videos);
    final sorted = channels.followedBy(videos);
    _byKey = {for (final channel in sorted) channel.key: channel};
    for (final channel in sorted) {
      for (final key in channel.aliases) {
        _byKey.putIfAbsent(key, () => channel);
      }
    }
    _adoptGroupedKeys(_favorites);
    // Un épisode mis en favori désigne désormais sa série.
    final favorites = {
      for (final key in _favorites)
        if (_byKey[key] case final channel?) _favoriteKey(channel) else key,
    };
    _favorites
      ..clear()
      ..addAll(favorites);
    _adoptGroupedKeys(_recents);
    for (final MapEntry(:key, :value) in _groups.entries) {
      _groups[key] = value.map(_groupedKey).toSet();
    }
    _searchable = [
      for (final c in channels)
        // Les noms d'origine aussi : « M6 HD » doit trouver « M6 ».
        (c, normalize({c.name, ...c.sources.map((s) => s.name)}.join(' '))),
    ];
    _categories = _facets(channels.expand((c) => c.categories), categoryLabel);
    _countries = _facets(channels.map((c) => c.country).nonNulls, countryLabel);
  }

  /// L'adresse d'un `.m3u8` ne dit pas s'il s'agit d'une vidéo : on le sait
  /// après l'avoir lu. Une chaîne identifiée reste une chaîne, car certaines
  /// remplacent leur direct par une courte vidéo d'attente.
  bool _isLearned(Channel channel) =>
      channel.tvgId.isEmpty &&
      (_durations[channel.key] ?? Duration.zero) >= _shortestVideo;

  /// Un favori enregistré sous une version (« M6 HD ») désigne désormais la
  /// chaîne qui réunit toutes les versions.
  String _groupedKey(String key) => _byKey[key]?.key ?? key;

  void _adoptGroupedKeys(List<String> keys) {
    final grouped = keys.map(_groupedKey).toSet();
    keys
      ..clear()
      ..addAll(grouped);
  }

  static List<Facet> _facets(
    Iterable<String> values,
    String Function(String) label,
  ) {
    final counts = <String, int>{};
    for (final v in values) {
      counts[v] = (counts[v] ?? 0) + 1;
    }
    return [
      for (final MapEntry(:key, :value) in counts.entries)
        (value: key, label: label(key), count: value),
    ]..sort((a, b) => normalize(a.label).compareTo(normalize(b.label)));
  }

  /// Mode diagnostic du lecteur.
  bool get debug => _repository.debug;

  Future<void> saveDebug(bool value) async {
    await _repository.saveDebug(value);
    notifyListeners();
  }

  StreamQuality get quality => _repository.quality;
  Future<void> saveQuality(StreamQuality quality) =>
      _repository.saveQuality(quality);

  /// Langue et sous-titres choisis. Voir [PlayerSession].
  String? get audioChoice => _repository.audioChoice;
  String? get subtitlesChoice => _repository.subtitlesChoice;
  Future<void> saveTracks(String? audio, String? subtitles) =>
      _repository.saveTracks(audio, subtitles);

  /// Où la vidéo a été arrêtée la dernière fois.
  Duration? positionOf(Channel video) => _positions[video.key];

  Future<void> savePosition(Channel video, Duration? position) async {
    final former = _positions.remove(video.key);
    if (former == null && position == null) return;
    if (position != null) _positions[video.key] = position;
    notifyListeners();
    await _repository.savePositions(_positions);
  }

  /// Durée réelle si la vidéo a déjà été lue, sinon celle de la playlist.
  Duration? durationOf(Channel video) =>
      _durations[video.key] ?? video.duration;

  /// La lecture a montré que [channel] est une vidéo de cette durée.
  Future<void> saveDuration(Channel channel, Duration duration) async {
    if (_durations[channel.key]?.inSeconds == duration.inSeconds) return;
    _durations.remove(channel.key);
    _durations[channel.key] = duration;
    if (!isVideo(channel) && _isLearned(channel) && _playlist != null) {
      _sort(_playlist!.channels);
      _applyFilters();
    }
    notifyListeners();
    await _repository.saveDurations(_durations);
  }

  bool isVideo(Channel channel) =>
      channel.isVideo || (_byKey[channel.key]?.isVideo ?? false);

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
    await _repository.saveWatched(_watched);
  }

  /// L'image de [item] est une affiche en hauteur.
  bool isPoster(LibraryItem item) =>
      item.isPoster ?? _posters['${item.image}'] ?? false;

  /// Le format commun de [items], pour garder une grille régulière : celui que
  /// la playlist impose, sinon celui de la plupart des images déjà vues.
  bool usesPosters(Iterable<LibraryItem> items) {
    var forced = 0, seen = 0;
    for (final item in items) {
      if (item.isPoster case final poster?) {
        forced += poster ? 1 : -1;
      } else if (_posters['${item.image}'] case final poster?) {
        seen += poster ? 1 : -1;
      }
    }
    return forced != 0 ? forced > 0 : seen > 0;
  }

  /// Retient le format d'une image qui vient de s'afficher.
  void savePoster(Uri image, bool isPoster) {
    if (_posters['$image'] == isPoster) return;
    _posters['$image'] = isPoster;
    // Les images d'une page arrivent ensemble : une seule mise à jour.
    _postersChanged ??= Timer(const Duration(milliseconds: 200), () {
      _postersChanged = null;
      notifyListeners();
      _repository.savePosters(_posters).ignore();
    });
  }

  /// Vidéos commencées, la dernière regardée en premier.
  List<Channel> get inProgress => [
    for (final video in _resolve(_positions.keys.toList().reversed))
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

  void search(String query) => _filter(() => _query = query);
  void selectCategory(String? value) => _filter(() => _category = value);
  void selectCountry(String? value) => _filter(() => _country = value);

  void selectOrigin(String? value) =>
      _filter(() => _origin = value == null ? null : int.parse(value));

  void clearFilters() => _filter(() {
    _query = '';
    _category = _country = _origin = null;
  });

  /// Montre toutes les chaînes d'une source, sans autre filtre.
  void showSource(PlaylistSource source) => _filter(() {
    _query = '';
    _category = _country = null;
    _origin = source.id;
  });

  /// Les chaînes qui correspondent, sans tenir compte des filtres. Celles dont
  /// le nom commence ainsi d'abord.
  List<Channel> find(String query) {
    final words = searchWords(query);
    if (words.isEmpty) return const [];
    final first = <Channel>[], others = <Channel>[];
    for (final (channel, text) in _searchable) {
      if (!words.every(text.contains)) continue;
      (text.startsWith(words.first) ? first : others).add(channel);
    }
    return [...first, ...others];
  }

  void _filter(VoidCallback change) {
    change();
    _selection++;
    _applyFilters();
    notifyListeners();
  }

  void _applyFilters() {
    // Chaque mot doit être présent, dans n'importe quel ordre.
    final words = searchWords(_query);
    _visible = [
      for (final (channel, text) in _searchable)
        if ((_origin == null || channel.origins.contains(_origin)) &&
            (_country == null || channel.country == _country) &&
            (_category == null || channel.categories.contains(_category)) &&
            words.every(text.contains))
          channel,
    ];
  }

  /// Les favoris présents dans la playlist courante. Les autres restent
  /// enregistrés : ils reviennent si la chaîne réapparaît.
  List<Channel> favorites({String? group}) => _resolve(
    group == null
        ? _favorites
        : _favorites.where(_groups[group]?.contains ?? (_) => false),
  );

  /// Dernières chaînes regardées. Les vidéos ont leur propre reprise.
  List<Channel> get recents => [
    for (final channel in _resolve(_recents))
      if (!channel.isVideo) channel,
  ];

  List<Channel> favoriteChannels({String? group}) => [
    for (final channel in favorites(group: group))
      if (!channel.isVideo) channel,
  ];

  List<Channel> get favoriteVideos => [
    for (final channel in favorites())
      if (channel.isVideo) channel,
  ];

  List<Channel> _resolve(Iterable<String> keys) =>
      keys.map((key) => _byKey[key]).nonNulls.toList();

  List<String> get groups => _groups.keys.toList();

  /// Une série n'a pas de clé à elle : son premier épisode la représente. Le
  /// cœur est ainsi le même sur sa fiche et sur chacun de ses épisodes.
  String _favoriteKey(Channel channel) =>
      _library.showOf(channel)?.episodes.first.video.key ?? channel.key;

  bool isFavorite(Channel channel) =>
      _favorites.contains(_favoriteKey(channel));

  bool isInGroup(String group, Channel channel) =>
      _groups[group]?.contains(channel.key) ?? false;

  Future<void> toggleFavorite(Channel channel) async {
    final key = _favoriteKey(channel);
    if (!_favorites.remove(key)) {
      _favorites.add(key);
    } else {
      for (final keys in _groups.values) {
        keys.remove(key);
      }
    }
    notifyListeners();
    await _repository.saveFavorites(_favorites);
    await _repository.saveGroups(_groups);
  }

  /// Place [channel] juste avant [before], ou à la fin si [before] est nul.
  Future<void> moveFavorite(Channel channel, {Channel? before}) async {
    if (channel.key == before?.key || !_favorites.remove(channel.key)) return;
    final index = before == null ? -1 : _favorites.indexOf(before.key);
    _favorites.insert(index < 0 ? _favorites.length : index, channel.key);
    notifyListeners();
    await _repository.saveFavorites(_favorites);
  }

  Future<void> createGroup(String name) async {
    _groups.putIfAbsent(name, () => {});
    notifyListeners();
    await _repository.saveGroups(_groups);
  }

  Future<void> deleteGroup(String name) async {
    _groups.remove(name);
    notifyListeners();
    await _repository.saveGroups(_groups);
  }

  Future<void> toggleInGroup(String group, Channel channel) async {
    final keys = _groups[group];
    if (keys == null) return;
    if (!keys.remove(channel.key)) keys.add(channel.key);
    notifyListeners();
    await _repository.saveGroups(_groups);
  }

  Future<void> addRecent(Channel channel) async {
    if (isVideo(channel)) return;
    _recents
      ..remove(channel.key)
      ..insert(0, channel.key);
    if (_recents.length > maxRecents) _recents.length = maxRecents;
    notifyListeners();
    await _repository.saveRecents(_recents);
  }

  Future<void> clearRecents() async {
    _recents.clear();
    notifyListeners();
    await _repository.saveRecents(_recents);
  }

  /// Chaînes du même pays et de la même catégorie principale.
  List<Channel> similarTo(Channel channel, {int limit = 40}) => [
    for (final other in _channels)
      if (other.key != channel.key &&
          other.country == channel.country &&
          (channel.categories.isEmpty ||
              other.categories.contains(channel.categories.first)))
        other,
  ].take(limit).toList();
}
