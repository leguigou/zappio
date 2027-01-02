import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/device.dart';
import 'package:zappio/services/player/hls.dart';
import 'package:zappio/services/player/time_shift.dart';

final _base = Uri.parse('https://tv.invalid/a/live.m3u8');

void main() {
  test('choisit la qualité affichée, avec le son', () {
    final variants = parseVariants('''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="son",NAME="fr",URI="son.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=5000,RESOLUTION=1280x720,AUDIO="son"
separe.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=3000,RESOLUTION=1280x720,CODECS="avc1,mp4a"
hd.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=640x360
sd.m3u8
''', _base);
    expect(variants, hasLength(3));
    expect(pickVariant(variants, 720).url.path, '/a/hd.m3u8');
    expect(pickVariant(variants, 400).url.path, '/a/sd.m3u8');
    expect(pickVariant(variants, null).url.path, '/a/hd.m3u8');
    expect(
      () => pickVariant([variants.first], 720),
      throwsA(isA<UnsupportedStream>()),
    );
  });

  test('refuse ce qui ne peut pas être recopié', () {
    for (final line in [
      '#EXT-X-KEY:METHOD=AES-128,URI="cle"',
      '#EXT-X-MAP:URI="init.mp4"',
      '#EXT-X-BYTERANGE:1000@0',
    ]) {
      expect(
        () => parseSegments('#EXTM3U\n$line\n#EXTINF:4,\n1.ts\n', _base),
        throwsA(isA<UnsupportedStream>()),
        reason: line,
      );
    }
    final clear = parseSegments(
      '#EXTM3U\n#EXT-X-KEY:METHOD=NONE\n#EXT-X-MEDIA-SEQUENCE:7\n'
      '#EXTINF:4.5,\n7.ts\n',
      _base,
    );
    expect(clear.segments.single.number, 7);
    expect(clear.segments.single.duration.inMilliseconds, 4500);
  });

  group('direct', () {
    late Directory directory;
    late DeviceState device;
    late int newest;
    late bool broken;
    final asked = <String>[];

    /// Direct de morceaux de 10 s dont les cinq derniers sont disponibles.
    Future<http.Response> answer(http.Request request) async {
      final name = request.url.pathSegments.last;
      if (broken) return http.Response('', 503);
      if (name == 'live.m3u8') {
        return http.Response(
          '#EXTM3U\n#EXT-X-TARGETDURATION:0.05\n'
          '#EXT-X-MEDIA-SEQUENCE:${newest - 4}\n'
          '${[for (var i = newest - 4; i <= newest; i++) '#EXTINF:10,\n$i.ts\n'].join()}',
          200,
        );
      }
      asked.add(name);
      return http.Response('G$name;', 200);
    }

    TimeShift create({Duration limit = const Duration(minutes: 30)}) {
      final shift = TimeShift(
        source: StreamSource(name: 'TV', url: _base),
        directory: directory,
        client: MockClient(answer),
        device: () async => device,
        limit: limit,
      );
      addTearDown(shift.dispose);
      return shift;
    }

    Future<void> until(bool Function() condition) async {
      final watch = Stopwatch()..start();
      while (!condition()) {
        if (watch.elapsed > const Duration(seconds: 5)) {
          fail('Trop long. Demandés : $asked');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    setUp(() {
      directory = Directory.systemTemp.createTempSync('zappio');
      addTearDown(() => directory.deleteSync(recursive: true));
      device = (wifi: true, network: 'test', freeBytes: 5000000000);
      newest = 104;
      broken = false;
      asked.clear();
    });

    test('garde la suite sans trou, et la relit d’un seul tenant', () async {
      final shift = create();
      unawaited(shift.start());
      await until(() => asked.length == 2);
      // Un peu avant l'endroit de la pause : VLC a 15 s de retard.
      expect(asked, ['103.ts', '104.ts']);
      newest = 107;
      await until(() => asked.length == 5);
      // Une panne passagère ne fait rien perdre.
      broken = true;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      broken = false;
      newest = 109;
      await until(() => asked.length == 7);
      expect(shift.ready, isTrue);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(shift.url)).close();
      final received = StringBuffer();
      final reading = response.transform(utf8.decoder).listen(received.write);
      String numbers() => received.toString().replaceAll(RegExp('G|.ts'), '');
      await until(() => numbers() == '103;104;105;106;107;108;109;');
      // Le direct continue d'arriver pendant la lecture.
      newest = 110;
      await until(() => numbers().endsWith('109;110;'));
      // Ce qui a été lu est effacé au fur et à mesure.
      await until(
        () => directory.listSync(recursive: true).whereType<File>().length <= 3,
      );
      await reading.cancel();

      final other = await (await client.getUrl(
        shift.url.replace(path: '/autre.ts'),
      )).close();
      expect(other.statusCode, 404);
      shift.dispose();
      await until(() => directory.listSync().isEmpty);
    });

    test('s’arrête à la limite, puis la lecture se termine', () async {
      final shift = create(limit: const Duration(seconds: 20));
      unawaited(shift.start());
      await until(() => shift.ready);
      newest = 108;
      await until(() => shift.stopped != null);
      expect(shift.stopped, contains('limitée'));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(shift.url)).close();
      await response.drain<void>().timeout(const Duration(seconds: 5));
    });

    test('explique pourquoi une longue pause est impossible', () async {
      Future<String?> reason() async {
        final shift = create();
        await shift.start();
        expect(shift.ready, isFalse);
        return shift.stopped;
      }

      device = (wifi: false, network: 'test', freeBytes: 5000000000);
      expect(await reason(), contains('Wi-Fi'));
      device = (wifi: true, network: 'test', freeBytes: 1000);
      expect(await reason(), contains('place'));
      expect(asked, isEmpty);
      device = (wifi: true, network: 'test', freeBytes: 5000000000);
      broken = true;
      expect(await reason(), contains('connexion'));
    });
  });
}
