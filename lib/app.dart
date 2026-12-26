import 'package:material_ui/material_ui.dart';

import 'screens/shell.dart';
import 'services/availability.dart';
import 'services/catalog.dart';
import 'services/device.dart';
import 'services/guide.dart';
import 'services/updates.dart';
import 'theme.dart';
import 'tv/tv_shell.dart';

class ZappioApp extends StatelessWidget {
  const ZappioApp({
    super.key,
    required this.catalog,
    required this.guide,
    required this.updates,
    required this.availability,
    this.isTv = false,
  });

  final Catalog catalog;
  final Guide guide;
  final Updates updates;
  final Availability availability;

  /// Interface à la télécommande.
  final bool isTv;

  @override
  Widget build(BuildContext context) => GuideScope(
    guide: guide,
    child: AvailabilityScope(
      availability: availability,
      child: DeviceScope(
        isTv: isTv,
        child: MaterialApp(
          title: 'Zappio',
          debugShowCheckedModeBanner: false,
          theme: isTv ? zappioTvTheme() : zappioTheme(),
          home: isTv
              ? TvShell(
                  catalog: catalog,
                  guide: guide,
                  updates: updates,
                  availability: availability,
                )
              : Shell(
                  catalog: catalog,
                  guide: guide,
                  updates: updates,
                  availability: availability,
                ),
        ),
      ),
    ),
  );
}
