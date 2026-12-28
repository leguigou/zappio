import 'dart:async';

import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:material_ui/material_ui.dart';

import '../models/channel.dart';
import '../services/availability.dart';
import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/player_session.dart';
import '../services/system_volume.dart';
import '../services/video_library.dart';
import '../theme.dart';
import '../widgets/channel_widgets.dart';
import '../widgets/programme_widgets.dart';
import '../widgets/video_progress.dart';
import '../widgets/video_widgets.dart';
import '../widgets/volume_cone.dart';
import 'quality_sheet.dart';
import 'tracks_sheet.dart';

/// Le lecteur sous ses trois formes : page, plein écran et mini-lecteur.
///
/// La vidéo reste le même widget dans les trois cas et change seulement de
/// place : recréer la vue native couperait la lecture.
class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.session,
    required this.catalog,
    required this.onSearch,
    required this.onDiagnostic,
    required this.onPictureInPicture,
  });

  static const miniHeight = 68.0;
  static const miniMargin = 10.0;

  final PlayerSession session;
  final Catalog catalog;
  final VoidCallback onSearch;
  final VoidCallback onDiagnostic;
  final VoidCallback onPictureInPicture;

  @override
  Widget build(BuildContext context) {
    final channel = session.channel!;
    final mode = session.inPictureInPicture
        ? PlayerMode.fullscreen
        : session.mode;
    final top = MediaQuery.paddingOf(context).top;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final videoHeight = (size.width * 9 / 16).clamp(0.0, size.height * 0.6);
        final video = switch (mode) {
          PlayerMode.fullscreen => Offset.zero & size,
          PlayerMode.expanded => Rect.fromLTWH(0, top, size.width, videoHeight),
          PlayerMode.mini => Rect.fromLTWH(
            miniMargin + 8,
            size.height - miniMargin - miniHeight + 10,
            (miniHeight - 20) * 16 / 9,
            miniHeight - 20,
          ),
        };
        return Stack(
          children: [
            if (mode == PlayerMode.mini)
              Positioned(
                left: miniMargin,
                right: miniMargin,
                bottom: miniMargin,
                height: miniHeight,
                child: _MiniBar(
                  session: session,
                  catalog: catalog,
                  channel: channel,
                  videoWidth: video.width,
                ),
              )
            else
              Positioned.fill(
                child: Material(
                  color: mode == PlayerMode.fullscreen
                      ? Colors.black
                      : ZColors.background,
                  child: mode == PlayerMode.fullscreen
                      ? null
                      : Padding(
                          padding: EdgeInsets.only(top: top + videoHeight),
                          child: _Details(
                            session: session,
                            catalog: catalog,
                            channel: channel,
                            onSearch: onSearch,
                          ),
                        ),
                ),
              ),
            Positioned.fromRect(
              key: const ValueKey('video'),
              rect: video,
              child: _VideoSurface(
                session: session,
                catalog: catalog,
                channel: channel,
                onDiagnostic: onDiagnostic,
                onPictureInPicture: onPictureInPicture,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _VideoSurface extends StatefulWidget {
  const _VideoSurface({
    required this.session,
    required this.catalog,
    required this.channel,
    required this.onDiagnostic,
    required this.onPictureInPicture,
  });

  final PlayerSession session;
  final Catalog catalog;
  final Channel channel;
  final VoidCallback onDiagnostic;
  final VoidCallback onPictureInPicture;

  @override
  State<_VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<_VideoSurface> {
  /// Bords du plein écran laissés aux gestes d'Android.
  static const _systemEdge = 32.0;

  static const _controlsDelay = Duration(seconds: 3);

  bool _showControls = true;
  Timer? _hideControls;
  late bool _playing = _isPlaying;
  late bool _mini = _isMini;

  /// Volume affiché pendant le réglage au doigt.
  double? _volume;

  /// Distingue les glissés : la réponse d'Android peut arriver après la fin.
  int _drag = 0;
  bool _dragging = false;
  Timer? _hideVolume;

  PlayerSession get session => widget.session;

  bool get _isPlaying => session.started && session.isPlaying;

  /// Sans commandes ni texte dans les deux petits formats.
  bool get _isMini =>
      session.mode == PlayerMode.mini || session.inPictureInPicture;

  @override
  void initState() {
    super.initState();
    _keepControls();
  }

  /// La lecture démarre, s'arrête ou s'agrandit : les commandes reviennent.
  @override
  void didUpdateWidget(_VideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_playing == _isPlaying && _mini == _isMini) return;
    _playing = _isPlaying;
    _mini = _isMini;
    _showControls = true;
    _keepControls();
  }

  /// Relance le délai avant de cacher les commandes. En pause ou pendant
  /// l'attente, elles restent.
  void _keepControls() {
    _hideControls?.cancel();
    if (!_isPlaying || _isMini) return;
    _hideControls = Timer(_controlsDelay, () {
      // Un lecteur d'écran a besoin de temps pour parcourir les boutons.
      if (MediaQuery.accessibleNavigationOf(context)) return;
      setState(() => _showControls = false);
    });
  }

  /// Une vidéo se met en pause et reprend. Un direct, lui, continue : on montre
  /// ou cache seulement les commandes.
  void _tapVideo() {
    if (session.isVideo && !session.isFinished) return session.togglePlay();
    _toggleControls();
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    _keepControls();
  }

  @override
  void dispose() {
    _hideControls?.cancel();
    _hideVolume?.cancel();
    super.dispose();
  }

  Future<void> _startVolumeDrag(DragStartDetails details) async {
    final y = details.localPosition.dy;
    if (session.mode == PlayerMode.fullscreen &&
        (y < _systemEdge || y > context.size!.height - _systemEdge)) {
      return;
    }
    final drag = ++_drag;
    _dragging = true;
    _hideVolume?.cancel();
    final volume = await SystemVolume.read();
    if (!mounted || drag != _drag || !_dragging || volume == null) return;
    setState(() => _volume = volume);
  }

  /// Toute la hauteur de la vidéo correspond à toute l'échelle du volume.
  void _updateVolumeDrag(DragUpdateDetails details) {
    final before = _volume;
    if (!_dragging || before == null) return;
    final up = -details.delta.dy;
    final volume = (before + up / context.size!.height).clamp(0.0, 1.0);
    if (up > 0 && session.muted) session.toggleMute();
    if (volume == before) return;
    setState(() => _volume = volume);
    unawaited(SystemVolume.write(volume));
  }

  void _endVolumeDrag() {
    _dragging = false;
    _hideVolume?.cancel();
    _hideVolume = Timer(const Duration(milliseconds: 700), () {
      setState(() => _volume = null);
      _keepControls();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = session.controller;
    final mini = _isMini;
    final failure = session.failure;
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        mini && !session.inPictureInPicture ? 8 : 0,
      ),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (controller != null)
              Center(
                key: const ValueKey('vlc'),
                child: VlcPlayer(
                  // Une nouvelle vue native par tentative.
                  key: ObjectKey(controller),
                  controller: controller,
                  aspectRatio: session.aspectRatio,
                ),
              ),
            // Au-dessus de la vue native, qui capterait sinon les touches.
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: mini
                  ? () => session.setMode(PlayerMode.expanded)
                  : _tapVideo,
              onVerticalDragStart: mini ? null : _startVolumeDrag,
              onVerticalDragUpdate: mini ? null : _updateVolumeDrag,
              onVerticalDragEnd: mini ? null : (_) => _endVolumeDrag(),
              onVerticalDragCancel: mini ? null : _endVolumeDrag,
              // Sans effet, mais retient les glissés horizontaux : sinon leur
              // léger écart vertical changerait le volume.
              onHorizontalDragStart: mini ? null : (_) {},
            ),
            if (session.isWaiting)
              Center(
                child: SizedBox.square(
                  dimension: mini ? 20 : 40,
                  child: const CircularProgressIndicator(strokeWidth: 3),
                ),
              ),
            if (!mini && session.isSlow)
              Align(
                alignment: const Alignment(0, 0.45),
                child: Text('La ${session.kind} tarde à répondre…'),
              ),
            if (failure != null)
              mini
                  ? const Icon(Icons.tv_off, color: ZColors.muted)
                  : _buildFailure(failure),
            if (!mini)
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: [...previous, ?current],
                ),
                // Le cône du volume prend leur place pendant le glissé.
                child: failure != null || _showControls && _volume == null
                    // Se servir d'un bouton garde les commandes affichées.
                    ? Listener(
                        key: const ValueKey('commandes'),
                        onPointerDown: (_) => _keepControls(),
                        child: Stack(
                          fit: StackFit.expand,
                          children: _controls(),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            if (!mini && session.isPaused)
              Align(
                alignment: const Alignment(0, 0.45),
                child: Text(
                  session.pauseStatus,
                  textAlign: TextAlign.center,
                  style: const TextStyle(shadows: _shadow),
                ),
              ),
            if (_volume case final volume? when !mini)
              IgnorePointer(
                child: VolumeCone(volume: session.muted ? 0 : volume),
              ),
            if (session.next case final next? when !mini)
              _NextOffer(session: session, catalog: widget.catalog, next: next),
            if (!mini && session.canUpgrade && session.next == null)
              _UpgradeOffer(session: session)
            else if (!mini && session.notice != null && session.next == null)
              _Banner(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(session.notice!),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _controls() {
    final started = session.started && session.failure == null;
    final fullscreen = session.mode == PlayerMode.fullscreen;
    return [
      Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: fullscreen ? 'Quitter le plein écran' : 'Réduire',
                icon: Icon(
                  fullscreen ? Icons.arrow_back : Icons.keyboard_arrow_down,
                  shadows: _shadow,
                ),
                iconSize: 30,
                color: Colors.white,
                onPressed: () => session.setMode(
                  fullscreen ? PlayerMode.expanded : PlayerMode.mini,
                ),
              ),
              Expanded(
                child: fullscreen
                    ? Text(
                        [
                          widget.catalog.library.showOf(widget.channel)?.name ??
                              widget.channel.name,
                          ?episodeTitle(widget.catalog, widget.channel),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          shadows: _shadow,
                        ),
                      )
                    : const SizedBox(),
              ),
              if (!started || session.debug)
                IconButton(
                  tooltip: 'Diagnostic',
                  icon: const Icon(Icons.troubleshoot, shadows: _shadow),
                  iconSize: 28,
                  color: Colors.white,
                  onPressed: widget.onDiagnostic,
                ),
              if (started)
                IconButton(
                  tooltip: 'Sous-titres et langue',
                  icon: const Icon(Icons.subtitles_outlined, shadows: _shadow),
                  iconSize: 28,
                  color: Colors.white,
                  onPressed: () => showTracksSheet(context, session),
                ),
              if (session.behind case final behind?)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.black54,
                  ),
                  onPressed: session.backToLive,
                  icon: const Icon(Icons.fast_forward, size: 20),
                  label: Text('Direct (−${delay(behind)})'),
                ),
            ],
          ),
        ),
      ),
      if (session.canSeek && session.next == null)
        Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 88,
            children: [
              _seekButton(-10, Icons.replay_10, 'Reculer de 10 secondes'),
              _seekButton(10, Icons.forward_10, 'Avancer de 10 secondes'),
            ],
          ),
        ),
      if (session.isFinished)
        Center(
          child: FilledButton.icon(
            onPressed: session.togglePlay,
            icon: const Icon(Icons.replay),
            label: const Text('Revoir'),
          ),
        ),
      Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (session.controller case final controller?
                  when session.isVideo)
                VideoProgress(
                  key: ObjectKey(controller),
                  session: session,
                  controller: controller,
                  onActivity: _keepControls,
                ),
              Row(
                children: [
                  if (started) ...[
                    _PlayButton(session: session, size: 32),
                    IconButton(
                      tooltip: session.muted
                          ? 'Remettre le son'
                          : 'Couper le son',
                      icon: Icon(
                        session.muted ? Icons.volume_off : Icons.volume_up,
                        shadows: _shadow,
                      ),
                      iconSize: 28,
                      color: Colors.white,
                      onPressed: session.toggleMute,
                    ),
                  ],
                  const Spacer(),
                  if (started)
                    IconButton(
                      tooltip: 'Fenêtre flottante',
                      icon: const Icon(
                        Icons.picture_in_picture_alt,
                        shadows: _shadow,
                      ),
                      iconSize: 26,
                      color: Colors.white,
                      onPressed: widget.onPictureInPicture,
                    ),
                  // Aussi pendant l'attente ou en panne : c'est là qu'on veut
                  // essayer une autre qualité.
                  _QualityButton(session: session),
                  IconButton(
                    tooltip: fullscreen
                        ? 'Quitter le plein écran'
                        : 'Plein écran',
                    icon: Icon(
                      fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      shadows: _shadow,
                    ),
                    iconSize: 32,
                    color: Colors.white,
                    onPressed: () => session.setMode(
                      fullscreen ? PlayerMode.expanded : PlayerMode.fullscreen,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _seekButton(int seconds, IconData icon, String tooltip) => IconButton(
    tooltip: tooltip,
    icon: Icon(icon, shadows: _shadow),
    iconSize: 40,
    color: Colors.white,
    onPressed: () => session.seekBy(Duration(seconds: seconds)),
  );

  Widget _buildFailure(String message) {
    final notes = {for (final source in widget.channel.sources) ...source.notes}
        .map(noteLabel)
        .join(' · ');
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          Text(message, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (notes.isNotEmpty)
            Text(notes, style: const TextStyle(color: ZColors.muted)),
          FilledButton(
            onPressed: session.retry,
            child: const Text('Réessayer'),
          ),
        ],
      ),
    );
  }
}

/// Garde les commandes lisibles sur une image claire.
const _shadow = [Shadow(blurRadius: 8, color: Colors.black)];

/// Qualité demandée et hauteur d'image réelle ; ouvre le sélecteur.
class _QualityButton extends StatelessWidget {
  const _QualityButton({required this.session});

  final PlayerSession session;

  @override
  Widget build(BuildContext context) {
    final height = session.height;
    final label = [
      if (session.quality == StreamQuality.auto && !session.isPinned) 'Auto',
      if (height != null)
        '${height}p'
      else if (session.quality != StreamQuality.auto)
        qualityLabel(session.quality),
    ].join(' · ');
    return Tooltip(
      message: 'Qualité',
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.black54,
        ),
        onPressed: () => showQualitySheet(context, session),
        child: Text(label.isEmpty ? 'Qualité' : label),
      ),
    );
  }
}

/// Bandeau posé sur la vidéo, sous la barre du haut.
class _Banner extends StatelessWidget {
  const _Banner({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: Container(
      margin: const EdgeInsets.fromLTRB(12, 52, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: ZColors.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    ),
  );
}

class _UpgradeOffer extends StatelessWidget {
  const _UpgradeOffer({required this.session});

  final PlayerSession session;

  @override
  Widget build(BuildContext context) => _Banner(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Flexible(
          child: Text('Connexion stable : passer en qualité supérieure ?'),
        ),
        TextButton(onPressed: session.upgrade, child: const Text('Passer')),
        IconButton(
          tooltip: 'Garder la qualité actuelle',
          icon: const Icon(Icons.close, size: 20),
          onPressed: session.dismissUpgrade,
        ),
      ],
    ),
  );
}

/// Annonce de l'épisode suivant, qui s'enchaîne sauf refus.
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
      alignment: session.mode == PlayerMode.fullscreen
          ? const Alignment(0.92, 0.35)
          : Alignment.center,
      child: Container(
        width: 300,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ZColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: ZColors.outline),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            Text(
              'Épisode suivant dans ${session.nextIn} s',
              style: const TextStyle(color: ZColors.muted),
            ),
            Text(
              episode?.label ?? next.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: ZColors.surfaceHigh,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: session.refuseNext,
                    child: const Text('Arrêter'),
                  ),
                ),
                Expanded(
                  child: FilledButton(
                    onPressed: session.playNext,
                    child: const Text('Lancer'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.session, required this.size});

  final PlayerSession session;
  final double size;

  @override
  Widget build(BuildContext context) {
    final failed = session.failure != null;
    return IconButton(
      tooltip: failed
          ? 'Réessayer'
          : session.isPlaying
          ? 'Pause'
          : 'Lecture',
      icon: Icon(
        failed
            ? Icons.refresh
            : session.isFinished
            ? Icons.replay
            : session.isPlaying
            ? Icons.pause
            : Icons.play_arrow,
        shadows: _shadow,
      ),
      iconSize: size,
      color: Colors.white,
      onPressed: session.togglePlay,
    );
  }
}

