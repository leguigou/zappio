import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/channel.dart';
import 'device.dart';
import 'diagnostics.dart';
import 'hls.dart';

/// Garde un direct sur le téléphone pendant une pause.
///
/// VLC ne sait pas le faire : après une pause, il reprend au direct. On
/// télécharge donc nous-mêmes les morceaux de vidéo, que VLC relit ensuite à
/// une adresse interne au téléphone, comme un seul flux continu.
class TimeShift extends ChangeNotifier {
  TimeShift({
    required this.source,
    required this.directory,
    this.height,
    http.Client? client,
    this.device = readDevice,
    this.limit = const Duration(minutes: 30),
  }) : _client = client ?? http.Client();

  final StreamSource source;

  /// Hauteur de l'image affichée, pour garder la même qualité.
  final int? height;

  /// Chaque pause y crée son propre dossier.
  final Directory directory;
  final http.Client _client;
  final Future<DeviceState?> Function() device;

  /// Durée maximale gardée en attente de lecture.
  final Duration limit;

  static const _timeout = Duration(seconds: 15);

  /// Sans nouveau morceau depuis ce délai, la chaîne est perdue.
  static const _patience = Duration(seconds: 60);

  /// Retard de VLC sur le direct (jusqu'à 15 secondes). On garde aussi ce qui
  /// a déjà été diffusé mais pas encore vu : mieux vaut revoir quelques
  /// secondes que d'en perdre.
  static const _playerDelay = Duration(seconds: 15);

  static const _freeToStart = 1000 * 1000 * 1000;
  static const _freeToContinue = 500 * 1000 * 1000;

  final _pieces = <_Piece>[];
  Directory? _folder;
  Duration _waiting = Duration.zero;
  HttpServer? _server;
  String? _stopped;
  bool _closed = false;
  var _change = Completer<void>();
  final _secret = List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  /// Une reprise est possible.
  bool get ready => _server != null && _waiting > Duration.zero;

  /// Pourquoi rien de plus n'est gardé, en clair.
  String? get stopped => _stopped;

  /// Adresse à donner à VLC. Le code au hasard écarte les autres applications
  /// du téléphone.
  Uri get url => Uri.parse('http://127.0.0.1:${_server!.port}/$_secret.ts');

  Future<void> start() async {
    try {
      await _record();
    } on UnsupportedStream catch (e) {
      journal.add('Pause du direct impossible : $e');
      _stop('Cette chaîne ne permet pas de longue pause');
    } on FileSystemException catch (e) {
      journal.add('Pause du direct : $e');
      _stop('Plus assez de place sur le téléphone');
    } on Exception catch (e) {
      if (_closed) return;
      journal.add('Pause du direct : $e');
      _stop('La connexion à la chaîne est perdue');
    }
  }

  Future<void> _record() async {
    if (!await _allowed(_freeToStart)) return;
    var address = source.url;
    var (text, base) = await _playlist(address);
    final variants = parseVariants(text, base);
    if (variants.isNotEmpty) {
      address = pickVariant(variants, height).url;
      (text, base) = await _playlist(address);
    }
    var playlist = parseSegments(text, base);
    if (_closed) return;
    await directory.create(recursive: true);
    final folder = _folder = await directory.createTemp('pause');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_closed) {
      server.close(force: true).ignore();
      return folder.delete(recursive: true).ignore();
    }
    _server = server..listen((request) => _serve(request).ignore());

