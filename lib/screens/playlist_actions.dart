import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../services/device.dart';
import '../services/playlist_repository.dart';
import '../services/updates.dart';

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
  // Proposée si elle manque ; sinon, on vient en ajouter une autre.
  final initial = catalog.sources.any((s) => '${s.url}' == defaultPlaylist)
      ? ''
      : defaultPlaylist;
  final url = DeviceScope.isTvOf(context)
      ? await _askUrlOnTv(initial)
      : await showDialog<String>(
          context: context,
          builder: (_) => _UrlDialog(initial: initial),
        );
  if (url == null || !context.mounted) return;
  await runLoading(context, () => catalog.importUrl(url));
}

/// Redemande l'adresse tant qu'elle n'est pas valable.
Future<String?> _askUrlOnTv(String initial) async {
  String? text = initial, error;
  while (true) {
    text = await askOnTv(
      title: _urlTitle,
      action: 'Importer',
      initial: text!,
      hint: _urlHint,
      error: error,
      url: true,
    );
    if (text == null) return null;
    try {
      parseUserUrl(text);
      return text;
    } on PlaylistException catch (e) {
      error = e.message;
    }
  }
}

const _urlTitle = 'Adresse de la source';
const _urlHint = 'https://site.fr/playlist.m3u';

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
  const _UrlDialog({required this.initial});

  final String initial;

  @override
  State<_UrlDialog> createState() => _UrlDialogState();
}

class _UrlDialogState extends State<_UrlDialog> {
  late final _controller = TextEditingController(text: widget.initial);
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
    title: const Text(_urlTitle),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: TextInputType.url,
      autocorrect: false,
      decoration: InputDecoration(
        hintText: _urlHint,
        errorText: _error,
        errorMaxLines: 3,
      ),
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
