import 'package:material_ui/material_ui.dart';

import '../models/playlist_source.dart';
import '../app_host.dart';
import '../scope.dart';
import '../models/channel.dart';
import '../services/device.dart';
import '../services/sync/device_link.dart';
import '../services/player/picture_in_picture.dart';
import '../services/player/player_session.dart';
import '../services/catalog/video_library.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import 'settings/connect_tv.dart';
import 'player/diagnostic_sheet.dart';
import 'explore_tab.dart';
import 'favorites_tab.dart';
import 'live_tab.dart';
import 'player/player_panel.dart';
import 'settings/playlist_actions.dart';
import 'programme_tab.dart';
import 'recents_page.dart';
import 'search_page.dart';
import 'videos/video_routes.dart';
import 'videos/videos_tab.dart';

enum _Tab {
  live('Direct', Icons.live_tv),
  programme('Guide', Icons.calendar_month_outlined),
  channels('Chaînes', Icons.explore_outlined),
  videos('Vidéos', Icons.video_library_outlined),
  favorites('Favoris', Icons.favorite_border);

  const _Tab(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Ossature de l'application : onglets, navigation et lecteur par-dessus.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with AppHost {
  late final PictureInPicture _pip;
  final _videos = GlobalKey<NavigatorState>();
  _Tab _tab = _Tab.live;

  /// La liste des chaînes récentes remplace l'accueil.
  bool _showsRecents = false;

  /// La recherche est ouverte par-dessus l'onglet.
  bool _searching = false;
  final _found = GlobalKey<NavigatorState>();

  late final PhoneLink? _link;
  VoidCallback? _stopLinks;

  @override
  void initState() {
    super.initState();
    _link = context.read();
    _pip = PictureInPicture(
      session,
      // Un panneau ouvert masquerait la vidéo dans la petite fenêtre.
      onEnter: () => Navigator.of(context).popUntil((r) => r.isFirst),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _stopLinks = listenLinks(_openLink);
    });
  }

  @override
  void startLink() => _link?.start();

  @override
  void onHide() => _link?.pause();

  /// Le QR code d'une télé vient d'être scanné.
  void _openLink(Uri uri) {
    final invite = parseInvite(uri);
    final link = _link;
    if (invite == null || link == null || !mounted) return;
    connectTv(context, link, invite).ignore();
  }

  @override
  void dispose() {
    _stopLinks?.call();
    _link?.stop();
    _pip.dispose();
    super.dispose();
  }

  void _goTo(_Tab tab) {
    session.setMode(PlayerMode.mini);
    setState(() {
      _tab = tab;
      _showsRecents = _searching = false;
    });
  }

