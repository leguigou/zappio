import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/channel.dart';
import 'hls.dart';

/// Aucune qualité de ce flux ne contient d'image lisible.
class NoPicture implements Exception {
  const NoPicture();
}

/// Certaines chaînes envoient une image illisible dans une partie de leurs
/// qualités : VLC joue alors le son sur un écran noir, sans rien signaler.
///
/// Renvoie l'adresse de la meilleure qualité lisible, ou `null` s'il n'y a rien
/// à changer. Lève [NoPicture] si aucune ne l'est. Une chaîne saine ne coûte
/// que le début d'un morceau de vidéo.
Future<Uri?> findPicture(
  StreamSource source,
  StreamQuality quality, {
  http.Client? client,
}) async {
  final web = client ?? http.Client();
  try {
    final probe = _Probe(web, source);
    final (text, base) = await probe.playlist(source.url);
    final variants = parseVariants(text, base);
    if (variants.isEmpty) {
      if (await probe.hasPicture(source.url) == false) throw const NoPicture();
      return null;
    }
    // Ouvrir une seule qualité ferait perdre le son.
    if (variants.any((v) => v.separateAudio)) return null;

    final [first, ...others] = _inOrder(variants, quality);
    if (await probe.hasPicture(first.url, quick: true) != false) return null;
    for (final variant in others) {
      if (await probe.hasPicture(variant.url, quick: true) ?? false) {
        return variant.url;
      }
    }
    // Avant de condamner la chaîne, on lit les morceaux en entier.
    if (await probe.hasPicture(first.url) == false) throw const NoPicture();
    return null;
  } finally {
    if (client == null) web.close();
  }
}

/// La qualité que VLC choisit d'après [StreamQuality.vlcOptions], puis celles
/// à essayer ensuite.
List<HlsVariant> _inOrder(List<HlsVariant> variants, StreamQuality quality) {
  final sorted = [...variants]
    ..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
  if (quality == StreamQuality.low) return sorted.reversed.toList();
  if (quality != StreamQuality.medium) return sorted;
  bool allowed(HlsVariant v) => (v.height ?? 0) <= StreamQuality.mediumHeight;
  return [
    ...sorted.where(allowed),
    ...sorted.where((v) => !allowed(v)).toList().reversed,
  ];
}

class _Probe {
  _Probe(this.client, this.source);

  static const _timeout = Duration(seconds: 10);
  static const _maxPlaylist = 4 * 1024 * 1024;
  static const _maxSegment = 16 * 1024 * 1024;

  /// La description de l'image est au tout début du morceau.
  static const _quickLimit = 256 * 1024;

  final http.Client client;
  final StreamSource source;

  Future<http.StreamedResponse> _send(Uri url) async {
    final request = http.Request('GET', url)
      ..headers['User-Agent'] = source.userAgent ?? 'VLC/3.0.21 LibVLC/3.0.21';
    if (source.referrer != null) request.headers['Referer'] = source.referrer!;
    final response = await client.send(request).timeout(_timeout);
    if (response.statusCode != 200) {
      response.stream.listen(null).cancel().ignore();
      throw http.ClientException('code ${response.statusCode}', url);
    }
    return response;
  }

  Future<(String, Uri)> playlist(Uri url) async {
    final response = await _send(url);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(_timeout)) {
      bytes.add(chunk);
      if (bytes.length > _maxPlaylist) {
        throw const UnsupportedStream('ce n’est pas un flux HLS');
      }
    }
    return (
      utf8.decode(bytes.takeBytes(), allowMalformed: true),
      switch (response) {
        http.BaseResponseWithUrl(:final url) => url,
        _ => url,
      },
    );
  }

  /// `null` si rien ne permet de conclure. Une réponse négative est vérifiée
  /// sur deux morceaux, dont [quick] ne lit que le début.
  Future<bool?> hasPicture(Uri url, {bool quick = false}) async {
    final (text, base) = await playlist(url);
    final segments = parseSegments(text, base).segments.reversed;
    bool? result;
    for (final segment in segments.take(2)) {
      result = await _segmentHasPicture(
        segment.url,
        quick ? _quickLimit : _maxSegment,
      );
      if (result != false) return result;
    }
    return result;
  }

  Future<bool?> _segmentHasPicture(Uri url, int limit) async {
    final response = await _send(url);
    final finder = PictureFinder();
    var length = 0;
    await for (final chunk in response.stream.timeout(_timeout)) {
      finder.add(chunk);
      length += chunk.length;
      if (finder.found || finder.unknown || length >= limit) break;
    }
    return finder.result;
  }
}