class _MiniBar extends StatelessWidget {
  const _MiniBar({
    required this.session,
    required this.catalog,
    required this.channel,
    required this.videoWidth,
  });

  final PlayerSession session;
  final Catalog catalog;
  final Channel channel;

  /// Place laissée à la vidéo, dessinée par-dessus.
  final double videoWidth;

  @override
  Widget build(BuildContext context) => Material(
    color: ZColors.surfaceHigh,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: ZColors.outline, width: 0.8),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => session.setMode(PlayerMode.expanded),
      child: Row(
        children: [
          SizedBox(width: videoWidth + 20),
          if (session.isPlaying) ...[
            const Icon(Icons.graphic_eq, color: ZColors.lime),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  catalog.library.showOf(channel)?.name ?? channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (episodeTitle(catalog, channel) ??
                        GuideScope.of(context).current(channel)?.title
                    case final detail?)
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: ZColors.muted),
                  ),
              ],
            ),
          ),
          _PlayButton(session: session, size: 30),
          IconButton(
            tooltip: 'Arrêter',
            icon: const Icon(Icons.close),
            onPressed: session.close,
          ),
        ],
      ),
    ),
  );
}

/// « S1 E2 · La suite », ou `null` hors d'une série.
String? episodeTitle(Catalog catalog, Channel channel) =>
    catalog.library.episodeOf(channel)?.label;

