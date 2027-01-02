/// Lecture des playlists HLS (`.m3u8`), limitée à ce qu'il faut pour garder un
/// direct pendant une pause.
library;

/// Ce flux ne peut pas être recopié tel quel.
class UnsupportedStream implements Exception {
  const UnsupportedStream(this.reason);
  final String reason;

  @override
  String toString() => reason;
}

class HlsVariant {
  const HlsVariant({
    required this.url,
    required this.bandwidth,
    this.height,
    this.separateAudio = false,
  });

  final Uri url;
  final int bandwidth;
  final int? height;

  /// Le son est dans un autre flux.
  final bool separateAudio;
}

class HlsSegment {
  const HlsSegment({
    required this.number,
    required this.url,
    required this.duration,
  });

  /// Numéro donné par la chaîne : il augmente de un à chaque morceau.
  final int number;
  final Uri url;
  final Duration duration;
}

class HlsPlaylist {
  const HlsPlaylist({
    required this.segments,
    required this.target,
    required this.ended,
  });

  final List<HlsSegment> segments;

  /// Durée maximale d'un morceau.
  final Duration target;
  final bool ended;
}

final _attribute = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');

Map<String, String> _attributes(String line) => {
  for (final match in _attribute.allMatches(line.substring(line.indexOf(':'))))
    match[1]!: match[2]!.replaceAll('"', ''),
};

Iterable<String> _lines(String text) =>
    text.split('\n').map((line) => line.trim()).where((l) => l.isNotEmpty);

/// Les qualités proposées, ou une liste vide si [text] donne directement les
/// morceaux de vidéo.
List<HlsVariant> parseVariants(String text, Uri base) {
  final audioGroups = <String>{};
  final streams = <(Map<String, String>, Uri)>[];
  Map<String, String>? pending;
  for (final line in _lines(text)) {
    if (line.startsWith('#EXT-X-MEDIA:')) {
      final media = _attributes(line);
      if (media['TYPE'] == 'AUDIO' && media['URI'] != null) {
        audioGroups.add(media['GROUP-ID'] ?? '');
      }
    } else if (line.startsWith('#EXT-X-STREAM-INF:')) {
      pending = _attributes(line);
    } else if (!line.startsWith('#') && pending != null) {
      streams.add((pending, base.resolve(line)));
      pending = null;
    }
  }
  return [
    for (final (info, url) in streams)
      HlsVariant(
        url: url,
        bandwidth: int.tryParse(info['BANDWIDTH'] ?? '') ?? 0,
        height: int.tryParse(info['RESOLUTION']?.split('x').last ?? ''),
        separateAudio: audioGroups.contains(info['AUDIO']),
      ),
  ];
}

/// La qualité la plus proche de l'image affichée. À hauteur égale, la
/// meilleure.
HlsVariant pickVariant(List<HlsVariant> variants, int? height) {
  final usable = variants.where((v) => !v.separateAudio).toList();
  if (usable.isEmpty) {
    throw const UnsupportedStream('son et image séparés');
  }
  int distance(HlsVariant v) =>
      height == null || v.height == null ? 0 : (v.height! - height).abs();
  return usable.reduce((a, b) {
    final order = distance(a).compareTo(distance(b));
    if (order != 0) return order < 0 ? a : b;
    return a.bandwidth >= b.bandwidth ? a : b;
  });
}

HlsPlaylist parseSegments(String text, Uri base) {
  final segments = <HlsSegment>[];
  var number = 0;
  var target = const Duration(seconds: 6);
  var ended = false;
  Duration? duration;
  for (final line in _lines(text)) {
    final value = line.substring(line.indexOf(':') + 1);
    if (line.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
      number = int.tryParse(value) ?? 0;
    } else if (line.startsWith('#EXT-X-TARGETDURATION:')) {
      target = _seconds(value) ?? target;
    } else if (line.startsWith('#EXT-X-ENDLIST')) {
      ended = true;
    } else if (line.startsWith('#EXT-X-KEY:')) {
      if (_attributes(line)['METHOD'] != 'NONE') {
        throw const UnsupportedStream('flux chiffré');
      }
    } else if (line.startsWith('#EXT-X-MAP:')) {
      throw const UnsupportedStream('format fMP4');
    } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
      throw const UnsupportedStream('morceaux dans un seul fichier');
    } else if (line.startsWith('#EXTINF:')) {
      duration = _seconds(value.split(',').first) ?? target;
    } else if (!line.startsWith('#') && duration != null) {
      segments.add(
        HlsSegment(
          number: number++,
          url: base.resolve(line),
          duration: duration,
        ),
      );
      duration = null;
    }
  }
  return HlsPlaylist(segments: segments, target: target, ended: ended);
}

Duration? _seconds(String text) {
  final value = double.tryParse(text.trim());
  if (value == null || !value.isFinite || value < 0) return null;
  return Duration(milliseconds: (value * 1000).round());
}
