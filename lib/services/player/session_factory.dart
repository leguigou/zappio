import 'dart:io';

import '../availability.dart';
import '../catalog/catalog.dart';
import 'picture_check.dart';
import 'player_session.dart';
import 'time_shift.dart';
import 'video_check.dart';

/// Le lecteur, relié au catalogue. Commun au téléphone et à la télé.
///
/// [pauses] reçoit les directs en pause.
PlayerSession newSession({
  required Catalog catalog,
  required Availability availability,
  required Directory pauses,
}) => PlayerSession(
  onOpened: catalog.addRecent,
  quality: catalog.user.quality,
  onQualityChanged: catalog.user.saveQuality,
  debug: catalog.debug,
  findPicture: findPicture,
  onStarted: availability.played,
  onFailed: availability.failed,
  isRecorded: isRecorded,
  savedPosition: catalog.positionOf,
  onPosition: catalog.savePosition,
  savedAudio: catalog.user.audioChoice,
  savedSubtitles: catalog.user.subtitlesChoice,
  onTracksChosen: catalog.user.saveTracks,
  onVideo: catalog.saveDuration,
  onWatched: catalog.addWatched,
  nextOf: (video) => catalog.library.next(video)?.video,
  newTimeShift: (source, height) =>
      TimeShift(source: source, height: height, directory: pauses),
);