    var last = _firstWanted(playlist) - 1;
    final silence = Stopwatch()..start();
    while (!_closed) {
      // La chaîne a redémarré sa numérotation.
      final newest = playlist.segments.lastOrNull?.number;
      if (newest != null && newest < last) {
        last = playlist.segments.first.number - 1;
      }
      for (final segment in playlist.segments) {
        if (segment.number <= last) continue;
        if (_waiting >= limit) {
          return _stop('Pause limitée à ${limit.inMinutes} minutes');
        }
        if (!await _allowed(_freeToContinue)) return;
        final List<int> bytes;
        try {
          bytes = await _get(segment.url);
        } on Exception catch (e) {
          if (_closed) return;
          journal.add('Morceau perdu : $e');
          // Il sera redemandé tant que la chaîne le propose.
          break;
        }
        // Chaque paquet MPEG-TS commence par cet octet.
        if (bytes.isEmpty || bytes.first != 0x47) {
          throw const UnsupportedStream('format vidéo inconnu');
        }
        if (_closed) return;
        final file = File('${folder.path}/${_pieces.length}.ts');
        await file.writeAsBytes(bytes);
        _pieces.add(_Piece(file, segment.duration));
        _waiting += segment.duration;
        last = segment.number;
        silence.reset();
        _changed();
      }
      if (playlist.ended) return _stop('La diffusion est terminée');
      if (silence.elapsed > _patience) {
        return _stop('La connexion à la chaîne est perdue');
      }
      await _sleep(playlist.target ~/ 2);
      if (_closed) return;
      try {
        (text, base) = await _playlist(address);
        playlist = parseSegments(text, base);
      } on UnsupportedStream {
        rethrow;
      } on Exception catch (e) {
        if (!_closed) journal.add('Pause du direct, nouvel essai : $e');
      }
    }
  }

  /// Premier morceau à garder : celui que VLC était en train de montrer, ou
  /// juste avant.
  static int _firstWanted(HlsPlaylist playlist) {
    final wanted = _playerDelay + playlist.target;
    var total = Duration.zero;
    for (final segment in playlist.segments.reversed) {
      total += segment.duration;
      if (total >= wanted) return segment.number;
    }
    return playlist.segments.firstOrNull?.number ?? 0;
  }

  Future<bool> _allowed(int freeBytes) async {
    final state = await device();
    if (_closed) return false;
    if (state == null || !state.wifi) {
      journal.add('Pause sans copie, connexion : ${state?.network}');
      _stop('Longue pause disponible en Wi-Fi seulement');
      return false;
    }
    if (state.freeBytes < freeBytes) {
      _stop('Plus assez de place sur le téléphone');
      return false;
    }
    return true;
  }

  Future<(String, Uri)> _playlist(Uri url) async {
    final response = await _send(url);
    final text = utf8.decode(
      await _read(response, 4 * 1024 * 1024),
      allowMalformed: true,
    );
    if (!text.trimLeft().startsWith('#EXTM3U')) {
      throw const UnsupportedStream('ce n’est pas un flux HLS');
    }
    return (
      text,
      switch (response) {
        http.BaseResponseWithUrl(:final url) => url,
        _ => url,
      },
    );
  }

  Future<List<int>> _get(Uri url) async =>
      _read(await _send(url), 64 * 1024 * 1024);

  /// Un flux vidéo sans fin remplirait la mémoire : on s'arrête à [max].
  static Future<List<int>> _read(
    http.StreamedResponse response,
    int max,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_timeout)) {
      bytes.add(chunk);
      if (bytes.length > max) {
        throw const UnsupportedStream('ce n’est pas un flux HLS');
      }
    }
    return bytes.takeBytes();
  }

  Future<http.StreamedResponse> _send(Uri url) async {
    final request = http.Request('GET', url)
      ..headers['User-Agent'] = source.userAgent ?? 'VLC/3.0.21 LibVLC/3.0.21';
    if (source.referrer != null) request.headers['Referer'] = source.referrer!;
    final response = await _client.send(request).timeout(_timeout);
    if (response.statusCode != 200) {
      response.stream.listen(null).cancel().ignore();
      throw http.ClientException('code ${response.statusCode}', url);
    }
    return response;
  }

  /// Donne les morceaux à la suite, au rythme où VLC les lit, puis attend les
  /// suivants.
  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path != '/$_secret.ts') {
      response.statusCode = HttpStatus.notFound;
      return response.close();
    }
    // Sinon la fin de chaque morceau attendrait le suivant.
    response.bufferOutput = false;
    response.headers.contentType = ContentType('video', 'mp2t');
    var index = _pieces.indexWhere((piece) => !piece.deleted);
    if (index < 0) index = _pieces.length;
    try {
      while (!_closed) {
        if (index < _pieces.length) {
          final piece = _pieces[index];
          await response.addStream(piece.file.openRead());
          await response.flush();
          if (!piece.served) {
            piece.served = true;
            _waiting -= piece.duration;
          }
          // Garde un peu d'avance, au cas où VLC redemande le début.
          if (index >= 3) await _pieces[index - 3].delete();
          index++;
        } else if (_stopped != null) {
          break;
        } else {
          await _change.future;
        }
      }
      await response.close();
    } on Exception catch (e) {
      // VLC a fermé la connexion.
      debugPrint('Pause du direct : $e');
    }
  }

  void _stop(String reason) {
    if (_closed || _stopped != null) return;
    _stopped = reason;
    journal.add('Pause du direct : $reason');
    _changed();
  }

  void _changed() {
    _wake();
    notifyListeners();
  }

  void _wake() {
    _change.complete();
    _change = Completer();
  }

  Future<void> _sleep(Duration duration) async {
    final end = Completer<void>();
    final timer = Timer(duration, end.complete);
    await Future.any([end.future, _change.future]);
    timer.cancel();
  }

  /// Arrête tout et efface la copie.
  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _client.close();
    _server?.close(force: true).ignore();
    _wake();
    _folder?.delete(recursive: true).ignore();
    super.dispose();
  }
}

class _Piece {
  _Piece(this.file, this.duration);

  final File file;
  final Duration duration;
  bool served = false;
  bool deleted = false;

  Future<void> delete() async {
    if (deleted) return;
    deleted = true;
    await file.delete();
  }
}
