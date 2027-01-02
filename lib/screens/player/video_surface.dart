import 'dart:async';

import 'package:flutter_vlc_player/flutter_vlc_player.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/channel.dart';
import '../../scope.dart';
import '../../services/labels.dart';
import '../../services/player/player_session.dart';
import '../../services/player/system_volume.dart';
import '../../theme.dart';
import '../../widgets/short_text.dart';
import '../../widgets/video_progress.dart';
import '../../widgets/volume_cone.dart';
import '../quality_sheet.dart';
import '../tracks_sheet.dart';
import 'video_buttons.dart';
import 'video_offers.dart';

class VideoSurface extends StatefulWidget {
  const VideoSurface({
    super.key,
    required this.session,
    required this.channel,
    required this.onDiagnostic,
    required this.onPictureInPicture,
  });

  final PlayerSession session;
  final Channel channel;
  final VoidCallback onDiagnostic;
  final VoidCallback onPictureInPicture;

  @override
  State<VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<VideoSurface> {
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
  void didUpdateWidget(VideoSurface oldWidget) {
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
                  style: const TextStyle(shadows: videoShadow),
                ),
              ),
            if (_volume case final volume? when !mini)
              IgnorePointer(
                child: VolumeCone(volume: session.muted ? 0 : volume),
              ),
            if (session.next case final next? when !mini)
              NextOffer(session: session, next: next),
            if (!mini && session.canUpgrade && session.next == null)
              UpgradeOffer(session: session)
            else if (!mini && session.notice != null && session.next == null)
              VideoBanner(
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
              VideoButton(
                fullscreen ? 'Quitter le plein écran' : 'Réduire',
                fullscreen ? Icons.arrow_back : Icons.keyboard_arrow_down,
                size: 30,
                onPressed: () => session.setMode(
                  fullscreen ? PlayerMode.expanded : PlayerMode.mini,
                ),
              ),
              Expanded(
                child: fullscreen
                    ? ShortText(
                        [
                          context.catalog.library.titleOf(widget.channel),
                          ?context.catalog.library
                              .episodeOf(widget.channel)
                              ?.label,
                        ].join(' · '),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          shadows: videoShadow,
                        ),
                      )
                    : const SizedBox(),
              ),
              if (!started || session.debug)
                VideoButton(
                  'Diagnostic',
                  Icons.troubleshoot,
                  onPressed: widget.onDiagnostic,
                ),
              if (started)
                VideoButton(
                  'Sous-titres et langue',
                  Icons.subtitles_outlined,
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
                    PlayButton(session: session, size: 32),
                    VideoButton(
                      session.muted ? 'Remettre le son' : 'Couper le son',
                      session.muted ? Icons.volume_off : Icons.volume_up,
                      onPressed: session.toggleMute,
                    ),
                  ],
                  const Spacer(),
                  if (started)
                    VideoButton(
                      'Fenêtre flottante',
                      Icons.picture_in_picture_alt,
                      size: 26,
                      onPressed: widget.onPictureInPicture,
                    ),
                  // Aussi pendant l'attente ou en panne : c'est là qu'on veut
                  // essayer une autre qualité.
                  _QualityButton(session: session),
                  VideoButton(
                    fullscreen ? 'Quitter le plein écran' : 'Plein écran',
                    fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                    size: 32,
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

  Widget _seekButton(int seconds, IconData icon, String tooltip) => VideoButton(
    tooltip,
    icon,
    size: 40,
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
          if (notes.isNotEmpty) Text(notes, style: ZText.muted),
          FilledButton(
            onPressed: session.retry,
            child: const Text('Réessayer'),
          ),
        ],
      ),
    );
  }
}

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
