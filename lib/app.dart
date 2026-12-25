import 'package:material_ui/material_ui.dart';

import 'screens/shell.dart';
import 'services/catalog.dart';
import 'theme.dart';

class ZappioApp extends StatelessWidget {
  const ZappioApp({super.key, required this.catalog});

  final Catalog catalog;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Zappio',
    debugShowCheckedModeBanner: false,
    theme: zappioTheme(),
    home: Shell(catalog: catalog),
  );
}
