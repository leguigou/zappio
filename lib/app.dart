import 'package:material_ui/material_ui.dart';

import 'scope.dart';
import 'screens/shell.dart';
import 'services/availability.dart';
import 'services/catalog/catalog.dart';
import 'services/sync/device_link.dart';
import 'services/guide/guide.dart';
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
  Widget build(BuildContext context) => Provided(
    catalog,
    child: Provided(
      guide,
      child: Provided(
        availability,
        child: Provided(
          updates,
          child: Provided(
            tvLink,
            child: Provided(
              phoneLink,
              child: DeviceScope(
                isTv: isTv,
                child: MaterialApp(
                  title: 'Zappio',
                  debugShowCheckedModeBanner: false,
                  theme: isTv ? zappioTvTheme() : zappioTheme(),
                  home: isTv ? const TvShell() : const Shell(),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
