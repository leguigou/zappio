import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/player/video_check.dart';

void main() {
  final asked = <String>[];

  Future<bool> check(String address) => isRecorded(
    StreamSource(name: 'V', url: Uri.parse(address)),
    client: MockClient.streaming((request, _) async {
      asked.add(request.url.path);
      http.StreamedResponse text(String body) =>
          http.StreamedResponse(Stream.value(body.codeUnits), 200);
      return switch (request.url.path) {
        '/direct.m3u8' => text('#EXTM3U\n#EXTINF:4,\n1.ts\n'),
        '/film.m3u8' => text('#EXTM3U\n#EXTINF:4,\n1.ts\n#EXT-X-ENDLIST\n'),
        '/qualites.m3u8' => text(
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nfilm.m3u8\n',
        ),
        '/fichier' => http.StreamedResponse(
          Stream.value([0x47, 0, 0]),
          200,
          contentLength: 3,
        ),
        // Un direct continu ne s'arrête jamais.
        '/continu' => http.StreamedResponse(
          Stream.periodic(const Duration(milliseconds: 1), (_) => [0x47]),
          200,
        ),
        '/page' => http.StreamedResponse(
          Stream.value('<html>'.codeUnits),
          200,
          contentLength: 6,
          headers: {'content-type': 'text/html'},
        ),
        _ => http.StreamedResponse(const Stream.empty(), 404),
      };
    }),
  );

  test('distingue une vidéo d’un direct', () async {
    expect(await check('https://a.invalid/film.m3u8'), isTrue);
    expect(await check('https://a.invalid/qualites.m3u8'), isTrue);
    expect(await check('https://a.invalid/fichier'), isTrue);
    expect(await check('https://a.invalid/direct.m3u8'), isFalse);
    expect(await check('https://a.invalid/continu'), isFalse);
    expect(await check('https://a.invalid/page'), isFalse);
    expect(await check('https://a.invalid/absent.m3u8'), isFalse);
  });

  test('un fichier vidéo se reconnaît à son nom', () async {
    asked.clear();
    expect(await check('https://a.invalid/x/Film.MP4?cle=1'), isTrue);
    expect(await check('rtsp://a.invalid/1'), isFalse);
    expect(asked, isEmpty);
  });
}
