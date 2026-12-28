import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/device.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/search.dart';
import '../services/updates.dart';
import '../services/video_library.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/programme_widgets.dart';
import '../widgets/video_widgets.dart';
import 'tv_widgets.dart';

/// Lance [channel]. [list] sert à changer de chaîne avec haut et bas.
typedef TvPlay = void Function(
  Channel channel, {
  List<Channel> list,
  bool fromStart,
});

/// Ouvre une page par-dessus la page en cours.
typedef TvOpen = void Function(WidgetBuilder page);

/// Au-delà, une rangée est trop longue à parcourir.
const _maxRail = 30;

/// Accueil : ce que l'on regarde, et ce qui passe en ce moment.
class TvLivePage extends StatelessWidget {
  const TvLivePage({
    super.key,
    required this.catalog,
    required this.updates,
    required this.onPlay,
  });

  final Catalog catalog;
  final Updates updates;
  final TvPlay onPlay;

  @override
  Widget build(BuildContext context) {
    final guide = GuideScope.of(context);
    final started = catalog.inProgress.take(_maxRail).toList();
    final startedPosters = catalog.usesPosters(started.map(SingleVideo.new));
    final favorites = catalog.favoriteChannels();
    final airing = [
      for (final channel in AvailabilityScope.of(
        context,
      ).shown(guide.covered(catalog.channels)))
        if (guide.current(channel) != null) channel,
    ].take(_maxRail).toList();
    // Tant que le guide n'est pas là, l'accueil ne doit pas rester vide.
    final others = airing.isEmpty
        ? AvailabilityScope.of(context)
              .shown(catalog.channels)
              .take(_maxRail)
              .toList()
        : const <Channel>[];
    Widget rail(String title, List<Channel> channels) => TvRail(
      title: title,
      height: TvChannelCard.height,
      keys: [for (final channel in channels) channel.key],
      itemBuilder: (index) => TvChannelCard(
        channel: channels[index],
        onTap: () => onPlay(channels[index], list: channels),
      ),
    );
    return ListView(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tvMargin.left),
          child: Row(
            spacing: 24,
            children: [
              const ZappioLogo(),
              Expanded(child: _TvUpdate(updates: updates)),
            ],
          ),
        ),
        if (started.isNotEmpty)
          TvRail(
            title: 'Reprendre',
            height: TvVideoCard.heightOf(poster: startedPosters),
            keys: [for (final video in started) video.key],
            itemBuilder: (index) => TvVideoCard(
              item: SingleVideo(started[index]),
              catalog: catalog,
              poster: startedPosters,
              resume: true,
              onTap: () => onPlay(started[index]),
            ),
          ),
        if (catalog.recents.isNotEmpty) rail('Récentes', catalog.recents),
        if (favorites.isNotEmpty) rail('Mes favoris', favorites),
        if (airing.isNotEmpty) rail('En ce moment', airing),
        if (others.isNotEmpty) rail('Chaînes', others),
      ],
    );
  }
}

/// Nouvelle version, à droite du logo : un appui sur OK l'installe.
class _TvUpdate extends StatelessWidget {
  const _TvUpdate({required this.updates});

  final Updates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      if (!updates.shouldOffer) return const SizedBox.shrink();
      final downloading = updates.status == UpdateStatus.downloading;
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: 16,
        children: [
          if (updates.error case final error?)
            Flexible(
              child: Text(
                error,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ZColors.muted),
              ),
            ),
          TvPill(
            icon: Icons.system_update,
            text: downloading
                ? 'Téléchargement : ${(updates.progress * 100).round()} %'
                : 'Installer Zappio ${updates.update!.name}',
            selected: true,
            onTap: updates.install,
          ),
        ],
      );
    },
  );
}

/// Toutes les chaînes, avec recherche et filtres.
class TvChannelsPage extends StatelessWidget {
  const TvChannelsPage({
    super.key,
    required this.catalog,
    required this.onPlay,
  });

  final Catalog catalog;
  final TvPlay onPlay;

  Future<void> _pick(
    BuildContext context, {
    required String title,
    required String all,
    required List<Facet> facets,
    required String? selected,
    required ValueChanged<String?> onSelect,
    String Function(String value)? leading,
  }) async {
    final choice = await tvPick<String>(
      context,
      title: title,
      selected: selected ?? '',
      choices: [
        ('', all),
        for (final facet in facets)
          (
            facet.value,
            [
              ?leading?.call(facet.value),
              facet.label,
              '(${thousands(facet.count)})',
            ].join(' '),
          ),
      ],
    );
    if (choice != null) onSelect(choice.isEmpty ? null : choice);
  }

