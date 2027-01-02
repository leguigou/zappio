import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/player/picture_check.dart';

/// Un paquet MPEG-TS, complété à 188 octets.
List<int> _packet(int pid, List<int> payload) => [
  0x47,
  0x40 | pid >> 8,
  pid & 0xff,
  0x10,
  ...payload,
  ...List.filled(184 - payload.length, 0xff),
];

/// Un morceau avec une vidéo du format [type], dont les images commencent par
/// les blocs [units].
Uint8List _segment(List<int> units, {int type = 0x1b}) => Uint8List.fromList([
  ..._packet(0, [0, 0, 0xb0, 13, 0, 1, 0xc1, 0, 0, 0, 1, 0xe0, 32, 0, 0, 0, 0]),
  ..._packet(32, [
    ...[0, 2, 0xb0, 23, 0, 1, 0xc1, 0, 0, 0xe0, 33, 0xf0, 0],
    ...[0x0f, 0xe0, 34, 0xf0, 0],
    ...[type, 0xe0, 33, 0xf0, 0],
    ...[0, 0, 0, 0],
  ]),
  for (final unit in units) ..._packet(33, [0, 0, 1, unit, 1, 2, 3]),
]);

final _good = _segment([9, 0x67, 0x68, 0x65]);
final _bad = _segment([9, 1, 9, 1]);

void main() {
  final asked = <String>[];

  /// Un flux à trois qualités, dont chaque morceau est donné par [segments].
  Future<Uri?> check(
    Map<String, Uint8List> segments, [
    StreamQuality quality = StreamQuality.auto,
  ]) {
    asked.clear();
    return findPicture(
      StreamSource(name: 'TV', url: Uri.parse('https://a.invalid/m.m3u8')),
      quality,
      client: MockClient((request) async {
        final file = request.url.pathSegments.last;
        asked.add(file);
        final name = file.split('.').first;
        if (file.endsWith('.ts')) {
          return http.Response.bytes(segments[name]!, 200);
        }
        return http.Response(
          name == 'm'
              ? '#EXTM3U\n'
                    '#EXT-X-STREAM-INF:BANDWIDTH=300,RESOLUTION=640x360\nlow.m3u8\n'
                    '#EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=1920x1080\nhigh.m3u8\n'
                    '#EXT-X-STREAM-INF:BANDWIDTH=600,RESOLUTION=1280x720\nmid.m3u8\n'
              : '#EXTM3U\n#EXTINF:2,\n$name.ts\n#EXTINF:2,\n$name.ts\n',
          200,
        );
      }),
    );
  }

  test('une chaîne saine ne demande qu’un morceau', () async {
    expect(await check({'high': _good}), isNull);
    expect(asked, ['m.m3u8', 'high.m3u8', 'high.ts']);
    expect(await check({'mid': _good}, StreamQuality.medium), isNull);
    expect(await check({'low': _good}, StreamQuality.low), isNull);
  });

  test('passe à la meilleure qualité qui a une image', () async {
    final url = await check({'high': _bad, 'mid': _bad, 'low': _good});
    expect(url?.pathSegments.last, 'low.m3u8');
  });

  test('aucune image nulle part', () {
    expect(
      check({'high': _bad, 'mid': _bad, 'low': _bad}),
      throwsA(isA<NoPicture>()),
    );
  });

  test('dans le doute, ne change rien', () async {
    // Autre format vidéo, puis autre conteneur.
    expect(
      await check({
        'high': _segment([9, 1], type: 0x24),
      }),
      isNull,
    );
    expect(await check({'high': Uint8List(400)}), isNull);
  });

  test('reconnaît la description coupée entre deux arrivées', () {
    final finder = PictureFinder();
    for (final byte in _good) {
      finder.add([byte]);
    }
    expect(finder.result, isTrue);
  });
}
