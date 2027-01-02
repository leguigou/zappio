import 'package:material_ui/material_ui.dart';

import '../scope.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/sheets.dart';

/// Demande un nom, crée le groupe, puis propose d'y ranger des favoris.
/// Renvoie le nom du groupe, ou `null` si l'utilisateur renonce.
Future<String?> createGroup(BuildContext context) async {
  final catalog = context.catalog;
  final name = await askText(
    context,
    title: 'Nouveau groupe',
    action: 'Créer',
    hint: 'Famille, Actu…',
    maxLength: 20,
    check: (text) => text.isEmpty
        ? 'Donnez un nom au groupe.'
        : catalog.groups.contains(text)
        ? 'Ce groupe existe déjà.'
        : null,
  );
  if (name == null) return null;
  await catalog.createGroup(name);
  if (context.mounted) await editGroup(context, name);
  return name;
}

/// Choix des favoris d'un groupe, et suppression du groupe.
Future<void> editGroup(BuildContext context, String group) =>
    showSheet(context, (sheet) {
      final catalog = sheet.catalog;
      final favorites = catalog.favoriteChannels();
      return FractionallySizedBox(
        heightFactor: 0.75,
        child: Column(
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
                      final confirmed = await confirm(
                        sheet,
                        title: 'Supprimer ce groupe ?',
                        message:
                            '« $group » disparaîtra. Ses chaînes resteront '
                            'dans vos favoris.',
                        action: 'Supprimer',
                      );
                      if (!confirmed) return;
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
        ),
      );
    });
