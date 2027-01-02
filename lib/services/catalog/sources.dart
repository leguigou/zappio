import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/playlist_source.dart';
import '../sync/shared_data.dart';
import 'catalog_base.dart';
import 'channel_index.dart';
import 'playlist_repository.dart';

/// Playlist publique chargée au premier lancement.
const defaultPlaylist = 'https://iptv-org.github.io/iptv/index.m3u';

/// Les playlists de l'utilisateur : ajout, actualisation, ordre.
mixin Sources on CatalogBase {
  /// Un peu moins d'un jour, pour ne pas sauter le lendemain à la même heure.
  static const _maxAge = Duration(hours: 20);
  static const _retryDelay = Duration(minutes: 15);

  PlaylistRepository get repository;

  /// Annuaire public qui complète les sources.
  ChannelIndex? get index;

  late final List<PlaylistSource> _sources = repository.sources;
  final Set<int> _unreachable = {};
  final Map<int, DateTime> _lastAttempts = {};
  bool _loading = false;
  bool _refreshing = false;
  Future<void>? _last;

  bool get loading => _loading;

  /// Sources dans l'ordre de préférence.
  List<PlaylistSource> get sources => List.unmodifiable(_sources);

  /// Le site n'a pas répondu la dernière fois : on utilise sa copie.
  bool isUnreachable(PlaylistSource source) => _unreachable.contains(source.id);

  /// Réunit de nouveau les chaînes des sources actives.
  Future<void> rebuild({bool keepFilters = true});

  /// Relit les copies gardées sur le téléphone.
  Future<void> restore() => exclusive(() async {
    await repository.adoptFormerPlaylist();
    replaceAll(_sources, repository.sources);
    if (_sources.isNotEmpty) await rebuild();
  });

  /// Ajoute une source, ou l'actualise si elle est déjà là.
  Future<void> importUrl(String input) => exclusive(() async {
    final url = parseUserUrl(input);
    final received = await repository.download(url);
    final known = _sources.where((s) => s.url == url).firstOrNull;
    await _receive(
      known ?? PlaylistSource(id: _newId, label: _newLabel(url), url: url),
      received,
      enable: true,
    );
    await rebuild(keepFilters: false);
  });

  /// Ajoute un fichier, ou remplace celui du même nom.
  Future<void> importFile(String name, List<int> bytes) => exclusive(() async {
    final received = await repository.check(bytes);
    final known = _sources
        .where((s) => s.url == null && (s.file ?? s.label) == name)
        .firstOrNull;
    await _receive(
      known ?? PlaylistSource(id: _newId, label: name, file: name),
      received,
      enable: true,
    );
    await rebuild(keepFilters: false);
  });

  /// Retélécharge toutes les sources actives. Celles qui échouent gardent
  /// leur ancienne copie, et sont nommées dans l'erreur.
  Future<void> refresh() => exclusive(() async {
    final failed = await _download(_sources.where((s) => s.enabled));
    await rebuild();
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
      final now = repository.now();
      bool older(DateTime? date, Duration age) =>
          date == null || now.difference(date).abs() >= age;
      final old = [
        for (final source in _sources)
          if (source.enabled &&
              source.url != null &&
              older(_lastAttempts[source.id], _retryDelay) &&
              (older(source.updatedAt, _maxAge) ||
                  !repository.hasCopy(source.id)))
            source,
      ];
      for (final source in old) {
        _lastAttempts[source.id] = now;
      }
      final failed = await _download(old);
      final completed = await index?.refreshIfOld() ?? false;
      if (completed || failed.length < old.length) await exclusive(rebuild);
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
              final received = await repository.download(url);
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
    await repository.write(source.id, received.bytes);
    _unreachable.remove(source.id);
    // Relue maintenant : elle a pu être renommée entre-temps.
    final index = _sources.indexWhere((s) => s.id == source.id);
    final updated = (index < 0 ? source : _sources[index]).copyWith(
      updatedAt: source.url == null ? null : repository.now(),
      count: received.count,
      videos: received.videos,
      enabled: enable,
    );
    index < 0 ? _sources.add(updated) : _sources[index] = updated;
    await repository.saveSources(_sources);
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
    await repository.saveSources(_sources);
  }

  Future<void> enableSource(PlaylistSource source, bool enabled) =>
      exclusive(() async {
        if (!enabled) _keepOne(source);
        final index = _sources.indexWhere((s) => s.id == source.id);
        if (index < 0) return;
        _sources[index] = _sources[index].copyWith(enabled: enabled);
        await repository.saveSources(_sources);
        await rebuild();
      });

  /// À qualité égale, les flux de [source] seront essayés en premier.
  Future<void> preferSource(PlaylistSource source) => exclusive(() async {
    final index = _sources.indexWhere((s) => s.id == source.id);
    if (index <= 0) return;
    _sources.insert(0, _sources.removeAt(index));
    await repository.saveSources(_sources);
    await rebuild();
  });

  Future<void> removeSource(PlaylistSource source) => exclusive(() async {
    _keepOne(source);
    _sources.removeWhere((s) => s.id == source.id);
    await repository.saveSources(_sources);
    await repository.delete(source.id);
    await rebuild();
  });

  /// Renvoie `true` si les chaînes sont à relire.
  Future<bool> mergeSources(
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
      await repository.delete(source.id);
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
      replaceAll(_sources, sorted);
    }
    // Jamais de télé sans aucune chaîne.
    if (_sources.isNotEmpty && !_sources.any((s) => s.enabled)) {
      _sources[0] = _sources[0].copyWith(enabled: true);
      changed = true;
    }
    await repository.saveSources(_sources);
    return changed;
  }

  void _keepOne(PlaylistSource source) {
    if (_sources.any((s) => s.enabled && s.id != source.id)) return;
    throw const PlaylistException(
      'Gardez au moins une source active : sans elle, plus aucune chaîne.',
    );
  }

  /// Une opération à la fois, dans l'ordre des demandes.
  Future<void> exclusive(Future<void> Function() action) async {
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
}