/// Cherche, dans un morceau MPEG-TS, la description de l'image H.264 (« SPS »)
/// sans laquelle aucun lecteur ne peut l'afficher.
class PictureFinder {
  static const _packet = 188;
  static const _h264 = 0x1b;

  Uint8List _rest = Uint8List(0);
  int? _tablePid;
  int? _videoPid;
  int _last = -1;
  bool _hasVideo = false;

  bool found = false;

  /// Format inconnu ou protégé : on ne peut rien en dire.
  bool unknown = false;

  bool? get result => found
      ? true
      : unknown || !_hasVideo
      ? null
      : false;

  void add(List<int> chunk) {
    final data = Uint8List(_rest.length + chunk.length)
      ..setAll(0, _rest)
      ..setAll(_rest.length, chunk);
    var start = 0;
    while (start + _packet <= data.length && !found && !unknown) {
      _read(Uint8List.sublistView(data, start, start + _packet));
      start += _packet;
    }
    _rest = data.sublist(start);
  }

  void _read(Uint8List packet) {
    if (packet[0] != 0x47) {
      unknown = true;
      return;
    }
    final begins = packet[1] & 0x40 != 0;
    final pid = (packet[1] & 0x1f) << 8 | packet[2];
    if (packet[3] & 0x10 == 0) return;
    var at = 4;
    if (packet[3] & 0x20 != 0) at += 1 + packet[4];
    if (at >= _packet) return;

    if (pid == _videoPid) {
      if (packet[3] & 0xc0 != 0) {
        unknown = true;
        return;
      }
      _hasVideo = true;
      for (; at < _packet; at++) {
        _last = (_last << 8 | packet[at]) & 0xffffffff;
        // Repère « 00 00 01 », puis le type : 7 pour la description.
        if (_last & 0xffffff00 == 0x100 && _last & 0x1f == 7) {
          found = true;
          return;
        }
      }
    } else if (begins && (pid == 0 || pid == _tablePid)) {
      at += 1 + packet[at];
      if (at + 12 > _packet) return;
      final length = (packet[at + 1] & 0x0f) << 8 | packet[at + 2];
      // Les quatre derniers octets sont une somme de contrôle.
      final end = (at + 3 + length - 4).clamp(0, _packet);
      pid == 0
          ? _readPrograms(packet, at + 8, end)
          : _readStreams(packet, at, end);
    }
  }

  void _readPrograms(Uint8List packet, int from, int end) {
    for (var i = from; i + 4 <= end; i += 4) {
      // Le programme 0 désigne autre chose qu'une chaîne.
      if (packet[i] == 0 && packet[i + 1] == 0) continue;
      _tablePid = (packet[i + 2] & 0x1f) << 8 | packet[i + 3];
      return;
    }
  }

  void _readStreams(Uint8List packet, int at, int end) {
    if (_videoPid != null) return;
    var i = at + 12 + ((packet[at + 10] & 0x0f) << 8 | packet[at + 11]);
    while (i + 5 <= end) {
      if (packet[i] == _h264) {
        _videoPid = (packet[i + 1] & 0x1f) << 8 | packet[i + 2];
        return;
      }
      i += 5 + ((packet[i + 3] & 0x0f) << 8 | packet[i + 4]);
    }
    // Radio, ou image dans un autre format.
    unknown = true;
  }
}
