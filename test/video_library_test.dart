import 'package:flutter_test/flutter_test.dart';
import 'package:zappio/services/labels.dart';
import 'package:zappio/services/catalog/m3u_parser.dart';
import 'package:zappio/services/catalog/video_library.dart';

VideoLibrary _library(List<(String, String)> entries) => VideoLibrary(
  parseM3u(
    [
      '#EXTM3U',
      for (final (index, (group, title)) in entries.indexed)
        '#EXTINF:-1 tvg-id="x" group-title="$group",$title\n'
            'https://example.invalid/$index.mp4',
    ].join('\n'),
  ),
);

void main() {
  test('reconnaît les épisodes', () {
    String? read(String name) => switch (parseEpisode(name)) {
      (:final show, :final episode)? =>
        '$show|${episode.season}|${episode.number}|${episode.title}',
      null => null,
    };
    expect(read('Ma série S01E02'), 'Ma série|1|2|');
    expect(read('Ma série - s1 e12 - Le titre'), 'Ma série|1|12|Le titre');
    expect(read('Ma.serie.S02.EP03'), 'Ma.serie|2|3|');
    expect(read('Lune Saison 2 Épisode 4'), 'Lune|2|4|');
    expect(read('Lune (1x05)'), 'Lune|1|5|)'.replaceAll(')', ''));
    expect(read('Vacances 1920x1080'), isNull);
    expect(read('S01E01'), isNull);
    expect(read('Les 4 saisons'), isNull);
  });

  test('range par catégorie, réunit et ordonne les séries', () {
    final library = _library([
      ('Séries', 'Lune S02E01'),
      ('Séries', 'Lune S01E02'),
      ('Movies', 'Plage'),
      ('Séries', 'LUNE S01E01'),
      ('', 'Sans rayon'),
      ('Séries', 'Lune S01E02 VO'),
    ]);
    expect(
      [for (final s in library.shelves) (s.name, s.items.length)],
      [('Séries', 1), ('Films', 1), ('Autres vidéos', 1)],
    );
    final show = library.shelves.first.items.single as Show;
    expect(
      [for (final e in show.episodes) e.code],
      ['S1 E1', 'S1 E2', 'S1 E2', 'S2 E1'],
    );
    expect(show.seasons, [1, 2]);
    // L'autre version du même épisode n'est pas la suite.
    expect(library.next(show.episodes[1].video)?.code, 'S2 E1');
    expect(library.next(show.episodes.last.video), isNull);
    expect(library.itemsOf(library.videos), hasLength(3));
  });

  test('même titre : deux vidéos, sauf si seule la qualité change', () {
    final same = _library([('Été', 'Plage'), ('Été', 'Plage')]);
    expect(same.videos, hasLength(2));
    final versions = _library([('Été', 'Plage 720p'), ('Été', 'Plage 1080p')]);
    expect(versions.videos.single.sources, hasLength(2));
  });

  test('durées lisibles', () {
    expect(videoLength(const Duration(seconds: 45)), '45 s');
    expect(videoLength(const Duration(minutes: 24)), '24 min');
    expect(videoLength(const Duration(hours: 1, minutes: 5)), '1 h 05');
    expect(videoLength(const Duration(hours: 2)), '2 h');
    expect(videoLength(const Duration(minutes: 59, seconds: 50)), '1 h');
  });
}
