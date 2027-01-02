import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/catalog/catalog.dart';
import 'package:zappio/services/catalog/channel_index.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';

Map<String, Object?> _channel(
  String id,
  String name, {
  List<String> others = const [],
}) => {
  'id': id,
  'name': name,
  'alt_names': others,
  'country': id.split('.').last.toUpperCase(),
  'closed': null,
};

Map<String, Object?> _stream(
  String? channel,
  String? feed,
  String url, {
  String? quality,
  List<String> labels = const [],
}) => {
  'channel': channel,
  'feed': feed,
  'title': 'Secours',
  'url': url,
  'quality': quality,
  'labels': labels,
  'user_agent': 'Agent/1',
  'referrer': null,
};

final _files = {
  'channels': [
    _channel('TF1.fr', 'TF1', others: ['Télévision française 1']),
    _channel('M6.fr', 'M6'),
    _channel('M6.hu', 'M6'),
    _channel('Info.fr', 'Info'),
  ],
  'logos': [
    {
      'channel': 'TF1.fr',
      'feed': null,
      'in_use': true,
      'url': 'https://logo.invalid/tf1.png',
    },
  ],
  'streams': [
    _stream('TF1.fr', 'HD', 'https://s.invalid/geo', labels: ['Geo-blocked']),
    _stream('TF1.fr', 'HD', 'https://s.invalid/tf1', quality: '1080p'),
    _stream('Info.fr', 'French', 'https://s.invalid/fr'),
    _stream('Info.fr', 'Arabic', 'https://s.invalid/ar'),
    _stream(null, null, 'https://s.invalid/inconnue'),
  ],
};

void main() {
  late Directory directory;
  late SharedPreferences preferences;
  late DateTime now;
  var wifi = true;
  var broken = false;
  final asked = <String>[];

  ChannelIndex newIndex() => ChannelIndex(
    path: '${directory.path}/channels.db',
    preferences: preferences,
    device: () async => (wifi: wifi, network: 'test', freeBytes: 0),
    now: () => now,
    client: MockClient((request) async {
      final name = request.url.pathSegments.last.split('.').first;
      asked.add(name);
      return http.Response.bytes(
        utf8.encode(broken ? '[{' : jsonEncode(_files[name])),
        200,
      );
    }),
  );

  Catalog newCatalog(ChannelIndex index) => Catalog(
    PlaylistRepository(
      directory: directory,
      preferences: preferences,
      now: () => now,
    ),
    index: index,
  );

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('zappio');
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 26, 9);
    wifi = true;
    broken = false;
    asked.clear();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<List<Channel>> load(String entries) async {
    final catalog = newCatalog(newIndex());
    await catalog.importFile('perso.m3u', utf8.encode('#EXTM3U\n$entries'));
    await catalog.refreshIfOld();
    return catalog.visible;
  }

  String entry(String name, {String id = '', int n = 1}) =>
      '#EXTINF:-1 tvg-id="$id",$name\nhttps://perso.invalid/$n\n';

  test('reconnaît une chaîne sans identifiant et la complète', () async {
    final channels = await load(
      entry('TF1', id: 'TF1.fr@HD') +
          entry('FR | Télévision Française 1', n: 2),
    );
    final tf1 = channels.single;
    expect(tf1.key, 'TF1.fr@HD');
    expect('${tf1.logo}', 'https://logo.invalid/tf1.png');
    expect(
      [for (final s in tf1.sources) (s.url.path, s.backup)],
      [('/1', false), ('/2', false), ('/tf1', true), ('/geo', true)],
    );
    expect(tf1.sources[2].height, 1080);
    expect(tf1.sources[2].userAgent, 'Agent/1');
    // Un secours n'est jamais choisi tant qu'une autre version marche.
    for (final quality in StreamQuality.values) {
      expect(quality.pick(tf1.sources).backup, isFalse);
      expect(quality.pick(tf1.sources.sublist(2)).backup, isTrue);
    }
  });

  test('dans le doute, ne réunit pas', () async {
    // Deux M6 dans le monde, et rien n'indique le pays.
    expect((await load(entry('M6'))).single.tvgId, isEmpty);
    expect((await load(entry('M6 HD', id: 'x.fr'))).single.tvgId, 'M6.fr');
    expect((await load(entry('UK: M6'))).single.tvgId, isEmpty);
    // La version arabe ne dépanne pas la française.
    final info = await load(entry('Info', id: 'Info.fr@French'));
    expect([for (final s in info.single.sources) s.url.path], ['/1', '/fr']);
    final unknown = await load(entry('Info', id: 'Info.fr'));
    expect(unknown.single.sources, hasLength(1));
  });

  test('un favori suit la chaîne une fois reconnue', () async {
    wifi = false;
    final catalog = newCatalog(newIndex());
    await catalog.importFile('p.m3u', utf8.encode('#EXTM3U\n${entry('TF1')}'));
    await catalog.toggleFavorite(catalog.visible.single);
    await catalog.refreshIfOld();
    expect(asked, isEmpty);
    expect(catalog.favorites().single.tvgId, isEmpty);

    wifi = true;
    await catalog.refreshIfOld();
    expect(catalog.favorites().single.tvgId, 'TF1.fr');
    expect(catalog.isFavorite(catalog.visible.single), isTrue);
  });

  test('actualise les flux chaque jour, le reste chaque semaine', () async {
    final index = newIndex();
    expect(await index.refreshIfOld(), isTrue);
    expect(asked, unorderedEquals(['streams', 'channels', 'logos']));
    expect(await index.refreshIfOld(), isFalse);

    asked.clear();
    now = now.add(const Duration(days: 1));
    expect(await index.refreshIfOld(), isTrue);
    expect(asked, ['streams']);

    // Une réponse illisible laisse l'annuaire en place.
    broken = true;
    now = now.add(const Duration(days: 8));
    expect(await index.refreshIfOld(), isFalse);
    broken = false;
    final reader = IndexReader.open(index.path)!;
    addTearDown(reader.close);
    final tf1 = reader.identify(
      Channel(
        name: 'TF1',
        sources: [StreamSource(name: 'TF1', url: Uri.parse('http://a/'))],
      ),
    );
    expect(reader.complete(tf1).sources, hasLength(3));
  });

  test('un annuaire abîmé n’empêche pas de voir les chaînes', () async {
    File('${directory.path}/channels.db').writeAsStringSync('abîmé' * 500);
    wifi = false;
    expect(await load(entry('TF1')), hasLength(1));
  });
}
