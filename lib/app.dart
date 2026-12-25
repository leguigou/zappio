import 'package:material_ui/material_ui.dart';

import 'screens/shell.dart';
import 'services/availability.dart';
import 'services/catalog.dart';
import 'services/guide.dart';
import 'services/updates.dart';
import 'theme.dart';

class ZappioApp extends StatelessWidget {
  const ZappioApp({
    super.key,
    required this.catalog,
    required this.guide,
    required this.updates,
    required this.availability,
  });

  final Catalog catalog;
  final Guide guide;
  final Updates updates;
  final Availability availability;

  @override
  Widget build(BuildContext context) => GuideScope(
    guide: guide,
    child: AvailabilityScope(
      availability: availability,
      child: MaterialApp(
        title: 'Zappio',
        debugShowCheckedModeBanner: false,
        theme: zappioTheme(),
        home: Shell(
          catalog: catalog,
          guide: guide,
          updates: updates,
          availability: availability,
        ),
      ),
    ),
  );
}
