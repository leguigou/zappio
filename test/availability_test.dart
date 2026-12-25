import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/availability.dart';

Channel _channel(List<String> hosts) => Channel(
  name: hosts.first,
  sources: [
    for (final host in hosts)
      StreamSource(name: host, url: Uri.parse('https://$host.invalid/a.m3u8')),
  ],
);

void main() {
  late Availability availability;
  late DateTime now;
  var wifi = true;
  final asked = <String>[];

  /// Le nom du serveur donne sa réponse.
  Future<http.Response> answer(http.Request request) async {
    final name = request.url.host.split('.').first;
    asked.add('$name${request.url.path}');
    return switch (name) {
      'refus' => http.Response('', 403),
      'parti' => http.Response('', 404),
      'sature' => http.Response('', 429),
      'page' => http.Response('<html>', 200),
      'injoignable' => throw const SocketException('refusé'),
      'arrete' when request.url.path == '/a.m3u8' => http.Response(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nb.m3u8\n',
        200,
      ),
      'arrete' => http.Response('', 404),
      _ => http.Response('#EXTM3U\n#EXTINF:2,\n1.ts\n', 200),
    };
  }

  Future<Availability> create() async => Availability(
    preferences: await SharedPreferences.getInstance(),
    client: MockClient(answer),
    device: () async => (wifi: wifi, network: 'test', freeBytes: 0),
    now: () => now,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 25, 20);
    wifi = true;
    asked.clear();
    availability = await create();
  });
  tearDown(() => availability.dispose());

  Future<ChannelState?> check(List<String> hosts) async {
    final channel = _channel(hosts);
    availability.want(channel);
    await pumpEventQueue();
    return availability.stateOf(channel);
  }

  test('distingue bloquée, hors service et incertaine', () async {
    expect(await check(['ok']), ChannelState.working);
    expect(await check(['refus']), ChannelState.blocked);
    expect(await check(['parti']), ChannelState.down);
    expect(await check(['arrete']), ChannelState.down);
    expect(await check(['injoignable']), ChannelState.down);
    expect(await check(['sature']), isNull);
    expect(await check(['page']), isNull);
  });

  test('une seule version qui marche suffit', () async {
    expect(await check(['parti', 'refus', 'ok']), ChannelState.working);
    expect(await check(['refus', 'parti']), ChannelState.blocked);
    expect(await check(['page', 'refus']), isNull);
  });

  test('sans connexion, aucune chaîne n’est accusée', () async {
    expect(await check(['injoignable']), isNull);
    final channel = _channel(['injoignable']);
    await availability.failed(channel);
    expect(availability.stateOf(channel), isNull);
  });

  test('ne teste rien hors Wi-Fi, ni ce qui a quitté l’écran', () async {
    wifi = false;
    expect(await check(['ok']), isNull);
    expect(asked, isEmpty);

    wifi = true;
    now = now.add(const Duration(minutes: 1));
    final gone = _channel(['parti']);
    availability
      ..want(gone)
      ..unwant(gone);
    await pumpEventQueue();
    expect(asked, isEmpty);
  });

  test('la lecture a le dernier mot', () async {
    final channel = _channel(['ok']);
    await availability.failed(channel);
    expect(availability.stateOf(channel), ChannelState.down);
    availability.played(channel);
    expect(availability.stateOf(channel), ChannelState.working);
  });

  test('retient le résultat, puis reteste', () async {
    await check(['parti']);
    await check(['ok']);
    availability.dispose();
    availability = await create();
    final down = _channel(['parti']);
    final working = _channel(['ok']);
    expect(availability.isUnavailable(down), isTrue);
    asked.clear();
    await check(['parti']);
    expect(asked, isEmpty);

    now = now.add(const Duration(hours: 7));
    expect(availability.stateOf(down), isNull);
    expect(availability.stateOf(working), ChannelState.working);
    await check(['parti']);
    expect(asked, hasLength(1));
  });

  test('ne masque que si on le demande', () async {
    await check(['parti']);
    final all = [
      _channel(['ok']),
      _channel(['parti']),
    ];
    expect(availability.shown(all), hasLength(2));
    await availability.saveHideUnavailable(true);
    expect(availability.shown(all).single.name, 'ok');
  });
}