  Future<void> _search() async {
    final query = await askOnTv(
      title: 'Rechercher une chaîne',
      action: 'Rechercher',
      initial: catalog.query,
    );
    if (query != null) catalog.search(query);
  }

  @override
  Widget build(BuildContext context) {
    final channels = AvailabilityScope.of(context).shown(catalog.visible);
    final country = catalog.country, category = catalog.category;
    final origin = catalog.origin;
    // La France d'abord, la plupart du temps.
    final countries = [
      ...catalog.countries.where((c) => c.value == 'fr'),
      ...catalog.countries.where((c) => c.value != 'fr'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: tvMargin.copyWith(bottom: 12),
          child: Row(
            children: [
              const Expanded(child: TvTitle('Chaînes')),
              Text(
                '${thousands(channels.length)} '
                'chaîne${channels.length > 1 ? 's' : ''}',
                style: const TextStyle(fontSize: 16, color: ZColors.muted),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: EdgeInsets.symmetric(horizontal: tvMargin.left),
          child: Row(
            spacing: 14,
            children: [
              TvPill(
                icon: Icons.search,
                text: catalog.query.isEmpty ? 'Rechercher' : catalog.query,
                selected: catalog.query.isNotEmpty,
                autofocus: true,
                onTap: _search,
              ),
              if (catalog.origins.length > 1)
                TvPill(
                  text: origin?.label ?? 'Source',
                  selected: origin != null,
                  onTap: () => _pick(
                    context,
                    title: 'Source',
                    all: 'Toutes les sources',
                    facets: catalog.origins,
                    selected: origin == null ? null : '${origin.id}',
                    onSelect: catalog.selectOrigin,
                  ),
                ),
              if (countries.isNotEmpty)
                TvPill(
                  text: country == null
                      ? 'Pays'
                      : '${countryFlag(country)} ${countryLabel(country)}',
                  selected: country != null,
                  onTap: () => _pick(
                    context,
                    title: 'Pays',
                    all: 'Tous les pays',
                    facets: countries,
                    selected: country,
                    onSelect: catalog.selectCountry,
                    leading: countryFlag,
                  ),
                ),
              if (catalog.categories.isNotEmpty)
                TvPill(
                  text: category == null
                      ? 'Catégorie'
                      : categoryLabel(category),
                  selected: category != null,
                  onTap: () => _pick(
                    context,
                    title: 'Catégorie',
                    all: 'Toutes les catégories',
                    facets: catalog.categories,
                    selected: category,
                    onSelect: catalog.selectCategory,
                  ),
                ),
              if (catalog.hasFilters)
                TvPill(
                  icon: Icons.close,
                  text: 'Effacer',
                  onTap: catalog.clearFilters,
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: channels.isEmpty
              ? const EmptyState(
                  icon: Icons.search_off,
                  message: 'Aucune chaîne ne correspond.',
                )
              : ClipRect(
                  child: GridView.builder(
                    // Nouvelle liste : on repart du haut.
                    key: ValueKey(catalog.selection),
                    padding: EdgeInsets.fromLTRB(
                      tvMargin.left,
                      12,
                      tvMargin.right,
                      tvMargin.bottom,
                    ),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: TvChannelCard.width + 16,
                          mainAxisExtent: TvChannelCard.height,
                          mainAxisSpacing: 16,
                          crossAxisSpacing: 16,
                        ),
                    itemCount: channels.length,
                    itemBuilder: (_, index) => TvChannelCard(
                      key: ValueKey(channels[index].key),
                      channel: channels[index],
                      onTap: () => onPlay(channels[index], list: channels),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Recherche dans les chaînes, les vidéos et le guide TV à la fois.
class TvSearchPage extends StatefulWidget {
  const TvSearchPage({
    super.key,
    required this.catalog,
    required this.onPlay,
    required this.onOpen,
  });

  final Catalog catalog;
  final TvPlay onPlay;
  final TvOpen onOpen;

  @override
  State<TvSearchPage> createState() => _TvSearchPageState();
}

class _TvSearchPageState extends State<TvSearchPage> {
  String _query = '';

  Future<void> _ask() async {
    final query = await askOnTv(
      title: 'Chaîne, film, émission…',
      action: 'Rechercher',
      initial: _query,
    );
    if (query != null && mounted) setState(() => _query = query);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    final results = SearchResults.of(
      _query,
      catalog: catalog,
      guide: GuideScope.of(context),
      availability: AvailabilityScope.of(context),
    );
    final channels = results.channels.take(_maxRail).toList();
    final videos = results.videos.take(_maxRail).toList();
    final broadcasts = results.broadcasts;
    final poster = catalog.usesPosters(videos);
    return ListView(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tvMargin.left),
          child: Row(
            spacing: 24,
            children: [
              const TvTitle('Recherche'),
              TvPill(
                icon: Icons.search,
                text: _query.isEmpty ? 'Chaîne, film, émission…' : _query,
                selected: _query.isNotEmpty,
                autofocus: true,
                onTap: _ask,
              ),
            ],
          ),
        ),
        if (results.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: EmptyState(
              icon: _query.isEmpty ? Icons.search : Icons.search_off,
              message: _query.isEmpty
                  ? 'Appuyez sur OK pour écrire votre recherche.'
                  : _query.length < 2
                  ? 'Écrivez au moins deux lettres.'
                  : 'Rien ne correspond à « $_query ».',
            ),
          ),
        if (channels.isNotEmpty)
          TvRail(
            title: 'Chaînes',
            height: TvChannelCard.height,
            keys: [for (final channel in channels) channel.key],
            itemBuilder: (index) => TvChannelCard(
              channel: channels[index],
              onTap: () => widget.onPlay(channels[index], list: channels),
            ),
          ),
        if (videos.isNotEmpty)
          TvRail(
            title: 'Vidéos',
            height: TvVideoCard.heightOf(poster: poster),
            keys: [for (final item in videos) _keyOf(item)],
            itemBuilder: (index) => TvVideoCard(
              item: videos[index],
              catalog: catalog,
              poster: poster,
              onTap: () => _openItem(
                videos[index],
                catalog: catalog,
                onPlay: widget.onPlay,
                onOpen: widget.onOpen,
              ),
            ),
          ),
        if (broadcasts.isNotEmpty)
          TvRail(
            title: 'À la télé',
            height: 124,
            keys: [
              for (final (:channel, :programme) in broadcasts)
                '${channel.key} ${programme.start}',
            ],
            itemBuilder: (index) => _TvBroadcastCard(
              broadcast: broadcasts[index],
              onWatch: () => widget.onPlay(
                broadcasts[index].channel,
                list: {
                  for (final (:channel, programme: _) in broadcasts)
                    channel.key: channel,
                }.values.toList(),
              ),
            ),
          ),
      ],
    );
  }
}

class _TvBroadcastCard extends StatelessWidget {
  const _TvBroadcastCard({required this.broadcast, required this.onWatch});

  final Broadcast broadcast;
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context) {
    final (:channel, :programme) = broadcast;
    final now = GuideScope.of(context).now();
    return SizedBox(
      width: 300,
      child: TvButton(
        onTap: () =>
            showProgramme(context, channel, programme, onWatch: onWatch),
        builder: (_, focused) => Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: focused ? ZColors.surfaceHigh : ZColors.surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  [programme.title, ?programme.subtitle].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                channel.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
              Text(
                broadcastTime(programme, now),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  color: programme.start.isAfter(now)
                      ? ZColors.muted
                      : ZColors.lime,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// La fiche d'une vidéo ou d'une série.
void _openItem(
  LibraryItem item, {
  required Catalog catalog,
  required TvPlay onPlay,
  required TvOpen onOpen,
}) => onOpen((_) => TvItemPage(item: item, catalog: catalog, onPlay: onPlay));

class TvVideosPage extends StatelessWidget {
  const TvVideosPage({
    super.key,
    required this.catalog,
    required this.onPlay,
    required this.onOpen,
  });

  final Catalog catalog;
  final TvPlay onPlay;
  final TvOpen onOpen;

  @override
  Widget build(BuildContext context) {
    final favorites = catalog.library.itemsOf(catalog.favoriteVideos);
    final rails = [
      if (favorites.isNotEmpty) ('Mes favoris', favorites),
      for (final shelf in catalog.library.shelves) (shelf.name, shelf.items),
    ];
    return ListView.builder(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      itemCount: rails.length + 1,
      // La rangée des favoris peut apparaître : les autres gardent la leur, et
      // la vignette choisie.
      findChildIndexCallback: (key) {
        final index = rails.indexWhere((rail) => ValueKey(rail.$1) == key);
        return index < 0 ? null : index + 1;
      },
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: EdgeInsets.only(left: tvMargin.left),
            child: Row(
              spacing: 24,
              children: [
                const TvTitle('Vidéos'),
                if (catalog.library.shelves.length > 1)
                  TvPill(
                    icon: Icons.grid_view,
                    text: 'Tout voir',
                    onTap: () => onOpen(
                      (_) => TvShelfPage(
                        title: 'Toutes les vidéos',
                        items: () =>
                            catalog.library.itemsOf(catalog.library.videos),
                        catalog: catalog,
                        onPlay: onPlay,
                        onOpen: onOpen,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }
        final (name, all) = rails[index - 1];
        final favorite = favorites.isNotEmpty && index == 1;
        final poster = catalog.usesPosters(all);
        final items = all.take(_maxRail).toList();
        final more = all.length > items.length;
        return TvRail(
          key: ValueKey(name),
          title: name,
          height: TvVideoCard.heightOf(poster: poster),
          keys: [for (final item in items) _keyOf(item), if (more) 'tout voir'],
          itemBuilder: (i) => i == items.length
              ? Center(
                  child: TvPill(
                    icon: Icons.grid_view,
                    text: 'Tout voir (${thousands(all.length)})',
                    onTap: () => onOpen(
                      (_) => TvShelfPage(
                        title: name,
                        items: () => favorite
                            ? catalog.library.itemsOf(catalog.favoriteVideos)
                            : catalog.library.shelves
                                      .where((shelf) => shelf.name == name)
                                      .firstOrNull
                                      ?.items ??
                                  const [],
                        catalog: catalog,
                        onPlay: onPlay,
                        onOpen: onOpen,
                      ),
                    ),
                  ),
                )
              : TvVideoCard(
                  item: items[i],
                  catalog: catalog,
                  poster: poster,
                  autofocus: index == 1 && i == 0,
                  onTap: () => _openItem(
                    items[i],
                    catalog: catalog,
                    onPlay: onPlay,
                    onOpen: onOpen,
                  ),
                ),
        );
      },
    );
  }
}

String _keyOf(LibraryItem item) => switch (item) {
  SingleVideo(:final video) => video.key,
  Show(:final name) => 'série $name',
};

/// Toutes les vidéos d'un rayon, des favoris ou d'une source.
class TvShelfPage extends StatelessWidget {
  const TvShelfPage({
    super.key,
    required this.title,
    required this.items,
    required this.catalog,
    required this.onPlay,
    required this.onOpen,
  });

  final String title;

  /// Relu à chaque affichage, pour suivre le catalogue.
  final List<LibraryItem> Function() items;
  final Catalog catalog;
  final TvPlay onPlay;
  final TvOpen onOpen;

  @override
  Widget build(BuildContext context) {
    final items = this.items();
    final poster = catalog.usesPosters(items);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: tvMargin.copyWith(bottom: 4), child: TvTitle(title)),
        Expanded(
          child: ClipRect(
            child: GridView.builder(
              padding: EdgeInsets.fromLTRB(
                tvMargin.left,
                12,
                tvMargin.right,
                tvMargin.bottom,
              ),
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: TvVideoCard.widthOf(poster: poster) + 16,
                mainAxisExtent: TvVideoCard.heightOf(poster: poster),
                mainAxisSpacing: 16,
                crossAxisSpacing: 16,
              ),
              itemCount: items.length,
              itemBuilder: (_, index) => TvVideoCard(
                key: ValueKey(_keyOf(items[index])),
                item: items[index],
                catalog: catalog,
                poster: poster,
                autofocus: index == 0,
                onTap: () => _openItem(
                  items[index],
                  catalog: catalog,
                  onPlay: onPlay,
                  onOpen: onOpen,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Fiche : l'image à gauche, le titre et les commandes à droite.
class TvItemPage extends StatefulWidget {
  const TvItemPage({
    super.key,
    required this.item,
    required this.catalog,
    required this.onPlay,
  });

  final LibraryItem item;
  final Catalog catalog;
  final TvPlay onPlay;

  @override
  State<TvItemPage> createState() => _TvItemPageState();
}

class _TvItemPageState extends State<TvItemPage> {
  int? _season;

  Catalog get _catalog => widget.catalog;

  @override
  Widget build(BuildContext context) {
    final item = switch (widget.item) {
      Show(:final name) => _catalog.library.showNamed(name) ?? widget.item,
      final single => single,
    };
    final poster = _catalog.isPoster(item);
    final width = poster ? 250.0 : 340.0;
    return Padding(
      padding: tvMargin.copyWith(bottom: 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 36,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              width: width,
              height: poster ? width * 1.5 : width * 9 / 16,
              child: VideoImage(
                url: item.image,
                name: item.name,
                catalog: _catalog,
                size: poster ? width * 1.5 : width,
              ),
            ),
          ),
          Expanded(
            child: switch (item) {
              SingleVideo(:final video) => _buildVideo(video),
              Show() => _buildShow(item),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(String name, String detail) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(
        name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 36,
          height: 1.15,
          fontWeight: FontWeight.w800,
        ),
      ),
      Text(detail, style: const TextStyle(fontSize: 18, color: ZColors.muted)),
      const SizedBox(height: 8),
    ],
  );

  Widget _buildVideo(Channel video) {
    final position = _catalog.positionOf(video);
    final progress = _catalog.progressOf(video);
    final duration = _catalog.durationOf(video);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeader(
          video.name,
          [
            ...video.categories.map(categoryLabel),
            if (duration != null) videoLength(duration),
            if (position == null && _catalog.isWatched(video)) 'Déjà vue',
          ].join(' · '),
        ),
        if (progress != null) ...[
          SizedBox(width: 320, child: WatchedBar(progress)),
          const SizedBox(height: 8),
          Text(
            timeLeft(_catalog, video) ?? '',
            style: const TextStyle(fontSize: 16, color: ZColors.muted),
          ),
          const SizedBox(height: 16),
        ],
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            TvPill(
              icon: Icons.play_arrow,
              text: position == null ? 'Regarder' : 'Reprendre',
              selected: true,
              autofocus: true,
              onTap: () => widget.onPlay(video),
            ),
            if (position != null)
              TvPill(
                icon: Icons.replay,
                text: 'Depuis le début',
                onTap: () => widget.onPlay(video, fromStart: true),
              ),
            _buildFavorite(video),
          ],
        ),
      ],
    );
  }

  Widget _buildFavorite(Channel video) {
    final favorite = _catalog.isFavorite(video);
    return TvPill(
      icon: favorite ? Icons.favorite : Icons.favorite_border,
      text: favorite ? 'Retirer des favoris' : 'Favori',
      onTap: () => _catalog.toggleFavorite(video),
    );
  }

  Widget _buildShow(Show show) {
    final resume = _catalog.resumeOf(show);
    final seasons = show.seasons;
    final season = seasons.contains(_season) ? _season! : resume.season;
    final episodes = [
      for (final episode in show.episodes)
        if (episode.season == season) episode,
    ];
    final poster = _catalog.usesPosters([
      for (final episode in episodes) SingleVideo(episode.video),
    ]);
    return ListView(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
      children: [
        _buildHeader(
          show.name,
          '${seasons.length} saison${seasons.length > 1 ? 's' : ''} · '
          '${episodeCount(show.episodes.length)}',
        ),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            TvPill(
              icon: Icons.play_arrow,
              text:
                  '${_catalog.isStarted(show) ? 'Reprendre' : 'Regarder'} '
                  '${resume.code}',
              selected: true,
              autofocus: true,
              onTap: () => widget.onPlay(resume.video),
            ),
            _buildFavorite(show.episodes.first.video),
            if (seasons.length > 1)
              for (final value in seasons)
                TvPill(
                  text: 'Saison $value',
                  selected: value == season,
                  onTap: () => setState(() => _season = value),
                ),
          ],
        ),
        const SizedBox(height: 14),
        for (final episode in episodes)
          Padding(
            key: ValueKey(episode.video.key),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: TvButton(
              scale: 1.01,
              onTap: () => widget.onPlay(episode.video),
              // Seul l'aspect compte : c'est le bouton qui agit.
              builder: (_, focused) => IgnorePointer(
                child: ExcludeFocus(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: VideoRow(
                      video: episode.video,
                      catalog: _catalog,
                      poster: poster,
                      onTap: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
