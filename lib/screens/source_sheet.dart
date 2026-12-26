import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../services/playlist_repository.dart';
import '../theme.dart';
import 'playlist_actions.dart';

/// Ce que l'on peut faire d'une source : la renommer, la préférer, l'enlever.
Future<void> showSource(
  BuildContext context,
  Catalog catalog,
  PlaylistSource source, {
  required VoidCallback onExplore,
  required VoidCallback onShowVideos,
}) async {
  final action = await showModalBottomSheet<Future<void> Function()>(
    context: context,
    // Sans cela, le menu s'arrête à la moitié de l'écran.
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => SingleChildScrollView(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(sheet).bottom + 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              source.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
          ),
          if (source.enabled && catalog.channelsOf(source) > 0)
            ListTile(
              leading: const Icon(Icons.explore_outlined),
              title: const Text('Voir ses chaînes'),
              onTap: () => Navigator.pop(sheet, () async {
                catalog.showSource(source);
                onExplore();
              }),
            ),
          if (source.enabled && catalog.videosOf(source).isNotEmpty)
            ListTile(
              leading: const Icon(Icons.video_library_outlined),
              title: const Text('Voir ses vidéos'),
              onTap: () => Navigator.pop(sheet, () async => onShowVideos()),
            ),
          if (catalog.sources.first.id != source.id)
            ListTile(
              leading: const Icon(Icons.vertical_align_top),
              title: const Text('Essayer en premier'),
              subtitle: const Text(
                'À qualité égale, ses flux passent avant les autres',
                style: TextStyle(color: ZColors.muted),
              ),
              onTap: () =>
                  Navigator.pop(sheet, () => catalog.preferSource(source)),
            ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Renommer'),
            onTap: () => Navigator.pop(sheet, () async {
              final label = await showDialog<String>(
                context: context,
                builder: (_) => _RenameDialog(label: source.label),
              );
              if (label != null) await catalog.renameSource(source, label);
            }),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Supprimer'),
            onTap: () => Navigator.pop(sheet, () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (_) => _RemoveDialog(label: source.label),
              );
              if (confirmed ?? false) await catalog.removeSource(source);
            }),
          ),
        ],
      ),
    ),
  );
  if (action != null && context.mounted) await runLoading(context, action);
}

class _RemoveDialog extends StatelessWidget {
  const _RemoveDialog({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Supprimer cette source ?'),
    content: Text(
      '« $label » et son contenu seront retirés. Vos favoris reviendront si '
      'vous la remettez.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Supprimer'),
      ),
    ],
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.label});

  final String label;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.label);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final label = _controller.text.trim();
    if (label.isNotEmpty) Navigator.pop(context, label);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nom de la source'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Enregistrer')),
    ],
  );
}
