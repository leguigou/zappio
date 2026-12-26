import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../models/programme.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/search.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/programme_widgets.dart';
import '../widgets/video_widgets.dart';
import 'videos_tab.dart';

/// Recherche dans les chaînes, les vidéos et le guide TV à la fois.
///
/// Elle a sa propre navigation : le retour depuis une fiche ramène aux
/// résultats.
class SearchLayer extends StatelessWidget {
  const SearchLayer({
    super.key,
    required this.navigator,
    required this.catalog,
    required this.onPlay,
    required this.onShowChannels,
    required this.onClose,
  });

  final GlobalKey<NavigatorState> navigator;
  final Catalog catalog;
  final PlayVideo onPlay;

  /// Toutes les chaînes trouvées, dans l'onglet Chaînes.
  final ValueChanged<String> onShowChannels;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) =>
      // Le bouton retour est géré par `Shell`.
      NotificationListener<NavigationNotification>(
        onNotification: (_) => true,
        child: Navigator(
          key: navigator,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => Material(
              color: ZColors.background,
              child: _SearchPage(
                catalog: catalog,
                onPlay: onPlay,
                onShowChannels: onShowChannels,
                onClose: onClose,
              ),
            ),
          ),
        ),
      );
}

class _SearchPage extends StatefulWidget {
  const _SearchPage({
    required this.catalog,
    required this.onPlay,
    required this.onShowChannels,
    required this.onClose,
  });

  final Catalog catalog;
  final PlayVideo onPlay;
  final ValueChanged<String> onShowChannels;
  final VoidCallback onClose;

  @override
  State<_SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<_SearchPage> {
  static const _delay = Duration(milliseconds: 200);
  static const _maxChannels = 4;
  static const _maxVideos = 20;

  final _text = TextEditingController();
  Timer? _timer;
  String _query = '';

  Catalog get _catalog => widget.catalog;

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _timer?.cancel();
    _timer = Timer(_delay, () => setState(() => _query = text.trim()));
  }

  void _clear() {
    _timer?.cancel();
    _text.clear();
    setState(() => _query = '');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 20, 8),
          child: Row(
            spacing: 4,
            children: [
              IconButton(
                tooltip: 'Retour',
                iconSize: 26,
                icon: const Icon(Icons.arrow_back),
                onPressed: widget.onClose,
              ),
              Expanded(
                child: TextField(
                  controller: _text,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _onChanged,
                  decoration: InputDecoration(
                    hintText: 'Chaîne, film, émission…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: ListenableBuilder(
                      listenable: _text,
                      builder: (_, _) => _text.text.isEmpty
                          ? const SizedBox.shrink()
                          : IconButton(
                              tooltip: 'Effacer',
                              icon: const Icon(Icons.clear),
                              onPressed: _clear,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: _catalog,
            builder: (context, _) => _buildResults(context),
          ),
        ),
      ],
    ),
  );

  Widget _buildResults(BuildContext context) {
    final results = SearchResults.of(
      _query,
      catalog: _catalog,
      guide: GuideScope.of(context),
      availability: AvailabilityScope.of(context),
    );
    if (results.isEmpty) {
      return _query.length < 2
          ? const EmptyState(
              icon: Icons.search,
              message:
                  'Cherchez dans vos chaînes, vos vidéos '
                  'et le programme à venir.',
            )
          : EmptyState(
              icon: Icons.search_off,
              message: 'Rien ne correspond à « $_query ».',
            );
    }
    final (:channels, :videos, :broadcasts) = (
      channels: results.channels,
      videos: results.videos,
      broadcasts: results.broadcasts,
    );
    final poster = _catalog.usesPosters(videos);
    return ListView(
      // Une nouvelle recherche repart du haut.
      key: ValueKey(_query),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (channels.isNotEmpty) ...[
          SectionTitle(
            'Chaînes',
            onSeeAll: channels.length > _maxChannels
                ? () => widget.onShowChannels(_query)
                : null,
          ),
          for (final channel in channels.take(_maxChannels))
            SizedBox(
              height: ChannelRow.height,
              child: ChannelRow(
                channel: channel,
                onTap: () => widget.onPlay(channel),
                trailing: FavoriteButton(
                  isFavorite: _catalog.isFavorite(channel),
                  onPressed: () => _catalog.toggleFavorite(channel),
                ),
              ),
            ),
        ],
        if (videos.isNotEmpty) ...[
          SectionTitle(
            'Vidéos',
            onSeeAll: videos.length > _maxVideos
                ? () => VideosTab.openItems(
                    context,
                    _catalog,
                    widget.onPlay,
                    title: '« $_query »',
                    items: () => _catalog.library.find(_query),
                  )
                : null,
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                for (final item in videos.take(_maxVideos))
                  VideoCard(
                    item: item,
                    catalog: _catalog,
                    width: poster ? 120 : 168,
                    poster: poster,
                    onTap: () => VideosTab.openItem(
                      context,
                      _catalog,
                      widget.onPlay,
                      item,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (broadcasts.isNotEmpty) ...[
          const SectionTitle('À la télé'),
          for (final (:channel, :programme) in broadcasts)
            BroadcastRow(
              channel: channel,
              programme: programme,
              onTap: () => showProgramme(
                context,
                channel,
                programme,
                onWatch: () => widget.onPlay(channel),
              ),
            ),
        ],
      ],
    );
  }
}

/// Une émission trouvée : son titre, sa chaîne et son horaire.
class BroadcastRow extends StatelessWidget {
  const BroadcastRow({
    super.key,
    required this.channel,
    required this.programme,
    required this.onTap,
  });

  final Channel channel;
  final Programme programme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final now = GuideScope.of(context).now();
    final airing = !programme.start.isAfter(now);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Row(
          spacing: 14,
          children: [
            SizedBox(
              width: 56,
              child: Center(child: ChannelLogo(channel: channel, width: 56)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    [programme.title, ?programme.subtitle].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    broadcastTime(programme, now),
                    style: TextStyle(
                      color: airing ? ZColors.lime : ZColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
