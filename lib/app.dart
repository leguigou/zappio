import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'services/catalog.dart';

class ZappioApp extends StatelessWidget {
  const ZappioApp({super.key, required this.catalog});

  final Catalog catalog;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Zappio',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFF6B35),
          brightness: Brightness.dark,
        ),
      ),
      home: HomeScreen(catalog: catalog),
    );
  }
}
