import 'package:flutter/foundation.dart';

import '../../models/channel.dart';
import '../../models/playlist_source.dart';
import '../sync/shared_data.dart';
import 'catalog_base.dart';
import 'channel_index.dart';
import 'favorites.dart';
import 'filters.dart';
import 'playlist_repository.dart';
import 'posters.dart';
import 'sources.dart';
import 'user_store.dart';
import 'video_library.dart';
import 'viewing.dart';

export 'filters.dart' show Facet;
export 'sources.dart' show defaultPlaylist;

/// Tout le contenu de l'application : les chaînes et vidéos des sources
/// actives, et ce que l'utilisateur en fait.
class Catalog extends CatalogBase
    with Sources, Filters, Favorites, Viewing, Posters {
  Catalog(this.repository, {this.index});

  @override
  final PlaylistRepository repository;
  @override
  final ChannelIndex? index;
  @override
  UserStore get user => repository.user;

  Playlist? _playlist;
  List<Channel> _channels = const [];
  VideoLibrary _library = VideoLibrary(const []);
  Map<String, Channel> _byKey = const {};

  /// Tout le contenu des sources, ou `null` avant le premier import.
  Playlist? get playlist => _playlist;
  @override
  List<Channel> get channels => _channels;
  @override
  VideoLibrary get library => _library;
  @override
  Channel? channelOf(String key) => _byKey[key];

  List<Channel> videosOf(PlaylistSource source) => [
    for (final video in _library.videos)
      if (video.origins.contains(source.id)) video,
  ];

  @override
  Future<void> rebuild({bool keepFilters = true}) async {
    _playlist = await repository.merge(
      sources.where((s) => s.enabled),
      index: index?.path,
    );
    if (_playlist!.channels.isEmpty) {
      // Copies perdues : l'application repart comme au premier lancement.
      _playlist = null;
      return;
    }
    _sort();
    renewFilters(keep: keepFilters);
  }

  @override
  void onVideoLearned() {
    if (_playlist == null) return;
    _sort();
    applyFilters();
  }

  /// Sépare les chaînes des vidéos, et retrouve les favoris.
  void _sort() {
    final channels = <Channel>[], videos = <Channel>[];
    for (final channel in _playlist!.channels) {
      if (channel.isVideo) {
        videos.add(channel);
      } else if (isLearned(channel)) {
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
    adoptGroupedKeys();
    indexChannels();
  }

  /// Mode diagnostic du lecteur.
  bool get debug => user.debug;

  Future<void> saveDebug(bool value) async {
    await user.saveDebug(value);
    notifyListeners();
  }

  /// Ce que le téléphone et la télé partagent.
  SharedData get shared => SharedData(
    sources: [
      for (final source in sources)
        if (source.url case final url?)
          (url: '$url', label: source.label, enabled: source.enabled),
    ],
    favorites: sharedFavorites,
    groups: sharedGroups,
    positions: sharedPositions,
    durations: sharedDurations,
    watched: sharedWatched,
  );

  /// Applique ce qui a changé sur l'autre appareil entre [before] et [after],
  /// sans toucher à ce qui n'a été fait que sur celui-ci.
  Future<void> applyShared(SharedData before, SharedData after) async {
    if (!listEquals(before.sources, after.sources)) {
      return exclusive(() async {
        final changed = await mergeSources(before.sources, after.sources);
        await _mergeShared(before, after);
        if (changed) await rebuild();
      });
    }
    // Sans source à relire, rien à attendre ni à montrer.
    await _mergeShared(before, after);
  }

  Future<void> _mergeShared(SharedData before, SharedData after) async {
    mergeFavorites(before, after);
    mergeViewing(before, after);
    // Trier des milliers de chaînes prend du temps : seulement s'il le faut.
    if (_playlist != null &&
        (!listEquals(before.favorites, after.favorites) ||
            '${before.groups}' != '${after.groups}' ||
            !mapEquals(before.durations, after.durations))) {
      _sort();
      applyFilters();
    }
    notifyListeners();
    await saveFavorites();
    await saveViewing();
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
