import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../screens/quality_sheet.dart';
import '../screens/tracks_sheet.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/player_session.dart';
import '../theme.dart';
import '../widgets/programme_widgets.dart';
import 'tv_widgets.dart';

/// Le lecteur en plein écran, piloté à la télécommande.
///
/// - OK : affiche les commandes ; sur une vidéo, met aussi en pause ;
/// - gauche et droite : se déplacer dans une vidéo ;
/// - haut et bas : changer de chaîne ;
/// - retour : cache les commandes, puis ferme (voir [TvPlayerState.back]).
class TvPlayer extends StatefulWidget {
  const TvPlayer({
    super.key,
    required this.session,
    required this.catalog,
    required this.onZap,
    required this.onClose,
    required this.onDiagnostic,
  });

  final PlayerSession session;
  final Catalog catalog;

  /// Chaîne suivante (1) ou précédente (-1).
  final ValueChanged<int> onZap;
  final VoidCallback onClose;
  final VoidCallback onDiagnostic;

  @override
  State<TvPlayer> createState() => TvPlayerState();
}

class TvPlayerState extends State<TvPlayer> {
  static const _delay = Duration(seconds: 5);

  /// Attend la fin des appuis avant de déplacer la vidéo.
  static const _seekDelay = Duration(milliseconds: 500);

  final _root = FocusNode(debugLabel: 'lecteur');
  final _first = FocusNode(debugLabel: 'commandes');
  bool _visible = true;
  Timer? _hide;
  Duration? _target;
  Timer? _seek;
  String? _shown;

  PlayerSession get session => widget.session;

  /// Les flèches choisissent une commande, au lieu d'agir sur la vidéo.
  bool get _choosing => _root.hasFocus && !_root.hasPrimaryFocus;