enum _Zap { mine, similar }

class _Details extends StatefulWidget {
  const _Details({
    required this.session,
    required this.catalog,
    required this.channel,
    required this.onSearch,
  });

  final PlayerSession session;
  final Catalog catalog;
  final Channel channel;
  final VoidCallback onSearch;

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  late _Zap _zap = widget.catalog.favoriteChannels().isEmpty
      ? _Zap.similar
      : _Zap.mine;

  @override
  Widget build(BuildContext context) {
    final channel = widget.channel;
    final catalog = widget.catalog;
    final isVideo = catalog.isVideo(channel);
    final duration = isVideo ? catalog.durationOf(channel) : null;
    final episode = catalog.library.episodeOf(channel);
    final channels = switch (_zap) {
      _Zap.mine => catalog.favoriteChannels(),
      _Zap.similar => AvailabilityScope.of(
        context,
      ).shown(catalog.similarTo(channel)),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      catalog.library.showOf(channel)?.name ?? channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      isVideo
                          ? [
                              if (episode == null)
                                ...channel.categories.map(categoryLabel)
                              else
                                episode.label,
                              if (duration != null) videoLength(duration),
                            ].join(' · ')
                          : channelDetails(channel),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        color: ZColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              FavoriteButton(
                size: 32,
                isFavorite: catalog.isFavorite(channel),
                onPressed: () => catalog.toggleFavorite(channel),
              ),
            ],
          ),
        ),
        if (isVideo)
          Expanded(
            child: _MoreVideos(
              session: widget.session,
              catalog: catalog,
              video: channel,
            ),
          )
        else ...[
          ProgrammeSummary(channel: channel),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: _ZapTab(
                          label: 'Mes chaînes',
                          selected: _zap == _Zap.mine,
                          onTap: () => setState(() => _zap = _Zap.mine),
                        ),
                      ),
                      Flexible(
                        child: _ZapTab(
                          label: 'Similaires',
                          selected: _zap == _Zap.similar,
                          onTap: () => setState(() => _zap = _Zap.similar),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Rechercher',
                  iconSize: 28,
                  icon: const Icon(Icons.search),
                  onPressed: widget.onSearch,
                ),
              ],
            ),
          ),
          Expanded(
            child: channels.isEmpty
                ? Center(
                    child: Text(
                      _zap == _Zap.mine
                          ? 'Aucun favori pour l’instant.'
                          : 'Aucune chaîne similaire.',
                      style: const TextStyle(color: ZColors.muted),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.zero,
                    itemExtent: ChannelRow.height,
                    itemCount: channels.length,
                    itemBuilder: (_, index) => ChannelRow(
                      channel: channels[index],
                      active: channels[index].key == channel.key,
                      onTap: () => widget.session.open(channels[index]),
                    ),
                  ),
          ),
        ],
      ],
    );
  }
}

