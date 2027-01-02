import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zappio/services/catalog/m3u_parser.dart';
import 'package:zappio/services/catalog/video_library.dart';
import 'package:zappio/services/catalog/playlist_repository.dart';

void main() {
  test('format imposé pour les images', () {
    final videos = parseM3u(
      [
        '#EXTM3U',
        for (final format in ['affiche', 'Paysage', 'autre'])
          '#EXTINF:-1 format="$format",$format\nhttps://a.invalid/$format.mp4',
      ].join('\n'),
    );
    expect(videos.map((v) => v.isPoster), [true, false, null]);
    final items = VideoLibrary(videos).shelves.single.items;
    expect(items.map((i) => i.isPoster), [true, false, null]);
  });

  test('un fichier .vid est une vidéo', () {
    final [film] = parseM3u(
      '#EXTM3U\n#EXTINF:-1,Film\nhttps://a.invalid/f.vid',
    );
    expect(film.isVideo, isTrue);
  });

  test('lit le nom, l’identifiant, le logo, les catégories et l’URL', () {
    final channel = parseM3u('''
#EXTM3U
#EXTINF:-1 tvg-id="Sport.fr@SD" tvg-logo="https://example.invalid/l.png" group-title="Sports;Public",Sport TV (1080p) [Not 24/7;Geo-blocked]
https://example.invalid/sport.m3u8
''').single;
    expect(channel.name, 'Sport TV');
    expect(channel.sources.single.height, 1080);
    expect(channel.sources.single.notes, ['Not 24/7', 'Geo-blocked']);
    expect(channel.country, 'fr');
    expect(channel.categories, ['Sports', 'Public']);
    expect(channel.logo, Uri.parse('https://example.invalid/l.png'));
    expect(
      channel.sources.single.url,
      Uri.parse('https://example.invalid/sport.m3u8'),
    );
  });

  test('garde les virgules des attributs et du titre', () {
    final channel = parseM3u(
      '#EXTINF:-1 group-title="Infos, débats",Paris, Lyon\nhttp://a.invalid/1',
    ).single;
    expect(channel.categories, ['Infos, débats']);
    expect(channel.name, 'Paris, Lyon');
  });

  test('récupère les en-têtes exigés, sans déborder sur la suivante', () {
    final channels = parseM3u('''
#EXTINF:-1,A
#EXTVLCOPT:http-referrer=https://ref.invalid/?a=b
#EXTVLCOPT:http-user-agent=Agent/1.0
http://a.invalid/1
#EXTINF:-1,B
http://a.invalid/2
''');
    expect(channels[0].sources.single.referrer, 'https://ref.invalid/?a=b');
    expect(channels[0].sources.single.userAgent, 'Agent/1.0');
    expect(channels[1].sources.single.referrer, isNull);
    expect(channels[1].sources.single.userAgent, isNull);
  });

  test('résout les chemins relatifs, ou les ignore sans adresse', () {
    const content =
        '#EXTINF:-1,A\nlive/a.m3u8\n#EXTINF:-1,B\nhttp://b.invalid/b';
    expect(
      parseM3u(
        content,
        source: Uri.parse('https://a.invalid/tv/list.m3u'),
      ).first.sources.single.url,
      Uri.parse('https://a.invalid/tv/live/a.m3u8'),
    );
    expect(parseM3u(content).map((c) => c.name), ['B']);
  });

  test('« Undefined » n’est pas une catégorie', () {
    final channel = parseM3u(
      '#EXTINF:-1 group-title="Undefined",A\nhttp://a.invalid/1',
    ).single;
    expect(channel.categories, isEmpty);
  });

  test('une playlist HLS est une seule chaîne, pas une liste de segments', () {
    const hls = '#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg1.ts';
    final source = Uri.parse('https://live.invalid/index.m3u8');
    expect(parseM3u(hls, source: source).single.sources.single.url, source);
    expect(() => parseM3u(hls), throwsA(isA<M3uFormatException>()));
  });

  test('refuse un contenu qui n’est pas une playlist', () {
    expect(
      () => parseM3u('<html><body>Erreur</body></html>'),
      throwsA(isA<M3uFormatException>()),
    );
  });

  test('accepte les fins de ligne Windows et l’ancien encodage', () {
    final bytes = latin1.encode('#EXTINF:-1,Télé\r\nhttp://a.invalid/1\r\n');
    expect(parseM3u(decodePlaylist(bytes)).single.name, 'Télé');
  });
}