  void _play(Channel channel, {bool fromStart = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    session.open(channel, fromStart: fromStart);
  }

  /// L'onglet Vidéos, ramené à son accueil.
  BuildContext _showLibrary() {
    _goTo(_Tab.videos);
    return (_videos.currentState!..popUntil((r) => r.isFirst)).context;
  }

  void _showVideos(PlaylistSource source) => openVideos(
    _showLibrary(),
    _play,
    title: source.label,
    items: (catalog) => catalog.library.itemsOf(catalog.videosOf(source)),
  );

  void _openVideo(LibraryItem item) => openItem(_showLibrary(), _play, item);

  /// La recherche, unique, passe devant le lecteur s'il est ouvert.
  void _openSearch() {
    session.setMode(PlayerMode.mini);
    setState(() => _searching = true);
  }

  void _closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searching = false);
  }

  /// Retour : plein écran, puis page de lecture, puis accueil, puis sortie.
  void _back() {
    if (session.mode == PlayerMode.fullscreen) {
      session.setMode(PlayerMode.expanded);
    } else if (session.mode == PlayerMode.expanded) {
      session.setMode(PlayerMode.mini);
    } else if (_searching) {
      final found = _found.currentState!;
      found.canPop() ? found.pop() : _closeSearch();
    } else if (_tab == _Tab.videos &&
        (_videos.currentState?.canPop() ?? false)) {
      _videos.currentState!.pop();
    } else {
      _goTo(_Tab.live);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([catalog, session]),
    builder: (context, _) {
      if (catalog.playlist == null) return const _Welcome();
      final current = session.channel;
      // Sans vidéo, l'onglet n'aurait rien à montrer.
      final tabs = [
        for (final tab in _Tab.values)
          if (tab != _Tab.videos || catalog.library.videos.isNotEmpty) tab,
      ];
      if (!tabs.contains(_tab)) _tab = _Tab.live;
      final fullscreen =
          session.mode == PlayerMode.fullscreen || session.inPictureInPicture;
      final showsMini = current != null && session.mode == PlayerMode.mini;
      return PopScope(
        canPop:
            session.mode == PlayerMode.mini &&
            _tab == _Tab.live &&
            !_showsRecents &&
            !_searching,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Scaffold(
          body: Stack(
            children: [
              Padding(
                padding: EdgeInsets.only(
                  bottom: showsMini
                      ? PlayerPanel.miniHeight + PlayerPanel.miniMargin
                      : 0,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Garde en place l'onglet et ce qui y est ouvert.
                    Visibility(
                      visible: !_searching,
                      maintainState: true,
                      child: IndexedStack(
                        index: _tab.index,
                        children: [
                          if (_showsRecents)
                            RecentsPage(
                              current: current,
                              onPlay: _play,
                              onBack: _back,
                            )
                          else
                            LiveTab(
                              onPlay: _play,
                              onExplore: () => _goTo(
                                catalog.channels.isEmpty
                                    ? _Tab.videos
                                    : _Tab.channels,
                              ),
                              onSearch: _openSearch,
                              onShowVideos: _showVideos,
                              onShowRecents: () =>
                                  setState(() => _showsRecents = true),
                              onEditFavorites: () => _goTo(_Tab.favorites),
                            ),
                          // Recréé à chaque ouverture, pour revenir à maintenant.
                          if (_tab == _Tab.programme)
                            ProgrammeTab(onPlay: _play)
                          else
                            const SizedBox.shrink(),
                          ExploreTab(current: current, onPlay: _play),
                          if (tabs.contains(_Tab.videos))
                            VideosTab(
                              navigator: _videos,
                              onPlay: _play,
                              onSearch: _openSearch,
                            )
                          else
                            const SizedBox.shrink(),
                          FavoritesTab(
                            current: current,
                            onPlay: _play,
                            onOpen: _openVideo,
                          ),
                        ],
                      ),
                    ),
                    if (_searching)
                      SearchLayer(
                        navigator: _found,
                        onPlay: _play,
                        onShowChannels: (query) {
                          catalog
                            ..clearFilters()
                            ..search(query);
                          _goTo(_Tab.channels);
                        },
                        onClose: _closeSearch,
                      ),
                  ],
                ),
              ),
              if (catalog.loading)
                const SafeArea(child: LinearProgressIndicator(minHeight: 3)),
              if (current != null)
                PlayerPanel(
                  session: session,
                  onSearch: _openSearch,
                  onPictureInPicture: _pip.enter,
                  onDiagnostic: () =>
                      showDiagnostic(context, session, updates.installedName),
                ),
            ],
          ),
          bottomNavigationBar: fullscreen
              ? null
              : DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: const BoxDecoration(
                    border: Border(
                      top: BorderSide(color: ZColors.surfaceHigh, width: 0.8),
                    ),
                  ),
                  child: NavigationBar(
                    height: 68,
                    selectedIndex: tabs.indexOf(_tab),
                    onDestinationSelected: (i) => _goTo(tabs[i]),
                    destinations: [
                      for (final tab in tabs)
                        NavigationDestination(
                          icon: Icon(tab.icon),
                          label: tab.label,
                        ),
                    ],
                  ),
                ),
        ),
      );
    },
  );
}

/// Premier lancement : aucune playlist importée.
class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        const BrandGlow(),
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              children: [
                const ZappioMark(height: 72),
                const SizedBox(height: 20),
                const Text(
                  'Zappio',
                  style: TextStyle(fontSize: 40, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 32),
                if (context.catalog.loading) ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  const Text('Chargement des chaînes…'),
                ] else ...[
                  const Text(
                    'Importez une playlist M3U pour voir ses chaînes.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, color: ZColors.muted),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: () => importFromUrl(context),
                    icon: const Icon(Icons.link),
                    label: const Text('Importer une adresse'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => importFromFile(context),
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Importer un fichier'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
