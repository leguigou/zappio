import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_vlc_player/flutter_vlc_player.dart';

import 'diagnostics.dart';
import 'tracks.dart';

/// Langue et sous-titres de la vidéo en cours. Un choix fait pour une vidéo est
/// retrouvé dans les suivantes.
class TrackSelection extends ChangeNotifier {
  TrackSelection({String? audio, String? subtitles, this.onChosen})
    : _savedAudio = audio,
      _savedSubtitles = subtitles,
      _audioChoice = audio,
      _subtitlesChoice = subtitles;

  static const none = '-';

  final void Function(String? audio, String? subtitles)? onChosen;

  /// Choix qui vaut pour toutes les vidéos : le nom d'une piste dont la langue
  /// est connue, ou [none].
  String? _savedAudio;
  String? _savedSubtitles;

  /// Choix pour la vidéo en cours.
  String? _audioChoice;
  String? _subtitlesChoice;

  VlcPlayerController? _controller;
  List<Track> _audioTracks = const [];
  List<Track> _subtitleTracks = const [];
  int _audioTrack = -1;
  int _subtitleTrack = -1;

  /// Le choix a été transmis à VLC : ne plus y revenir.
  bool _audioApplied = false;
  bool _subtitlesApplied = false;

  /// Langues proposées, et numéro de celle que l'on entend.
  List<Track> get audioTracks => _audioTracks;
  int get audioTrack => _audioTrack;

  /// Sous-titres proposés, et numéro de ceux affichés, ou -1.
  List<Track> get subtitleTracks => _subtitleTracks;
  int get subtitleTrack => _subtitleTrack;

  /// Une autre vidéo commence : ce qui ne valait que pour la précédente est
  /// oublié.
  void startVideo() {
    _audioChoice = _savedAudio;
    _subtitlesChoice = _savedSubtitles;
  }

  /// Suit un nouveau lecteur, ou aucun.
  void attach(VlcPlayerController? controller) {
    _controller = controller;
    if (controller == null) return;
    _audioTracks = _subtitleTracks = const [];
    _audioTrack = _subtitleTrack = -1;
    _audioApplied = _subtitlesApplied = false;
  }

  void selectAudio(Track track) {
    _audioChoice = track.label;
    // « Piste 2 » ne voudrait rien dire pour une autre vidéo.
    if (track.language != null) {
      _savedAudio = track.label;
      onChosen?.call(_savedAudio, _savedSubtitles);
    }
    _applyAudio(track);
    notifyListeners();
  }

  /// `null` : aucun sous-titre.
  void selectSubtitles(Track? track) {
    _subtitlesChoice = track?.label ?? none;
    if (track == null || track.language != null) {
      _savedSubtitles = _subtitlesChoice;
      onChosen?.call(_savedAudio, _savedSubtitles);
    }
    _applySubtitles(track);
    notifyListeners();
  }

  void _applyAudio(Track track) {
    _audioApplied = true;
    if (_controller == null || track.id == _audioTrack) return;
    _audioTrack = track.id;
    journal.add('Langue : ${track.label}');
    unawaited(_controller!.setAudioTrack(track.id));
  }

  void _applySubtitles(Track? track) {
    _subtitlesApplied = true;
    final id = track?.id ?? -1;
    if (_controller == null || id == _subtitleTrack) return;
    _subtitleTrack = id;
    journal.add('Sous-titres : ${track?.label ?? 'aucun'}');
    unawaited(_controller!.setSpuTrack(id));
  }

  /// Demande à VLC ce que la vidéo propose, et y retrouve les choix faits. Des
  /// langues et des sous-titres peuvent arriver en cours de route.
  Future<void> refresh() async {
    final opened = _controller;
    final List<Track> audio, subtitles;
    final int audioTrack, subtitleTrack;
    try {
      audio = readTracks(await opened!.getAudioTracks());
      subtitles = readTracks(await opened.getSpuTracks());
      audioTrack = await opened.getAudioTrack() ?? -1;
      subtitleTrack = await opened.getSpuTrack() ?? -1;
    } on Object catch (e) {
      return journal.add('Pistes illisibles : $e');
    }
    if (_controller != opened) return;
    _audioTracks = audio;
    _subtitleTracks = subtitles;
    _audioTrack = audioTrack;
    _subtitleTrack = subtitleTrack;
    if (_audioChoice case final choice? when !_audioApplied) {
      final track = matchTrack(audio, choice);
      if (track != null) _applyAudio(track);
    }
    if (_subtitlesChoice case final choice?
        when !_subtitlesApplied && subtitles.isNotEmpty) {
      final track = matchTrack(subtitles, choice);
      if (track != null || choice == none) _applySubtitles(track);
    }
    notifyListeners();
  }
}
