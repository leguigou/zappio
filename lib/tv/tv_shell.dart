import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../screens/diagnostic_sheet.dart';
import '../screens/playlist_actions.dart';
import '../screens/settings_screen.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/session_factory.dart';
import '../services/updates.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/link_scope.dart';
import 'tv_pages.dart';
import 'tv_player.dart';
import 'tv_widgets.dart';

enum _Section {
  search('Recherche', Icons.search),
  live('Direct', Icons.live_tv),
  channels('Chaînes', Icons.explore_outlined),
  videos('Vidéos', Icons.video_library_outlined),
  settings('Réglages', Icons.settings_outlined);

  const _Section(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Une page ouverte, et ce qui était choisi avant elle.
typedef _Open = ({WidgetBuilder page, FocusNode? before});

/// Zappio sur une télé : menu à gauche, pages à droite, lecteur par-dessus.
///
/// Tout est dans la même portée de sélection, sans `Navigator` par page : les
/// flèches passent ainsi librement du menu au contenu.
class TvShell extends StatefulWidget {
  const TvShell({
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
  State<TvShell> createState() => _TvShellState();
}

class _TvShellState extends State<TvShell> {
  final _pauses = Directory('${Directory.systemTemp.path}/zappio-pauses');
  late final _session = newSession(
    catalog: _catalog,
    availability: widget.availability,
    pauses: _pauses,
  );
  late final AppLifecycleListener _lifecycle;
  final _menu = {for (final s in _Section.values) s: FocusNode()};
  final _player = GlobalKey<TvPlayerState>();
  _Section _section = _Section.live;
  final _pages = <_Open>[];

  /// La sélection était dans la page, pas dans le menu.
  bool _inPage = false;

  /// Chaînes parcourues avec haut et bas.
  List<Channel> _list = const [];

  /// Ce qui était choisi avant d'ouvrir le lecteur.
  FocusNode? _beforePlayer;

  Catalog get _catalog => widget.catalog;
  late final _link = LinkScope.of(context)?.tv;

  @override
  void initState() {
    super.initState();
    _pauses.delete(recursive: true).ignore();
    _catalog.addListener(_onCatalog);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _catalog.refreshIfOld().ignore();
        // Une télé reste souvent allumée des semaines.
        widget.updates.check().ignore();
        _link?.start();
      },
      // La touche Accueil de la télécommande ne doit pas laisser le son.
      onHide: () {
        _closePlayer();
        _link?.start();
      },
    );
    widget.updates.check().ignore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) runLoading(context, _load);
    });
  }

  Future<void> _load() async {
    await _catalog.restore();
    // Après la lecture des données de la télé, que l'envoi du téléphone complète.
    _link?.start();
    if (_catalog.playlist == null) await _catalog.importUrl(defaultPlaylist);
    _catalog.refreshIfOld().ignore();
  }

  void _onCatalog() {
    if (_catalog.playlist == null) return;
    _session.debug = _catalog.debug;
    widget.guide
      ..follow(_catalog.channels)
      ..start();
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalog);
    widget.guide.stop();
    _lifecycle.dispose();
    _session.dispose();
    for (final node in _menu.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode? get _focused => FocusManager.instance.primaryFocus;

  /// Rend la sélection à [node], ou au menu si elle a disparu.
  void _restore(FocusNode? node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        (node?.context != null ? node! : _menu[_section]!).requestFocus();
      });

  void _select(_Section section) {
    if (section == _Section.settings) {
      SettingsScreen.open(
        context,
        _catalog,
        widget.updates,
        margin: tvMargin,
        onExplore: () => _select(_Section.channels),
        onShowVideos: (source) {
          _select(_Section.videos);
          _open(
            (_) => TvShelfPage(
              title: source.label,
              items: () => _catalog.library.itemsOf(_catalog.videosOf(source)),
              catalog: _catalog,
              onPlay: _play,
              onOpen: _open,
            ),
          );
        },
      );
      return;
    }
    setState(() {
      _section = section;
      _pages.clear();
    });
  }

  void _open(WidgetBuilder page) =>
      setState(() => _pages.add((page: page, before: _focused)));

  void _play(
    Channel channel, {
    List<Channel> list = const [],
    bool fromStart = false,
  }) {
    _beforePlayer = _focused;
    _list = list;
    _session.open(channel, fromStart: fromStart);
  }

  void _zap(int step) {
    final index = _list.indexWhere((c) => c.key == _session.channel?.key);
    if (index < 0 || _list.length < 2) return;
    _session.open(_list[(index + step) % _list.length]);
  }

  void _closePlayer() {
    if (_session.channel == null) return;
    _session.close();
    // Le téléphone prend peut-être la suite.
    _link?.start();
    _restore(_beforePlayer);
  }

  /// Retour : lecteur, puis page ouverte, puis menu, puis sortie.
  void _back() {
    if (_session.channel != null) {
      if (!(_player.currentState?.back() ?? false)) _closePlayer();
    } else if (_pages.isNotEmpty) {
      final closed = _pages.last;
      setState(_pages.removeLast);
      _restore(closed.before);
    } else if (!_menu.values.any((node) => node.hasFocus)) {
      _menu[_section]!.requestFocus();
    } else {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_catalog, _session]),
    builder: (context, _) {
      final playing = _session.channel != null;
      if (_section == _Section.videos && _catalog.library.videos.isEmpty) {
        _section = _Section.live;
      }
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Scaffold(
          // Le clavier s'ouvre avec la fenêtre d'Android, par-dessus : rien à tasser.
          resizeToAvoidBottomInset: false,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Gardé en place, avec son défilement, pendant la lecture.
              Visibility(
                visible: !playing,
                maintainState: true,
                child: ExcludeFocus(excluding: playing, child: _buildBrowser()),
              ),
              if (_catalog.loading && !playing)
                const Align(
                  alignment: Alignment.topCenter,
                  child: LinearProgressIndicator(minHeight: 3),
                ),
              if (playing)
                TvPlayer(
                  key: _player,
                  session: _session,
                  catalog: _catalog,
                  onZap: _zap,
                  onClose: _closePlayer,
                  onDiagnostic: () => showDiagnostic(
                    context,
                    _session,
                    widget.updates.installedName,
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  /// En quittant la page, on retombe sur son entrée du menu, pas sur la plus
  /// proche à l'écran.
  void _onMenuFocus(bool focused) {
    if (!focused || !_inPage) return;
    _inPage = false;
    _menu[_section]!.requestFocus();
  }

  Widget _buildBrowser() => Row(
    children: [
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: _onMenuFocus,
        child: _buildMenu(),
      ),
      Expanded(
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (focused) {
            if (focused) _inPage = true;
          },
          // Les rangées débordent pour l'élément agrandi, mais ne doivent pas
          // défiler par-dessus le menu.
          child: ClipRect(
            child: _catalog.playlist == null
                ? _TvWelcome(catalog: _catalog)
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final (index, page) in [
                        _buildSection,
                        for (final open in _pages) open.page,
                      ].indexed)
                        Visibility(
                          key: ValueKey((_section, index)),
                          visible: index == _pages.length,
                          maintainState: true,
                          child: ExcludeFocus(
                            excluding: index != _pages.length,
                            child: Builder(builder: page),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    ],
  );

  Widget _buildSection(BuildContext context) => switch (_section) {
    _Section.channels => TvChannelsPage(catalog: _catalog, onPlay: _play),
    _Section.videos => TvVideosPage(
      catalog: _catalog,
      onPlay: _play,
      onOpen: _open,
    ),
    _Section.search => TvSearchPage(
      catalog: _catalog,
      onPlay: _play,
      onOpen: _open,
    ),
    _ => TvLivePage(catalog: _catalog, updates: widget.updates, onPlay: _play),
  };

  Widget _buildMenu() => Container(
    // À gauche, la marge que beaucoup de télés et projecteurs rognent.
    width: tvMargin.left + 100,
    padding: EdgeInsets.only(left: tvMargin.left),
    decoration: const BoxDecoration(
      border: Border(right: BorderSide(color: ZColors.surfaceHigh)),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 10,
      children: [
        for (final section in _Section.values)
          if (section != _Section.videos || _catalog.library.videos.isNotEmpty)
            TvButton(
              focusNode: _menu[section],
              autofocus: section == _Section.live,
              label: section.label,
              onTap: () => _select(section),
              builder: (_, focused) {
                final selected = section == _section;
                return Container(
                  width: 84,
                  height: 68,
                  decoration: BoxDecoration(
                    color: focused
                        ? ZColors.surfaceHigh
                        : selected
                        ? ZColors.active
                        : null,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 4,
                    children: [
                      Icon(
                        section.icon,
                        size: 26,
                        color: selected ? ZColors.lime : Colors.white,
                      ),
                      Text(
                        section.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: selected ? ZColors.lime : Colors.white,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
      ],
    ),
  );
}

class _TvWelcome extends StatelessWidget {
  const _TvWelcome({required this.catalog});

  final Catalog catalog;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 20,
      children: [
        const ZappioLogo(),
        if (catalog.loading) ...[
          const CircularProgressIndicator(),
          const Text('Chargement des chaînes…'),
        ] else
          TvPill(
            icon: Icons.link,
            text: 'Importer une adresse',
            selected: true,
            onTap: () => importFromUrl(context, catalog),
          ),
      ],
    ),
  );
}
