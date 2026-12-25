import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'services/catalog.dart';
import 'services/guide.dart';
import 'services/playlist_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Figtree',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  final directory = await getApplicationSupportDirectory();
  final preferences = await SharedPreferences.getInstance();
  runApp(
    ZappioApp(
      catalog: Catalog(
        PlaylistRepository(directory: directory, preferences: preferences),
      ),
      guide: Guide(
        path: '${directory.path}/guide.db',
        preferences: preferences,
      ),
    ),
  );
}