/// Les épisodes de la série, ou les vidéos de la même catégorie.
class _MoreVideos extends StatelessWidget {
  const _MoreVideos({
    required this.session,
    required this.catalog,
    required this.video,
  });

  final PlayerSession session;
  final Catalog catalog;
  final Channel video;

  @override
  Widget build(BuildContext context) {
    final library = catalog.library;
    final show = library.showOf(video);
    final current = library.episodeOf(video);
    final shelf = library.shelves
        .where(
          (s) =>
              s.items.any((i) => i is SingleVideo && i.video.key == video.key),
        )
        .firstOrNull;
    final (title, videos) = show != null
        ? (
            'Saison ${current!.season}',
            [
              for (final episode in show.episodes)
                if (episode.season == current.season) episode.video,
            ],
          )
        : (
            shelf == null ? '' : 'Dans ${shelf.name}',
            [
              for (final item in shelf?.items ?? const <LibraryItem>[])
                if (item is SingleVideo && item.video.key != video.key)
                  item.video,
            ],
          );
    if (videos.isEmpty) return const SizedBox.shrink();
    // Le même format que ce rayon dans l'onglet Vidéos.
    final poster = catalog.usesPosters(
      show == null ? shelf!.items : videos.map(SingleVideo.new),
    );
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 20),
      itemCount: videos.length + 1,
      itemBuilder: (_, index) => index == 0
          ? Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : VideoRow(
              video: videos[index - 1],
              catalog: catalog,
              poster: poster,
              active: videos[index - 1].key == video.key,
              onTap: () => session.open(videos[index - 1]),
            ),
    );
  }
}

class _ZapTab extends StatelessWidget {
  const _ZapTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 4,
              color: selected ? ZColors.lime : Colors.transparent,
            ),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 18,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : ZColors.muted,
          ),
        ),
      ),
    ),
  );
}
