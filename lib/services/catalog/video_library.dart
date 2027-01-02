import '../../models/channel.dart';
import '../labels.dart';

/// Ce qui occupe une vignette de la bibliothèque : une vidéo, ou une série.
sealed class LibraryItem {
  const LibraryItem();

  String get name;
  Uri? get image;

  /// Format de l'image imposé par la playlist, ou `null`.
  bool? get isPoster;
}

class SingleVideo extends LibraryItem {
  const SingleVideo(this.video);

  final Channel video;

  @override
  String get name => video.name;

  @override
  Uri? get image => video.logo;

  @override
  bool? get isPoster => video.isPoster;
}

/// Les épisodes d'une même série, du premier au dernier.
class Show extends LibraryItem {
  const Show(this.name, this.episodes);

  @override
  final String name;
  final List<Episode> episodes;

  @override
  Uri? get image => episodes.map((e) => e.video.logo).nonNulls.firstOrNull;

  @override
  bool? get isPoster =>
      episodes.map((e) => e.video.isPoster).nonNulls.firstOrNull;

  List<int> get seasons => {for (final e in episodes) e.season}.toList();

  List<Episode> episodesOf(int season) => [
    for (final episode in episodes)
      if (episode.season == season) episode,
  ];

  /// L'épisode qui suit [episode]. Une autre version du même épisode, en
  /// version originale par exemple, n'est pas une suite.
  Episode? after(Episode episode) =>
      episodes.where((e) => e.compareTo(episode) > 0).firstOrNull;
}

class Episode implements Comparable<Episode> {
  const Episode(this.season, this.number, this.title, this.video);

  final int season;
  final int number;

  /// Titre propre à l'épisode, souvent absent.
  final String title;
  final Channel video;

  /// « S1 E3 ».
  String get code => 'S$season E$number';

  /// « S1 E3 · Le retour ».
  String get label => title.isEmpty ? code : '$code · $title';

  @override
  int compareTo(Episode other) => season == other.season
      ? number.compareTo(other.number)
      : season.compareTo(other.season);
}

/// Une catégorie de la playlist.
class Shelf {
  Shelf(this.name);

  final String name;
  final items = <LibraryItem>[];
}

/// Les vidéos des playlists, rangées par catégorie dans l'ordre du fichier.
class VideoLibrary {
  VideoLibrary(this.videos) {
    final shelves = <String, Shelf>{};
    final shows = <String, List<Episode>>{};
    void place(Iterable<String> names, LibraryItem item) {
      for (final name in names) {
        shelves.putIfAbsent(normalize(name), () => Shelf(name)).items.add(item);
      }
    }

    for (final video in videos) {
      final categories = video.categories.map(categoryLabel).toSet();
      if (parseEpisode(video.name) case (:final show, :final episode)?) {
        final key = normalize(show);
        final parsed = Episode(
          episode.season,
          episode.number,
          episode.title,
          video,
        );
        if (shows[key] case final episodes?) {
          episodes.add(parsed);
        } else {
          final item = _shows[key] = Show(show, shows[key] = [parsed]);
          place(categories.isEmpty ? const ['Séries'] : categories, item);
        }
        _episodes[video.key] = (item: _shows[key]!, episode: parsed);
      } else {
        place(
          categories.isEmpty ? const ['Autres vidéos'] : categories,
          SingleVideo(video),
        );
      }
    }
    for (final episodes in shows.values) {
      // Le tri de Dart ne garde pas l'ordre du fichier à égalité.
      final sorted = episodes.indexed.toList()
        ..sort((a, b) {
          final order = a.$2.compareTo(b.$2);
          return order != 0 ? order : a.$1.compareTo(b.$1);
        });
      episodes.setAll(0, [for (final (_, episode) in sorted) episode]);
    }
    this.shelves = shelves.values.toList();
  }

  final List<Channel> videos;

  /// Toutes les vidéos, chaque série n'apparaissant qu'une fois.
  List<LibraryItem> get all => itemsOf(videos);

  /// Nom à afficher pour une vidéo : celui de sa série, si elle en a une.
  String titleOf(Channel video) => showOf(video)?.name ?? video.name;

  /// Ce que contient le rayon [name], ou rien s'il a disparu.
  List<LibraryItem> shelfItems(String name) =>
      shelves.where((s) => s.name == name).firstOrNull?.items ?? const [];
  late final List<Shelf> shelves;
  final _shows = <String, Show>{};
  final _episodes = <String, ({Show item, Episode episode})>{};

  Show? showNamed(String name) => _shows[normalize(name)];
  Show? showOf(Channel video) => _episodes[video.key]?.item;
  Episode? episodeOf(Channel video) => _episodes[video.key]?.episode;

  /// L'épisode à enchaîner après [video].
  Episode? next(Channel video) => switch (_episodes[video.key]) {
    (:final item, :final episode) => item.after(episode),
    null => null,
  };

  late final _searchable = [
    for (final video in videos) (video, normalize(video.name)),
  ];

  /// Les vidéos et les séries qui correspondent à [query].
  List<LibraryItem> find(String query) {
    final words = searchWords(query);
    if (words.isEmpty) return const [];
    return itemsOf([
      for (final (video, name) in _searchable)
        if (words.every(name.contains)) video,
    ]);
  }

  /// Les séries d'abord, sans répéter chacun de leurs épisodes.
  List<LibraryItem> itemsOf(Iterable<Channel> videos) => {
    for (final video in videos)
      showOf(video)?.name ?? video.key: showOf(video) ?? SingleVideo(video),
  }.values.toList();
}

final _patterns = [
  // « S01E02 », « S1 E2 », « S01.EP02 ».
  RegExp(r'\bS(\d{1,2})[\s._-]*EP?[\s.]*(\d{1,4})\b', caseSensitive: false),
  // « Saison 1 Épisode 2 ».
  RegExp(
    r'\b(?:Saison|Season)\s*(\d{1,2})[\s,._-]*(?:É|E|é|e)pisode\s*(\d{1,4})\b',
    caseSensitive: false,
  ),
  // « 1x02 ». Pas « 1920x1080 ».
  RegExp(r'(?<!\d)(\d{1,2})x(\d{2,3})(?!\d)', caseSensitive: false),
];
final _edges = RegExp(r'^[\s\-–—:|.,_()\[\]]+|[\s\-–—:|.,_(\[]+$');

/// Série, saison et épisode annoncés par le titre d'une vidéo, ou `null`.
({String show, ({int season, int number, String title}) episode})? parseEpisode(
  String name,
) {
  for (final pattern in _patterns) {
    final match = pattern.firstMatch(name);
    if (match == null) continue;
    final show = name.substring(0, match.start).replaceAll(_edges, '');
    if (show.isEmpty) continue;
    return (
      show: show,
      episode: (
        season: int.parse(match.group(1)!),
        number: int.parse(match.group(2)!),
        title: name.substring(match.end).replaceAll(_edges, ''),
      ),
    );
  }
  return null;
}
