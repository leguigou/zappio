import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/updates.dart';
import '../../services/video_library.dart';
import '../../theme.dart';
import '../../widgets/brand.dart';
import '../../widgets/short_text.dart';
import '../tv_widgets.dart';
import 'tv_nav.dart';
import 'tv_rails.dart';

/// Accueil : ce que l'on regarde, et ce qui passe en ce moment.
class TvLivePage extends StatelessWidget {
  const TvLivePage({super.key, required this.nav});

  final TvNav nav;

  @override
  Widget build(BuildContext context) {
    final catalog = context.catalog, guide = context.guide;
    final availability = context.availability;
    final started = catalog.inProgress.take(maxRail).toList();
    final favorites = catalog.favoriteChannels();
    final airing = [
      for (final channel in availability.shown(guide.covered(catalog.channels)))
        if (guide.current(channel) != null) channel,
    ].take(maxRail).toList();
    // Tant que le guide n'est pas là, l'accueil ne doit pas rester vide.
    final others = airing.isEmpty
        ? availability.shown(catalog.channels).take(maxRail).toList()
        : const <Channel>[];
    return ListView(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tvMargin.left),
          child: const Row(
            spacing: 24,
            children: [
              ZappioLogo(),
              Expanded(child: _Update()),
            ],
          ),
        ),
        if (started.isNotEmpty) _buildStarted(context, started),
        for (final (title, channels) in [
          ('Récentes', catalog.recents),
          ('Mes favoris', favorites),
          ('En ce moment', airing),
          ('Chaînes', others),
        ])
          if (channels.isNotEmpty) TvChannelRail(title, channels, nav: nav),
      ],
    );
  }

  Widget _buildStarted(BuildContext context, List<Channel> started) {
    final poster = context.catalog.usesPosters(started.map(SingleVideo.new));
    return TvRail(
      title: 'Reprendre',
      height: TvVideoCard.heightOf(poster: poster),
      keys: [for (final video in started) video.key],
      itemBuilder: (index) => TvVideoCard(
        item: SingleVideo(started[index]),
        poster: poster,
        resume: true,
        onTap: () => nav.play(started[index]),
      ),
    );
  }
}

/// Nouvelle version, à droite du logo : un appui sur OK l'installe.
class _Update extends StatelessWidget {
  const _Update();

  @override
  Widget build(BuildContext context) {
    final updates = context.updates;
    if (!updates.shouldOffer) return const SizedBox.shrink();
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      spacing: 16,
      children: [
        if (updates.error case final error?)
          Flexible(
            child: ShortText(
              error,
              maxLines: 2,
              style: const TextStyle(color: ZColors.muted),
            ),
          ),
        TvPill(
          icon: Icons.system_update,
          text: updates.status == UpdateStatus.downloading
              ? updates.progressLabel
              : 'Installer Zappio ${updates.update!.name}',
          selected: true,
          onTap: updates.install,
        ),
      ],
    );
  }
}
