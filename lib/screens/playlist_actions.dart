import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../services/guide.dart';
import '../services/labels.dart';
import '../services/playlist_repository.dart';
import '../services/updates.dart';
import '../theme.dart';

/// Playlist publique chargée au premier lancement.
const defaultPlaylist = 'https://iptv-org.github.io/iptv/index.m3u';

/// Exécute un chargement et affiche son éventuel échec.
Future<void> runLoading(
  BuildContext context,
  Future<void> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  String error;
  try {
    return await action();
  } on PlaylistException catch (e) {
    error = e.message;
  } on Exception catch (e) {
    debugPrint('Échec de chargement : $e');
    error = 'La playlist n’a pas pu être chargée.';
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
Future<void> _checkUpdates(BuildContext context, Updates updates) async {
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

/// Réglages, ouverts par la roue dentée.
Future<void> showPlaylistSettings(
  BuildContext context,
  Catalog catalog,
  Updates updates,
) {
  final playlist = catalog.playlist;
  final guide = GuideScope.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) {
      Widget action(IconData icon, String label, VoidCallback run) => ListTile(
        leading: Icon(icon),
        title: Text(label),
        enabled: !catalog.loading,
        onTap: () {
          Navigator.pop(sheet);
          run();
        },
      );
      return SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (playlist != null)
              ListTile(
                title: const Text(
                  'Playlist',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${playlist.label} · ${playlist.channels.length} chaînes'
                  '${playlistStatus(catalog.updatedAt)}',
                  style: const TextStyle(color: ZColors.muted),
                ),
              ),
            if (playlist?.url != null)
              action(
                Icons.refresh,
                'Actualiser la playlist',
                () => runLoading(context, catalog.refresh),
              ),
            action(
              Icons.link,
              'Importer une adresse',
              () => importFromUrl(context, catalog),
            ),
            action(
              Icons.folder_open,
              'Importer un fichier',
              () => importFromFile(context, catalog),
            ),
            ListTile(
              title: const Text(
                'Guide TV',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${Guide.sourceName} · ${guideStatus(guide.updatedAt)}',
                style: const TextStyle(color: ZColors.muted),
              ),
            ),
            action(
              Icons.refresh,
              'Actualiser le guide TV',
              () => runLoading(context, guide.refresh),
            ),
            ListTile(
              title: const Text(
                'Application',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                'Zappio ${updates.installedName}',
                style: const TextStyle(color: ZColors.muted),
              ),
            ),
            action(Icons.system_update, 'Rechercher une mise à jour', () {
              updates.offerAgain();
              _checkUpdates(context, updates);
            }),
            StatefulBuilder(
              builder: (_, setState) => SwitchListTile(
                secondary: const Icon(Icons.troubleshoot),
                title: const Text('Mode diagnostic'),
                subtitle: const Text(
                  'Pour comprendre une chaîne qui ne se lance pas',
                  style: TextStyle(color: ZColors.muted),
                ),
                value: catalog.debug,
                onChanged: (value) async {
                  await catalog.saveDebug(value);
                  if (sheet.mounted) setState(() {});
                },
              ),
            ),
            action(
              Icons.info_outline,
              'Licences',
              () =>
                  showLicensePage(context: context, applicationName: 'Zappio'),
            ),
          ],
        ),
      );
    },
  );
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
