import 'package:material_ui/material_ui.dart';

import 'screens/shell.dart';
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
  });

  final Catalog catalog;
  final Guide guide;
  final Updates updates;

  @override
  Widget build(BuildContext context) => GuideScope(
    guide: guide,
    child: MaterialApp(
      title: 'Zappio',
      debugShowCheckedModeBanner: false,
      theme: zappioTheme(),
      home: Shell(catalog: catalog, guide: guide, updates: updates),
    ),
  );
}
