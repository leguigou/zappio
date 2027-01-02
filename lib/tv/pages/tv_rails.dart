import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/labels.dart';
import '../../services/catalog/video_library.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';

/// Au-delà, une rangée est trop longue à parcourir.
const maxRail = 30;

/// Rangée de chaînes, que haut et bas parcourent ensuite dans le lecteur.
class TvChannelRail extends StatelessWidget {
  const TvChannelRail(
    this.title,
    this.channels, {
    super.key,
    required this.nav,
  });

  final String title;
  final List<Channel> channels;
  final TvNav nav;

  @override
  Widget build(BuildContext context) => TvRail(
    title: title,
    height: TvChannelCard.height,
    keys: [for (final channel in channels) channel.key],
    itemBuilder: (index) => TvChannelCard(
      channel: channels[index],
      onTap: () => nav.play(channels[index], list: channels),
    ),
  );
}

/// Rangée de vidéos, qui s'ouvrent sur leur fiche. [onSeeAll] ajoute de quoi
/// voir celles qui n'y tiennent pas.
class TvVideoRail extends StatelessWidget {
  const TvVideoRail(
    this.title,
    this.items, {
    super.key,
    required this.nav,
    this.onSeeAll,
    this.autofocus = false,
  });

  final String title;
  final List<LibraryItem> items;
  final TvNav nav;
  final VoidCallback? onSeeAll;

  /// La première vignette est choisie d'emblée.
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final poster = context.catalog.usesPosters(items);
    final shown = items.take(maxRail).toList();
    final seeAll = items.length > shown.length ? onSeeAll : null;
    return TvRail(
      title: title,
      height: TvVideoCard.heightOf(poster: poster),
      keys: [
        for (final item in shown) itemKey(item),
        if (seeAll != null) 'tout voir',
      ],
      itemBuilder: (index) => index == shown.length
          ? Center(
              child: TvPill(
                icon: Icons.grid_view,
                text: 'Tout voir (${thousands(items.length)})',
                onTap: seeAll!,
              ),
            )
          : TvVideoCard(
              item: shown[index],
              poster: poster,
              autofocus: autofocus && index == 0,
              onTap: () => nav.openItem(shown[index]),
            ),
    );
  }
}

/// Repère stable d'une vignette. Voir [TvRail.keys].
String itemKey(LibraryItem item) => switch (item) {
  SingleVideo(:final video) => video.key,
  Show(:final name) => 'série $name',
};

/// Grille qui remplit la page, dont les éléments agrandis ne dépassent pas.
class TvGrid extends StatelessWidget {
  const TvGrid({
    super.key,
    required this.width,
    required this.height,
    required this.count,
    required this.itemBuilder,
  });

  /// Taille d'une vignette.
  final double width;
  final double height;
  final int count;
  final Widget Function(int index) itemBuilder;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: GridView.builder(
      padding: tvMargin.copyWith(top: 12),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: width + 16,
        mainAxisExtent: height,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
      ),
      itemCount: count,
      itemBuilder: (_, index) => itemBuilder(index),
    ),
  );
}