  @override
  void initState() {
    super.initState();
    _shown = session.channel?.key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _root.requestFocus();
    });
    _keep();
  }

  @override
  void didUpdateWidget(TvPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shown == session.channel?.key) return;
    // Autre chaîne, ou épisode suivant.
    _shown = session.channel?.key;
    _seek?.cancel();
    _target = null;
    _visible = true;
    _keep();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _seek?.cancel();
    _root.dispose();
    _first.dispose();
    super.dispose();
  }

  void _keep() {
    _hide?.cancel();
    _hide = Timer(_delay, () {
      // En pause ou en attente, les commandes restent.
      if (session.started && session.isPlaying) {
        _hideControls();
      } else {
        _keep();
      }
    });
  }

  void _hideControls() {
    // Une liste de choix est ouverte par-dessus.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return _keep();
    _root.requestFocus();
    setState(() => _visible = false);
  }

  void _showControls({bool choose = false}) {
    setState(() => _visible = true);
    _keep();
    if (!choose) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _first.context != null) _first.requestFocus();
    });
  }

  /// Renvoie `false` s'il ne reste plus qu'à fermer le lecteur.
  bool back() {
    if (session.next != null) {
      session.refuseNext();
    } else if (_choosing) {
      _hideControls();
    } else {
      return false;
    }
    return true;
  }

  void _seekBy(int seconds) {
    if (!session.canSeek) return;
    final value = session.controller!.value;
    final target = (_target ?? value.position) + Duration(seconds: seconds);
    setState(() {
      _visible = true;
      _target = target < Duration.zero
          ? Duration.zero
          : target > value.duration
          ? value.duration
          : target;
    });
    _keep();
    _seek?.cancel();
    _seek = Timer(_seekDelay, () {
      session.seek(_target!);
      setState(() => _target = null);
    });
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final repeated = event is KeyRepeatEvent;
    final key = event.logicalKey;
    if (_visible) _keep();
    // Touches dédiées de certaines télécommandes.
    final media = switch (key) {
      LogicalKeyboardKey.mediaPlayPause ||
      LogicalKeyboardKey.mediaPlay ||
      LogicalKeyboardKey.mediaPause => session.togglePlay,
      LogicalKeyboardKey.mediaRewind => () => _seekBy(-30),
      LogicalKeyboardKey.mediaFastForward => () => _seekBy(30),
      LogicalKeyboardKey.mediaStop => widget.onClose,
      LogicalKeyboardKey.channelUp => () => widget.onZap(1),
      LogicalKeyboardKey.channelDown => () => widget.onZap(-1),
      _ => null,
    };
    if (media != null) {
      if (!repeated) {
        media();
        if (mounted && session.channel != null) _showControls();
      }
      return KeyEventResult.handled;
    }
    if (_choosing) return KeyEventResult.ignored;
    switch (key) {
      case LogicalKeyboardKey.select ||
          LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.gameButtonA:
        if (repeated) break;
        if (session.next != null) {
          session.playNext();
        } else if (session.failure != null || session.isFinished) {
          session.togglePlay();
        } else {
          if (session.isVideo) session.togglePlay();
          _showControls(choose: true);
        }
      case LogicalKeyboardKey.arrowLeft:
        _seekBy(repeated ? -30 : -10);
        if (!session.canSeek) _showControls(choose: true);
      case LogicalKeyboardKey.arrowRight:
        _seekBy(repeated ? 30 : 10);
        if (!session.canSeek) _showControls(choose: true);
      case LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.arrowDown:
        if (repeated) break;
        if (_isLibraryVideo) {
          _showControls(choose: true);
        } else {
          widget.onZap(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  bool get _isLibraryVideo =>
      session.isVideo || widget.catalog.isVideo(session.channel!);

  @override
  Widget build(BuildContext context) {
    final controller = session.controller;
    final failure = session.failure;
    final next = session.next;
    return Focus(
      focusNode: _root,
      onKeyEvent: _onKey,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (controller != null)
              // La vue vidéo ne doit pas prendre les touches.
              ExcludeFocus(
                key: const ValueKey('vlc'),
                child: Center(
                  child: VlcPlayer(
                    key: ObjectKey(controller),
                    controller: controller,
                    aspectRatio: session.aspectRatio,
                  ),
                ),
              ),
            if (session.isWaiting)
              const Center(child: CircularProgressIndicator()),
            if (session.isSlow)
              _message('La ${session.kind} tarde à répondre…'),
            if (failure != null)
              _message('$failure\nOK pour réessayer, Retour pour quitter')
            else if (session.isFinished)
              _message('OK pour revoir, Retour pour quitter'),
            if (_visible) _buildControls(),
            if (next != null)
              _NextOffer(session: session, catalog: widget.catalog, next: next)
            else if (session.notice case final notice?)
              Align(
                alignment: Alignment.topRight,
                child: Container(
                  margin: tvMargin,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: ZColors.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(notice, style: const TextStyle(fontSize: 16)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _message(String text) => Align(
    alignment: const Alignment(0, 0.3),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 20, height: 1.5, shadows: _shadow),
    ),
  );

  Widget _buildControls() {
    final channel = session.channel!;
    final catalog = widget.catalog;
    final show = catalog.library.showOf(channel);
    final episode = catalog.library.episodeOf(channel);
    final guide = GuideScope.of(context);
    final now = _isLibraryVideo ? null : guide.current(channel);
    final detail = episode != null
        ? episode.label
        : now == null
        ? null
        : '${now.title} · ${timeRange(now)}';
    final started = session.started && session.failure == null;
    final favorite = catalog.isFavorite(channel);
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(40, 80, 40, 24),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xE6000000), Color(0xB3000000), Color(0x00000000)],
            stops: [0, 0.6, 1],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TvTitle(show?.name ?? channel.name),
            if (detail != null)
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 18, color: ZColors.muted),
              ),
            const SizedBox(height: 12),
            if (session.isVideo && session.controller != null)
              _buildProgress(session.controller!)
            else if (now != null)
              ProgrammeProgress(programme: now, height: 5),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                spacing: 14,
                children: [
                  TvPill(
                    focusNode: _first,
                    icon: session.isPlaying ? Icons.pause : Icons.play_arrow,
                    text: session.isPlaying ? 'Pause' : 'Lecture',
                    onTap: session.togglePlay,
                  ),
                  if (session.behind case final behind?)
                    TvPill(
                      icon: Icons.fast_forward,
                      text: 'Direct (−${delay(behind)})',
                      onTap: session.backToLive,
                    ),
                  if (session.isVideo)
                    TvPill(
                      icon: Icons.replay,
                      text: 'Depuis le début',
                      onTap: () => session.open(channel, fromStart: true),
                    ),
                  TvPill(
                    icon: favorite ? Icons.favorite : Icons.favorite_border,
                    text: favorite ? 'Retirer des favoris' : 'Favori',
                    onTap: () => catalog.toggleFavorite(channel),
                  ),
                  if (started && session.hasTracks)
                    TvPill(
                      icon: Icons.subtitles_outlined,
                      text: 'Langue et sous-titres',
                      onTap: () => showTracksSheet(context, session),
                    ),
                  if (session.canUpgrade)
                    TvPill(
                      icon: Icons.hd_outlined,
                      text: 'Meilleure qualité',
                      onTap: session.upgrade,
                    ),
                  if (started)
                    TvPill(
                      icon: Icons.tune,
                      text: 'Qualité',
                      onTap: () => showQualitySheet(context, session),
                    ),
                  if (session.failure != null || session.debug)
                    TvPill(
                      icon: Icons.troubleshoot,
                      text: 'Diagnostic',
                      onTap: widget.onDiagnostic,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgress(VlcPlayerController controller) =>
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) {
          final position = _target ?? value.position;
          final total = value.duration.inMilliseconds;
          const style = TextStyle(
            fontSize: 16,
            fontFeatures: [FontFeature.tabularFigures()],
          );
          return Row(
            spacing: 14,
            children: [
              Text(playTime(position), style: style),
              Expanded(
                child: LinearProgressIndicator(
                  value: total <= 0
                      ? 0
                      : (position.inMilliseconds / total).clamp(0.0, 1.0),
                  minHeight: _target == null ? 5 : 9,
                  borderRadius: BorderRadius.circular(5),
                  backgroundColor: Colors.white30,
                ),
              ),
              Text(playTime(value.duration), style: style),
            ],
          );
        },
      );
}

const _shadow = [Shadow(blurRadius: 8, color: Colors.black)];

class _NextOffer extends StatelessWidget {
  const _NextOffer({
    required this.session,
    required this.catalog,
    required this.next,
  });

  final PlayerSession session;
  final Catalog catalog;
  final Channel next;

  @override
  Widget build(BuildContext context) {
    final episode = catalog.library.episodeOf(next);
    return Align(
      alignment: const Alignment(0.92, -0.2),
      child: Container(
        width: 330,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: ZColors.surface.withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: ZColors.lime, width: 2),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(
              'Épisode suivant dans ${session.nextIn} s',
              style: const TextStyle(fontSize: 15, color: ZColors.muted),
            ),
            Text(
              episode?.label ?? next.name,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const Text(
              'OK : lancer · Retour : arrêter',
              style: TextStyle(fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }
}
