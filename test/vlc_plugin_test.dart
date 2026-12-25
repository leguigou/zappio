import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Les autres tests remplacent VLC : ils ne voient pas si la partie Android du
/// plugin comprend vraiment la partie Dart. C'est arrivé avec la 7.4.4 : les
/// canaux avaient changé de nom d'un seul côté, et rien ne démarrait.
void main() {
  test(
    'les parties Dart et Android du plugin VLC utilisent les mêmes canaux',
    () {
      final config = File('.dart_tool/package_config.json').absolute;
      final packages =
          (jsonDecode(config.readAsStringSync()) as Map)['packages'] as List;
      Directory folder(String name, String child) {
        final package = packages.firstWhere((p) => p['name'] == name) as Map;
        final root = config.uri.resolve('${package['rootUri']}/');
        return Directory.fromUri(root.resolve(child));
      }

      Set<String> channels(Directory directory) => {
        for (final file
            in directory.listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.dart') ||
              file.path.endsWith('.java') ||
              file.path.endsWith('.kt'))
            for (final match in RegExp(
              r'dev\.flutter\.pigeon[\w.]+',
            ).allMatches(file.readAsStringSync()))
              match[0]!,
      };

      final dart = channels(
        folder('flutter_vlc_player_platform_interface', 'lib/'),
      );
      final android = channels(folder('flutter_vlc_player', 'android/src/'));
      expect(dart, contains(endsWith('VlcPlayerApi.create')));
      expect(android, containsAll(dart));
    },
  );
}
