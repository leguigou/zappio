import 'package:material_ui/material_ui.dart';

import 'screens/shell.dart';
import 'services/availability.dart';
import 'services/catalog.dart';
import 'services/device.dart';
import 'services/device_link.dart';
import 'services/guide.dart';
import 'services/updates.dart';
import 'theme.dart';
import 'tv/tv_shell.dart';
import 'widgets/link_scope.dart';

class ZappioApp extends StatelessWidget {
  const ZappioApp({
    super.key,
    required this.catalog,
    required this.guide,
    required this.updates,
    required this.availability,
    this.isTv = false,
    this.tvLink,
    this.phoneLink,
  });

  final Catalog catalog;
  final Guide guide;
  final Updates updates;
  final Availability availability;

  /// Interface à la télécommande.
  final bool isTv;

  /// Lien entre téléphone et télé, selon l'appareil.
  final TvLink? tvLink;
  final PhoneLink? phoneLink;

  @override
  Widget build(BuildContext context) => GuideScope(
    guide: guide,
    child: AvailabilityScope(
      availability: availability,
      child: DeviceScope(
        isTv: isTv,
        child: LinkScope(
          tv: tvLink,
          phone: phoneLink,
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
    ),
  );
}
