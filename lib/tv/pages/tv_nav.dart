import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../services/catalog/catalog.dart';
import '../../services/catalog/video_library.dart';
import 'tv_item_page.dart';
import 'tv_shelf_page.dart';

/// Ce qu'une page de la télé peut demander à `TvShell`.
abstract interface class TvNav {
  /// Lance [channel]. [list] sert à changer de chaîne avec haut et bas.
  void play(Channel channel, {List<Channel> list, bool fromStart});

  /// Ouvre une page par-dessus la page en cours.
  void open(WidgetBuilder page);
}

extension OpenVideos on TvNav {
  /// La fiche d'une vidéo ou d'une série.
  void openItem(LibraryItem item) =>
      open((_) => TvItemPage(nav: this, item: item));

  /// Toutes les vidéos que donne [items], relu quand le catalogue change.
  void openVideos(
    String title,
    List<LibraryItem> Function(Catalog catalog) items,
  ) => open((_) => TvShelfPage(nav: this, title: title, items: items));
}
