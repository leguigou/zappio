import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/channel.dart';
import 'hls.dart';

const _timeout = Duration(seconds: 10);
const _maxPlaylist = 4 * 1024 * 1024;
const _videos = {
  'mp4',
  'm4v',
  'mkv',
  'avi',
  'mov',
  'webm',
  'wmv',
  'mpg',
  'vid',
};
const _sounds = {'mp3', 'm4a'};

String _extension(Uri url) => url.path.split('.').last.toLowerCase();

/// L'adresse est celle d'un fichier vidéo.
bool hasVideoExtension(Uri url) => _videos.contains(_extension(url));

/// [source] est une vidéo enregistrée, avec un début et une fin, et non un
/// direct. Dans le doute, c'est un direct.
///
/// La durée donnée par VLC ne suffit pas : certains directs annoncent celle des
/// dernières minutes gardées par le serveur.
Future<bool> isRecorded(StreamSource source, {http.Client? client}) async {
  final url = source.url;
  if (hasVideoExtension(url) || _sounds.contains(_extension(url))) return true;
  if (!url.isScheme('http') && !url.isScheme('https')) return false;
  final web = client ?? http.Client();
  try {
    var address = url;
    // La playlist, puis celle d'une qualité.
    for (var step = 0; step < 2; step++) {
      final request = http.Request(
        'GET',
        address,
      )..headers['User-Agent'] = source.userAgent ?? 'VLC/3.0.21 LibVLC/3.0.21';
      if (source.referrer != null) {
        request.headers['Referer'] = source.referrer!;
      }
      final response = await web.send(request).timeout(_timeout);
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(_timeout)) {
        bytes.addAll(chunk);
        // Une playlist est un texte, qui commence par « # ».
        if (bytes.first != 0x23 && bytes.first != 0xEF) break;
        if (bytes.length > _maxPlaylist) return false;
      }
      if (response.statusCode != 200 || bytes.isEmpty) return false;
      if (bytes.first != 0x23 && bytes.first != 0xEF) {
        // Un direct n'a pas de taille, un fichier si.
        final type = response.headers['content-type'] ?? '';
        return (response.contentLength ?? 0) > 0 && !type.startsWith('text/');
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      if (text.contains('#EXT-X-ENDLIST')) return true;
      final base = switch (response) {
        http.BaseResponseWithUrl(:final url) => url,
        _ => address,
      };
      final variants = parseVariants(text, base);
      if (variants.isEmpty) return false;
      address = variants.first.url;
    }
    return false;
  } finally {
    if (client == null) web.close();
  }
}
