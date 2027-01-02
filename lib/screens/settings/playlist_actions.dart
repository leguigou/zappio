import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../scope.dart';
import '../../services/catalog/catalog.dart';
import '../../services/catalog/playlist_repository.dart';
import '../../services/updates.dart';
import '../../widgets/dialogs.dart';

/// Exécute un chargement et affiche son éventuel échec.
Future<void> runLoading(
  BuildContext context,
  Future<void> Function() action, {
  String failure = 'La playlist n’a pas pu être chargée.',
}) async {
  final messenger = ScaffoldMessenger.of(context);
  String error;
  try {
    return await action();
  } on PlaylistException catch (e) {
    error = e.message;
  } on Exception catch (e) {
    debugPrint('Échec de chargement : $e');
    error = failure;
  }
  if (messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(error)));
  }
}

Future<void> importFromUrl(BuildContext context) async {
  final catalog = context.catalog;
  // Proposée si elle manque ; sinon, on vient en ajouter une autre.
  final initial = catalog.sources.any((s) => '${s.url}' == defaultPlaylist)
      ? ''
      : defaultPlaylist;
  final url = await askText(
    context,
    title: 'Adresse de la source',
    action: 'Importer',
    initial: initial,
    hint: 'https://site.fr/playlist.m3u',
    url: true,
    check: (text) {
      try {
        parseUserUrl(text);
        return null;
      } on PlaylistException catch (e) {
        return e.message;
      }
    },
  );
  if (url == null || !context.mounted) return;
  await runLoading(context, () => catalog.importUrl(url));
}

Future<void> importFromFile(BuildContext context) {
  final catalog = context.catalog;
  return runLoading(context, () async {
    // Pas de filtre d'extension : Android ne connaît pas toujours le type
    // « m3u » et griserait alors le fichier. Le contenu est vérifié ensuite.
    final file = await FilePicker.pickFile();
    if (file != null) {
      await catalog.importFile(file.name, await file.readAsBytes());
    }
  });
}

/// Cherche une mise à jour à la demande, et dit ce qu'il en est.
Future<void> checkUpdates(BuildContext context) async {
  final updates = context.updates;
  final messenger = ScaffoldMessenger.of(context);
  String? message;
  try {
    await updates.check();
    if (updates.status == UpdateStatus.none) message = 'Zappio est à jour.';
  } on Exception catch (e) {
    debugPrint('Recherche de mise à jour : $e');
    message = 'Impossible de vérifier les mises à jour. Réessayez plus tard.';
  }
  if (message != null && messenger.mounted) {
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
}
