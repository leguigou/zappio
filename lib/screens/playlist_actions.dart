import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../services/playlist_repository.dart';
import '../services/updates.dart';

/// Playlist publique chargée au premier lancement.
const defaultPlaylist = 'https://iptv-org.github.io/iptv/index.m3u';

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

Future<void> importFromUrl(BuildContext context, Catalog catalog) async {
  final url = await showDialog<String>(
    context: context,
    builder: (_) => const _UrlDialog(),
  );
  if (url == null || !context.mounted) return;
  await runLoading(context, () => catalog.importUrl(url));
}

Future<void> importFromFile(BuildContext context, Catalog catalog) =>
    runLoading(context, () async {
      // Pas de filtre d'extension : Android ne connaît pas toujours le type
      // « m3u » et griserait alors le fichier. Le contenu est vérifié ensuite.
      final file = await FilePicker.pickFile();
      if (file != null) {
        await catalog.importFile(file.name, await file.readAsBytes());
      }
    });

/// Cherche une mise à jour à la demande, et dit ce qu'il en est.
Future<void> checkUpdates(BuildContext context, Updates updates) async {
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

class _UrlDialog extends StatefulWidget {
  const _UrlDialog();

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  final _controller = TextEditingController(text: defaultPlaylist);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      parseUserUrl(_controller.text);
      Navigator.pop(context, _controller.text);
    } on PlaylistException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Adresse de la playlist'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: TextInputType.url,
      autocorrect: false,
      decoration: InputDecoration(errorText: _error, errorMaxLines: 3),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Importer')),
    ],
  );
}
