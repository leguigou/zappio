import 'dart:io';

import 'package:flutter/widgets.dart';

import 'scope.dart';
import 'services/catalog/catalog.dart';
import 'services/guide/guide.dart';
import 'services/player/player_session.dart';
import 'services/player/session_factory.dart';
import 'services/updates.dart';
import 'widgets/dialogs.dart';

/// Ce que le téléphone et la télé démarrent, tiennent à jour et arrêtent de la
/// même façon : chaînes, guide, lecteur et mises à jour.
mixin AppHost<T extends StatefulWidget> on State<T> {
  /// Dossier temporaire de l'application, où vont les directs en pause.
  final _pauses = Directory('${Directory.systemTemp.path}/zappio-pauses');

  late final Catalog catalog;
  late final Guide guide;
  late final Updates updates;
  late final PlayerSession session;
  late final AppLifecycleListener _lifecycle;

  /// Reprend les échanges avec l'autre appareil.
  void startLink();

  /// L'application n'est plus à l'écran.
  void onHide();

  /// L'application revient à l'écran, parfois plusieurs jours après.
  void onResume() {
    catalog.refreshIfOld().ignore();
    startLink();
  }

  @override
  void initState() {
    super.initState();
    catalog = context.read()!;
    guide = context.read()!;
    updates = context.read()!;
    session = newSession(
      catalog: catalog,
      availability: context.read()!,
      pauses: _pauses,
    );
    // Reste d'une fermeture brutale pendant une pause.
    _pauses.delete(recursive: true).ignore();
    catalog.addListener(_onCatalog);
    _lifecycle = AppLifecycleListener(onResume: onResume, onHide: onHide);
    // Sans réseau, on cherchera au prochain lancement.
    updates.check().ignore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) runLoading(context, _load);
    });
  }

  /// Les dernières sources utilisées, ou celle par défaut au premier lancement.
  Future<void> _load() async {
    await catalog.restore();
    // Après la lecture des données d'ici, que celles de l'autre complètent.
    if (mounted) startLink();
    if (catalog.playlist == null) await catalog.importUrl(defaultPlaylist);
    catalog.refreshIfOld().ignore();
  }

  void _onCatalog() {
    session.debug = catalog.debug;
    // Inutile de télécharger le guide avant d'avoir des chaînes.
    if (catalog.playlist == null) return;
    guide
      ..follow(catalog.channels)
      ..start();
  }

  @override
  void dispose() {
    catalog.removeListener(_onCatalog);
    guide.stop();
    _lifecycle.dispose();
    session.dispose();
    super.dispose();
  }
}
