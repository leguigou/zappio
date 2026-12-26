import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/video_library.dart';
import '../theme.dart';
import '../widgets/brand.dart';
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
  const TvLivePage({super.key, required this.catalog, required this.onPlay});

  final Catalog catalog;
  final TvPlay onPlay;

  @override
  Widget build(BuildContext context) {
    final guide = GuideScope.of(context);
    final started = catalog.inProgress.take(_maxRail).toList();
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
          padding: EdgeInsets.only(left: tvMargin.left),
          child: const ZappioLogo(),
        ),
        if (started.isNotEmpty)
          TvRail(
            title: 'Reprendre',
            height: TvVideoCard.heightOf(poster: false),
            keys: [for (final video in started) video.key],
            itemBuilder: (index) => TvVideoCard(
              item: SingleVideo(started[index]),
              catalog: catalog,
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

  Future<void> _search(BuildContext context) async {
    final query = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rechercher une chaîne'),
        content: TextFormField(
          initialValue: catalog.query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onFieldSubmitted: (text) => Navigator.pop(context, text),
        ),
      ),
    );
    if (query != null) catalog.search(query.trim());
  }

  @override
  Widget build(BuildContext context) {
    final channels = AvailabilityScope.of(context).shown(catalog.visible);
    final country = catalog.country, category = catalog.category;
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
                onTap: () => _search(context),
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
    final shelves = catalog.library.shelves;
    return ListView.builder(
      padding: EdgeInsets.symmetric(vertical: tvMargin.top),
      itemCount: shelves.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: EdgeInsets.only(left: tvMargin.left),
            child: const TvTitle('Vidéos'),
          );
        }
        final shelf = shelves[index - 1];
        final poster = catalog.usesPosters(shelf.items);
        final items = shelf.items.take(_maxRail).toList();
        final more = shelf.items.length > items.length;
        return TvRail(
          title: shelf.name,
          height: TvVideoCard.heightOf(poster: poster),
          keys: [for (final item in items) _keyOf(item), if (more) 'tout voir'],
          itemBuilder: (i) => i == items.length
              ? Center(
                  child: TvPill(
                    icon: Icons.grid_view,
                    text: 'Tout voir (${thousands(shelf.items.length)})',
                    onTap: () => onOpen(
                      (_) => TvShelfPage(
                        name: shelf.name,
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

/// Tout un rayon.
class TvShelfPage extends StatelessWidget {
  const TvShelfPage({
    super.key,
    required this.name,
    required this.catalog,
    required this.onPlay,
    required this.onOpen,
  });

  final String name;
  final Catalog catalog;
  final TvPlay onPlay;
  final TvOpen onOpen;

  @override
  Widget build(BuildContext context) {
    final items =
        catalog.library.shelves
            .where((shelf) => shelf.name == name)
            .firstOrNull
            ?.items ??
        const <LibraryItem>[];
    final poster = catalog.usesPosters(items);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: tvMargin.copyWith(bottom: 4), child: TvTitle(name)),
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
    final favorite = _catalog.isFavorite(video);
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
            TvPill(
              icon: favorite ? Icons.favorite : Icons.favorite_border,
              text: favorite ? 'Retirer des favoris' : 'Favori',
              onTap: () => _catalog.toggleFavorite(video),
            ),
          ],
        ),
      ],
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
      children: [
        _buildHeader(
          show.name,
          '${seasons.length} saison${seasons.length > 1 ? 's' : ''} · '
          '${show.episodes.length} '
          'épisode${show.episodes.length > 1 ? 's' : ''}',
        ),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            TvPill(
              icon: Icons.play_arrow,
              text: 'Regarder ${resume.code}',
              selected: true,
              autofocus: true,
              onTap: () => widget.onPlay(resume.video),
            ),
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
