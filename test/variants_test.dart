import 'package:flutter_test/flutter_test.dart';
import 'package:zappio/models/channel.dart';
import 'package:zappio/services/catalog/m3u_parser.dart';
import 'package:zappio/services/catalog/variants.dart';

String _entry(String name, {String id = '', String group = ''}) =>
    '#EXTINF:-1 tvg-id="$id" group-title="$group",$name\n'
    'http://a.invalid/${Uri.encodeComponent('$name$id$group')}\n';

void main() {
  test('sépare le nom et la qualité', () {
    expect(splitQuality('M6 HD'), (name: 'M6', height: 720));
    expect(splitQuality('TF1 FHD HEVC'), (name: 'TF1', height: 1080));
    expect(splitQuality('TF1 | 4K'), (name: 'TF1', height: 2160));
    expect(splitQuality('TF1 ᶠᴴᴰ'), (name: 'TF1', height: 1080));
    expect(splitQuality('Canal (576p)'), (name: 'Canal', height: 576));
    expect(splitQuality('1HD Music'), (name: '1HD Music', height: null));
    expect(splitQuality('HD'), (name: 'HD', height: null));
  });

  test('réunit les versions, la meilleure en premier', () {
    final channel = parseM3u(
      _entry('M6 SD', id: 'M6.fr@SD') +
          _entry('M6 (1080p)', id: 'M6.fr@FHD') +
          _entry('M6 HD', id: 'M6.fr@HD'),
    ).single;
    expect(channel.name, 'M6');
    expect(channel.sources.map((s) => s.height), [1080, 720, 480]);
    expect(channel.key, 'M6.fr@SD');
    expect(channel.aliases, ['M6.fr@FHD', 'M6.fr@HD']);
  });

  test('à qualité égale, préfère la version sans restriction', () {
    final channel = parseM3u(
      _entry('LCI (1080p) [Geo-blocked]', id: 'LCI.fr@SD') +
          _entry('LCI HD (1080p)', id: 'LCI.fr@HD'),
    ).single;
    expect(channel.sources.first.name, 'LCI HD');
  });

  test('ne mélange ni les langues, ni les régions, ni les pays', () {
    final channels = parseM3u(
      _entry('France 24 (1080p)', id: 'France24.fr@French') +
          _entry('France 24 Arabic (1080p)', id: 'France24.fr@Arabic') +
          _entry('Sport 1', id: 'Sport1.de@SD') +
          _entry('Sport 1', id: 'Sport1.nl@SD') +
          _entry('News', group: 'FR | HD') +
          _entry('News', group: 'UK | HD'),
    );
    expect(channels, hasLength(6));
  });

  test('sans identifiant, réunit par nom et par groupe', () {
    final channels = parseM3u(
      _entry('TF1 HD', group: 'FR | HD') + _entry('TF1 SD', group: 'FR | SD'),
    );
    expect(channels.single.sources, hasLength(2));
  });

  test('choisit la version selon la qualité demandée', () {
    final sources = parseM3u(
      _entry('A 4K') + _entry('A FHD') + _entry('A HD') + _entry('A SD'),
    ).single.sources;
    int? pick(StreamQuality q) => q.pick(sources).height;
    expect(pick(StreamQuality.auto), 2160);
    expect(pick(StreamQuality.high), 2160);
    expect(pick(StreamQuality.medium), 720);
    expect(pick(StreamQuality.low), 480);
  });
}
