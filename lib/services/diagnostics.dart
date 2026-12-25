import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/channel.dart';

/// Journal de lecture, gardé en mémoire seulement.
final journal = Journal();

class Journal {
  static const _max = 200;

  final _lines = <String>[];

  List<String> get lines => List.unmodifiable(_lines);

  void add(String message) {
    final time = DateTime.now().toIso8601String().substring(11, 23);
    _lines.add('$time  $message');
    if (_lines.length > _max) _lines.removeAt(0);
  }

  void clear() => _lines.clear();
}

final _url = RegExp(r'''https?://[^\s"'<>]+''');

/// Raccourcit les adresses : celles d'un abonnement contiennent souvent
/// l'identifiant et le mot de passe.
String redact(String text) => text.replaceAllMapped(_url, (match) {
  final url = Uri.tryParse(match[0]!);
  if (url == null) return '(adresse masquée)';
  final file = url.pathSegments.lastOrNull ?? '';
  return '${url.scheme}://${url.host}/…/$file';
});

/// Résultat du contrôle d'un flux.
class StreamCheck {
  const StreamCheck({
    required this.verdict,
    required this.steps,
    this.reachable = false,
  });

  /// Explication en clair.
  final String verdict;
  final List<String> steps;

  /// Le flux répond : la panne vient alors du lecteur.
  final bool reachable;
}

/// Demande le flux comme le ferait le lecteur, étape par étape : la playlist,
/// la qualité, puis un morceau de vidéo.
Future<StreamCheck> checkStream(
  StreamSource source, {
  http.Client? client,
}) async {
  final steps = <String>[];
  final web = client ?? http.Client();
  StreamCheck result(String verdict, {bool reachable = false}) =>
      StreamCheck(verdict: verdict, steps: steps, reachable: reachable);
  try {
    var url = source.url;
    // Playlist, qualité, morceau : trois demandes suffisent.
    for (var step = 1; step <= 3; step++) {
      final watch = Stopwatch()..start();
      final request = http.Request(
        'GET',
        url,
      )..headers['User-Agent'] = source.userAgent ?? 'VLC/3.0.21 LibVLC/3.0.21';
      if (source.referrer != null) {
        request.headers['Referer'] = source.referrer!;
      }
      final response = await web
          .send(request)
          .timeout(const Duration(seconds: 10));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 10),
      )) {
        bytes.addAll(chunk);
        // Un direct ne finit jamais, et il ne s'agit que d'un essai.
        if (bytes.length >= 512 * 1024 || watch.elapsed.inSeconds >= 10) break;
      }
      final kilobytes = bytes.length / 1024;
      steps.add(
        '$step. $url → code ${response.statusCode}, '
        '${response.headers['content-type'] ?? 'type inconnu'}, '
        '${kilobytes.toStringAsFixed(1)} Ko en ${watch.elapsedMilliseconds} ms',
      );
      final code = response.statusCode;
      if (code != 200 && code != 206) return result(_explain(code));

      final start = utf8.decode(
        bytes.take(4096).toList(),
        allowMalformed: true,
      );
      if (!start.trimLeft().startsWith('#EXTM3U')) {
        if (bytes.isEmpty) return result('Le serveur répond, mais sans vidéo.');
        if (start.trimLeft().startsWith('<')) {
          return result(
            'Le serveur renvoie une page web au lieu de la vidéo : la chaîne '
            'a sans doute été arrêtée.',
          );
        }
        return result(
          'Le flux répond bien. Le problème vient probablement du lecteur : '
          'copiez ce rapport pour l’analyser.',
          reachable: true,
        );
      }
      final next = const LineSplitter()
          .convert(utf8.decode(bytes, allowMalformed: true))
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .firstOrNull;
      if (next == null) {
        return result('La chaîne ne diffuse rien en ce moment.');
      }
      final base = switch (response) {
        http.BaseResponseWithUrl(:final url) => url,
        _ => url,
      };
      url = base.resolve(next);
    }
    return result('Le flux est trop imbriqué pour être contrôlé.');
  } on TimeoutException {
    steps.add('Pas de réponse en 10 secondes.');
    return result('Le serveur de la chaîne ne répond pas.');
  } on Exception catch (e) {
    steps.add('$e');
    return result(
      'Le serveur de la chaîne est injoignable. Il est arrêté, ou bloqué par '
      'votre connexion.',
    );
  } finally {
    if (client == null) web.close();
  }
}

String _explain(int code) => switch (code) {
  401 || 403 || 451 =>
    'Le serveur refuse l’accès (code $code) : chaîne réservée à un pays ou à '
        'des abonnés.',
  404 || 410 => 'Cette adresse n’existe plus (code $code).',
  >= 500 => 'Le serveur de la chaîne est en panne (code $code).',
  _ => 'Le serveur a répondu de façon inattendue (code $code).',
};

/// Derniers messages de VLC. Android ne donne à une application que les siens.
Future<String> readSystemLog() async {
  if (!Platform.isAndroid) return '';
  try {
    final result = await Process.run('logcat', [
      '-d',
      '-t',
      '4000',
      '-v',
      'time',
    ]).timeout(const Duration(seconds: 5));
    return withoutDisplayNoise('${result.stdout}');
  } on Exception catch (e) {
    return 'Journal d’Android illisible : $e';
  }
}

/// Messages d'affichage d'Android, écrits à chaque image : ils noient ceux de
/// VLC.
final _displayNoise = RegExp(
  r'^\S+ \S+ \w/(VRI\[|SV\[|SurfaceView|SurfaceComposerClient|Surface |'
  r'BLASTBufferQueue|HWUI|Insets|InputMethod|InputTransport|Ime|Choreographer)',
);

/// Garde les [keep] derniers messages utiles du journal d'Android.
String withoutDisplayNoise(String log, {int keep = 400}) {
  final lines = log
      .trim()
      .split('\n')
      .where((line) => !_displayNoise.hasMatch(line))
      .toList();
  return lines.skip(max(0, lines.length - keep)).join('\n');
}
