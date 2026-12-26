import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/picture_check.dart';
import '../services/picture_in_picture.dart';
import '../services/player_session.dart';
import '../services/time_shift.dart';
import '../services/updates.dart';
import '../services/video_check.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import 'diagnostic_sheet.dart';
import 'explore_tab.dart';
import 'favorites_tab.dart';
import 'live_tab.dart';
import 'player_panel.dart';
import 'playlist_actions.dart';
import 'programme_tab.dart';
import 'recents_tab.dart';

enum _Tab { live, programme, explore, favorites, recents }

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
  late final _session = PlayerSession(
    onOpened: _catalog.addRecent,
    quality: _catalog.quality,
    onQualityChanged: _catalog.saveQuality,
    debug: _catalog.debug,
    findPicture: findPicture,
    onStarted: widget.availability.played,
    onFailed: widget.availability.failed,
    isRecorded: isRecorded,
    savedPosition: _catalog.positionOf,
    onPosition: _catalog.savePosition,
    newTimeShift: (source, height) =>
        TimeShift(source: source, height: height, directory: _pauses),
  );

  /// Dossier temporaire de l'application, où vont les directs en pause.
  final _pauses = Directory('${Directory.systemTemp.path}/zappio-pauses');
  late final PictureInPicture _pip;
  late final AppLifecycleListener _lifecycle;
  final _searchFocus = FocusNode();
  _Tab _tab = _Tab.live;

  Catalog get _catalog => widget.catalog;

  @override
  void initState() {
    super.initState();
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
      onResume: () => _catalog.refreshIfOld().ignore(),
    );
    // Sans réseau, on cherchera au prochain lancement.
    widget.updates.check().ignore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) runLoading(context, _loadPlaylist);
    });
  }

  /// La dernière playlist utilisée, ou celle par défaut au premier lancement.
  Future<void> _loadPlaylist() async {
    await _catalog.restore();
    if (_catalog.playlist == null) await _catalog.importUrl(defaultPlaylist);
    _catalog.refreshIfOld().ignore();
  }

  void _applyDebug() => _session.debug = _catalog.debug;

  /// Inutile de télécharger le guide avant d'avoir des chaînes.
  void _startGuide() {
    if (_catalog.playlist == null) return;
    _catalog.removeListener(_startGuide);
    widget.guide.start();
  }

  @override
  void dispose() {
    _catalog
      ..removeListener(_startGuide)
      ..removeListener(_applyDebug);
    widget.guide.stop();
    _lifecycle.dispose();
    _pip.dispose();
    _session.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _goTo(_Tab tab) {
    _searchFocus.unfocus();
    _session.setMode(PlayerMode.mini);
    setState(() => _tab = tab);
  }

  void _play(Channel channel) {
    _searchFocus.unfocus();
    _session.open(channel);
  }

  void _search() {
    _goTo(_Tab.explore);
    _searchFocus.requestFocus();
  }

  /// Retour : plein écran, puis page de lecture, puis accueil, puis sortie.
  void _back() {
    if (_session.mode == PlayerMode.fullscreen) {
      _session.setMode(PlayerMode.expanded);
    } else if (_session.mode == PlayerMode.expanded) {
      _session.setMode(PlayerMode.mini);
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
      final fullscreen =
          _session.mode == PlayerMode.fullscreen || _session.inPictureInPicture;
      final showsMini = current != null && _session.mode == PlayerMode.mini;
      return PopScope(
        canPop: _session.mode == PlayerMode.mini && _tab == _Tab.live,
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
                child: IndexedStack(
                  index: _tab.index,
                  children: [
                    LiveTab(
                      catalog: _catalog,
                      updates: widget.updates,
                      onPlay: _play,
                      onExplore: () => _goTo(_Tab.explore),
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
                      searchFocus: _searchFocus,
                      onPlay: _play,
                    ),
                    FavoritesTab(
                      catalog: _catalog,
                      current: current,
                      onPlay: _play,
                    ),
                    RecentsTab(
                      catalog: _catalog,
                      current: current,
                      onPlay: _play,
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
                  onSearch: _search,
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
                    selectedIndex: _tab.index,
                    onDestinationSelected: (i) => _goTo(_Tab.values[i]),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.live_tv),
                        label: 'Direct',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.calendar_month_outlined),
                        label: 'Guide',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.explore_outlined),
                        label: 'Explorer',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.favorite_border),
                        label: 'Favoris',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.history),
                        label: 'Récents',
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
