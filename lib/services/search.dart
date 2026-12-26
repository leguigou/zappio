import '../models/channel.dart';
import '../models/programme.dart';
import 'availability.dart';
import 'catalog.dart';
import 'guide.dart';
import 'video_library.dart';

/// Une émission et la chaîne où la regarder.
typedef Broadcast = ({Channel channel, Programme programme});

/// Tout ce qui correspond à une recherche.
class SearchResults {
  const SearchResults({
    this.channels = const [],
    this.videos = const [],
    this.broadcasts = const [],
  });

  factory SearchResults.of(
    String query, {
    required Catalog catalog,
    required Guide guide,
    required Availability availability,
  }) {
    // Une lettre seule ramènerait presque tout.
    if (query.trim().length < 2) return const SearchResults();
    return SearchResults(
      channels: availability.shown(catalog.find(query)),
      videos: catalog.library.find(query),
      broadcasts: guide.search(query, availability.shown(catalog.channels)),
    );
  }

  final List<Channel> channels;
  final List<LibraryItem> videos;

  /// En cours ou à venir, la plus proche en premier.
  final List<Broadcast> broadcasts;

  bool get isEmpty => channels.isEmpty && videos.isEmpty && broadcasts.isEmpty;
}
