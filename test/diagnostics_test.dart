import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/player/diagnostics.dart';

void main() {
  Future<StreamCheck> check(
    Future<http.Response> Function(http.Request) answer,
  ) => checkStream(
    StreamSource(
      name: 'TV',
      url: Uri.parse('https://a.invalid/tv/index.m3u8'),
      userAgent: 'Agent/1',
    ),
    client: MockClient(answer),
  );

  test('suit la playlist jusqu’à la vidéo', () async {
    final asked = <String>[];
    final result = await check((request) async {
      expect(request.headers['User-Agent'], 'Agent/1');
      asked.add(request.url.path);
      return http.Response(switch (request.url.path) {
        '/tv/index.m3u8' => '#EXTM3U\n#EXT-X-STREAM-INF:X\nhd/live.m3u8\n',
        '/tv/hd/live.m3u8' => '#EXTM3U\n#EXTINF:4\nseg1.ts\nseg2.ts\n',
        _ => 'G' * 1000,
      }, 200);
    });
    expect(asked, ['/tv/index.m3u8', '/tv/hd/live.m3u8', '/tv/hd/seg1.ts']);
    expect(result.reachable, isTrue);
    expect(result.steps, hasLength(3));
  });

  test('explique les pannes', () async {
    Future<String> verdict(int code, [String body = '']) async =>
        (await check((_) async => http.Response(body, code))).verdict;
    expect(await verdict(403), contains('refuse'));
    expect(await verdict(404), contains('n’existe plus'));
    expect(await verdict(503), contains('en panne'));
    expect(await verdict(200, '<html>'), contains('page web'));
    expect(await verdict(200, '#EXTM3U\n'), contains('ne diffuse rien'));
    final unreachable = await check(
      (_) async => throw const SocketException('hôte inconnu'),
    );
    expect(unreachable.verdict, contains('injoignable'));
  });

  test('masque les identifiants dans les adresses', () {
    expect(
      redact(
        'avant http://moi:mdp@tv.fr:80/live/moi/mdp/12.ts?token=abc après',
      ),
      'avant http://tv.fr/…/12.ts après',
    );
  });

  test('écarte les messages d’affichage du journal d’Android', () {
    const vlc = '12-25 22:22:14.947 D/VLC     (  717): [0/1] core input: ouvre';
    const error = '12-25 22:22:15.851 E/flutter (  717): Unhandled Exception';
    const log =
        '12-25 22:22:14.947 I/VRI[MainActivity]@38910de(  717): mWNT: t=0\n'
        '$vlc\n'
        '12-25 22:22:14.969 E/SurfaceComposerClient(  717): Could not call\n'
        '12-25 22:22:14.970 I/Surface (  717): Creating surface\n'
        '$error\n';
    expect(withoutDisplayNoise(log), '$vlc\n$error');
    expect(withoutDisplayNoise(log, keep: 1), error);
  });
}
