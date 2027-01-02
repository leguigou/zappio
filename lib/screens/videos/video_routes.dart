import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../services/catalog/catalog.dart';
import '../../services/catalog/video_library.dart';
import '../../theme.dart';
import 'video_grid.dart';
import 'video_page.dart';

typedef PlayVideo = void Function(Channel video, {bool fromStart});

/// Ce que montre une page, relu à chaque changement du catalogue.
typedef PickItems = List<LibraryItem> Function(Catalog catalog);

Route<void> videoRoute(Widget page) => MaterialPageRoute(
  builder: (_) => Material(color: ZColors.background, child: page),
);

/// Ouvre la fiche d'une vidéo ou d'une série par-dessus la page en cours.
void openItem(BuildContext context, PlayVideo onPlay, LibraryItem item) =>
    Navigator.push(
      context,
      videoRoute(switch (item) {
        Show() => ShowPage(onPlay: onPlay, show: item),
        SingleVideo(:final video) => VideoPage(onPlay: onPlay, video: video),
      }),
    );

/// Ouvre une grille de vidéos par-dessus la page en cours.
void openVideos(
  BuildContext context,
  PlayVideo onPlay, {
  required String title,
  required PickItems items,
}) => Navigator.push(
  context,
  videoRoute(VideoGridPage(onPlay: onPlay, title: title, items: items)),
);

void openShelf(BuildContext context, PlayVideo onPlay, String name) =>
    openVideos(
      context,
      onPlay,
      title: name,
      items: (catalog) => catalog.library.shelfItems(name),
    );
