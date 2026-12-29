import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/device.dart';
import '../services/device_link.dart';
import '../services/guide.dart';
import '../services/picture_in_picture.dart';
import '../services/player_session.dart';
import '../services/playlist_repository.dart';
import '../services/session_factory.dart';
import '../services/updates.dart';
import '../services/video_library.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/link_scope.dart';
import 'connect_tv.dart';
import 'diagnostic_sheet.dart';
import 'explore_tab.dart';
import 'favorites_tab.dart';
import 'live_tab.dart';
import 'player_panel.dart';
import 'playlist_actions.dart';
import 'programme_tab.dart';
import 'recents_page.dart';
import 'search_page.dart';
import 'videos_tab.dart';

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
  const Shell({
    super.key,
    required this.catalog,
    required this.guide,
    required this.updates,
    required this.availability,
  });

  final Catalog catalog;
  final Guide guide;
  final Updates updates;
  final Availability availability;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  late final _session = newSession(
    catalog: _catalog,
    availability: widget.availability,
    pauses: _pauses,
  );

  /// Dossier temporaire de l'application, où vont les directs en pause.
  final _pauses = Directory('${Directory.systemTemp.path}/zappio-pauses');
  late final PictureInPicture _pip;
  late final AppLifecycleListener _lifecycle;
  final _videos = GlobalKey<NavigatorState>();
  _Tab _tab = _Tab.live;

  /// La liste des chaînes récentes remplace l'accueil.
  bool _showsRecents = false;

  /// La recherche est ouverte par-dessus l'onglet.
  bool _searching = false;
  final _found = GlobalKey<NavigatorState>();

  Catalog get _catalog => widget.catalog;
  late final PhoneLink? _link;
  VoidCallback? _stopLinks;

  @override
  void initState() {
    super.initState();
    _link = LinkScope.of(context)?.phone;
    // Reste d'une fermeture brutale pendant une pause.
    _pauses.delete(recursive: true).ignore();
    _pip = PictureInPicture(
      _session,
      // Un panneau ouvert masquerait la vidéo dans la petite fenêtre.
      onEnter: () => Navigator.of(context).popUntil((r) => r.isFirst),
    );
    _catalog.addListener(_applyDebug);
    _catalog.addListener(_startGuide);
    // L'application peut rester ouverte plusieurs jours.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _catalog.refreshIfOld().ignore();
        _link?.start();
      },
      onHide: () => _link?.pause(),
    );
    // Sans réseau, on cherchera au prochain lancement.
    widget.updates.check().ignore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      runLoading(context, _loadPlaylist);
      _stopLinks = listenLinks(_openLink);
    });
  }

  /// La dernière playlist utilisée, ou celle par défaut au premier lancement.
  Future<void> _loadPlaylist() async {
    await _catalog.restore();
    if (mounted) _link?.start();
    if (_catalog.playlist == null) await _catalog.importUrl(defaultPlaylist);
    _catalog.refreshIfOld().ignore();
  }

  /// Le QR code d'une télé vient d'être scanné.
  void _openLink(Uri uri) {
    final invite = parseInvite(uri);
    final link = _link;
    if (invite == null || link == null || !mounted) return;
    connectTv(context, link, invite).ignore();
  }

  void _applyDebug() => _session.debug = _catalog.debug;

  /// Inutile de télécharger le guide avant d'avoir des chaînes.
  void _startGuide() {
    if (_catalog.playlist == null) return;
    widget.guide
      ..follow(_catalog.channels)
      ..start();
  }

  @override
  void dispose() {
    _stopLinks?.call();
    _link?.stop();
    _catalog
      ..removeListener(_startGuide)
      ..removeListener(_applyDebug);
    widget.guide.stop();
    _lifecycle.dispose();
    _pip.dispose();
    _session.dispose();
    super.dispose();
  }

  void _goTo(_Tab tab) {
    _session.setMode(PlayerMode.mini);
    setState(() {
      _tab = tab;
      _showsRecents = _searching = false;
    });
  }

  void _play(Channel channel, {bool fromStart = false}) {
    FocusManager.instance.primaryFocus?.unfocus();
    _session.open(channel, fromStart: fromStart);
  }

  void _showVideos(PlaylistSource source) {
    _goTo(_Tab.videos);
    VideosTab.showVideos(
      _videos.currentState!,
      _catalog,
      _play,
      title: source.label,
      videos: () => _catalog.videosOf(source),
    );
  }

  void _openVideo(LibraryItem item) {
    _goTo(_Tab.videos);
    final navigator = _videos.currentState!..popUntil((route) => route.isFirst);
    VideosTab.openItem(navigator.context, _catalog, _play, item);
  }

  /// La recherche, unique, passe devant le lecteur s'il est ouvert.
  void _openSearch() {
    _session.setMode(PlayerMode.mini);
    setState(() => _searching = true);
  }

  void _closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searching = false);
  }

  /// Retour : plein écran, puis page de lecture, puis accueil, puis sortie.
  void _back() {
    if (_session.mode == PlayerMode.fullscreen) {
      _session.setMode(PlayerMode.expanded);
    } else if (_session.mode == PlayerMode.expanded) {
      _session.setMode(PlayerMode.mini);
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
    listenable: Listenable.merge([_catalog, _session]),
    builder: (context, _) {
      if (_catalog.playlist == null) return _Welcome(catalog: _catalog);
      final current = _session.channel;
      // Sans vidéo, l'onglet n'aurait rien à montrer.
      final tabs = [
        for (final tab in _Tab.values)
          if (tab != _Tab.videos || _catalog.library.videos.isNotEmpty) tab,
      ];
      if (!tabs.contains(_tab)) _tab = _Tab.live;
      final fullscreen =
          _session.mode == PlayerMode.fullscreen || _session.inPictureInPicture;
      final showsMini = current != null && _session.mode == PlayerMode.mini;
      return PopScope(
        canPop:
            _session.mode == PlayerMode.mini &&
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
                              catalog: _catalog,
                              current: current,
                              onPlay: _play,
                              onBack: _back,
                            )
                          else
                            LiveTab(
                              catalog: _catalog,
                              updates: widget.updates,
                              onPlay: _play,
                              onExplore: () => _goTo(
                                _catalog.channels.isEmpty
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
                            ProgrammeTab(catalog: _catalog, onPlay: _play)
                          else
                            const SizedBox.shrink(),
                          ExploreTab(
                            catalog: _catalog,
                            current: current,
                            onPlay: _play,
                          ),
                          if (tabs.contains(_Tab.videos))
                            VideosTab(
                              catalog: _catalog,
                              navigator: _videos,
                              onPlay: _play,
                              onSearch: _openSearch,
                            )
                          else
                            const SizedBox.shrink(),
                          FavoritesTab(
                            catalog: _catalog,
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
                        catalog: _catalog,
                        onPlay: _play,
                        onShowChannels: (query) {
                          _catalog
                            ..clearFilters()
                            ..search(query);
                          _goTo(_Tab.channels);
                        },
                        onClose: _closeSearch,
                      ),
                  ],
                ),
              ),
              if (_catalog.loading)
                const SafeArea(child: LinearProgressIndicator(minHeight: 3)),
              if (current != null)
                PlayerPanel(
                  session: _session,
                  catalog: _catalog,
                  onSearch: _openSearch,
                  onPictureInPicture: _pip.enter,
                  onDiagnostic: () => showDiagnostic(
                    context,
                    _session,
                    widget.updates.installedName,
                  ),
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
  const _Welcome({required this.catalog});

  final Catalog catalog;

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
                if (catalog.loading) ...[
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
                    onPressed: () => importFromUrl(context, catalog),
                    icon: const Icon(Icons.link),
                    label: const Text('Importer une adresse'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => importFromFile(context, catalog),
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
