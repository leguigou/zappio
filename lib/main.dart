import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'services/availability.dart';
import 'services/catalog/catalog.dart';
import 'services/catalog/channel_index.dart';
import 'services/device.dart';
import 'services/sync/device_link.dart';
import 'services/player/diagnostics.dart';
import 'services/guide/guide.dart';
import 'services/catalog/playlist_repository.dart';
import 'services/updates.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Les erreurs du lecteur vidéo n'arrivent qu'ici : on les garde pour le
  // diagnostic, et elles restent signalées comme d'habitude.
  PlatformDispatcher.instance.onError = (error, _) {
    journal.add('Erreur : $error');
    return false;
  };
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Figtree',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  final directory = await getApplicationSupportDirectory();
  final preferences = await SharedPreferences.getInstance();
  final cache = await getTemporaryDirectory();
  final package = await PackageInfo.fromPlatform();
  final isTv = await readIsTv();
  final catalog = Catalog(
    PlaylistRepository(directory: directory, preferences: preferences),
    index: ChannelIndex(
      path: '${directory.path}/channels.db',
      preferences: preferences,
    ),
  );
  runApp(
    ZappioApp(
      isTv: isTv,
      catalog: catalog,
      tvLink: isTv ? TvLink(catalog: catalog, preferences: preferences) : null,
      phoneLink: isTv
          ? null
          : PhoneLink(catalog: catalog, preferences: preferences),
      guide: Guide(
        path: '${directory.path}/guide.db',
        preferences: preferences,
      ),
      availability: Availability(preferences: preferences),
      updates: Updates(
        directory: Directory('${cache.path}/updates'),
        installedCode: int.parse(package.buildNumber),
        installedName: package.version,
        depot: isTv ? Updates.tvDepot : Updates.phoneDepot,
      ),
    ),
  );
}
