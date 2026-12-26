import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../theme.dart';

/// Demande un nom, crée le groupe, puis propose d'y ranger des favoris.
/// Renvoie le nom du groupe, ou `null` si l'utilisateur renonce.
Future<String?> createGroup(BuildContext context, Catalog catalog) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(existing: catalog.groups),
  );
  if (name == null) return null;
  await catalog.createGroup(name);
  if (context.mounted) await editGroup(context, catalog, name);
  return name;
}

/// Choix des favoris d'un groupe, et suppression du groupe.
Future<void> editGroup(BuildContext context, Catalog catalog, String group) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheet) => FractionallySizedBox(
      heightFactor: 0.75,
      child: ListenableBuilder(
        listenable: catalog,
        builder: (context, _) {
          final favorites = catalog.favoriteChannels();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        group,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Supprimer le groupe',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (!await _confirmRemoval(sheet, group)) return;
                        if (sheet.mounted) Navigator.pop(sheet);
                        await catalog.deleteGroup(group);
                      },
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: const Text('Terminé'),
                    ),
                  ],
                ),
              ),
              if (favorites.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Ajoutez d’abord des chaînes à vos favoris : vous pourrez '
                    'ensuite les ranger ici.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: ZColors.muted),
                  ),
                ),
              Expanded(
                child: ListView(
                  children: [
                    for (final channel in favorites)
                      CheckboxListTile(
                        title: Text(channel.name),
                        value: catalog.isInGroup(group, channel),
                        onChanged: (_) => catalog.toggleInGroup(group, channel),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

Future<bool> _confirmRemoval(BuildContext context, String group) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer ce groupe ?'),
        content: Text(
          '« $group » disparaîtra. Ses chaînes resteront dans vos favoris.',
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
      ),
    ) ??
    false;

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.existing});

  final List<String> existing;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Donnez un nom au groupe.');
    } else if (widget.existing.contains(name)) {
      setState(() => _error = 'Ce groupe existe déjà.');
    } else {
      Navigator.pop(context, name);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nouveau groupe'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: 20,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        hintText: 'Famille, Actu…',
        errorText: _error,
      ),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Créer')),
    ],
  );
}
