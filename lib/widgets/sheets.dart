import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Panneau du bas, qui peut monter jusqu'en haut de l'écran.
Future<T?> showSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: builder,
    );

/// Marges du contenu : rien ne passe sous la barre de navigation d'Android.
EdgeInsets sheetPadding(BuildContext context) =>
    EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.paddingOf(context).bottom + 24);

/// Panneau du bas avec des listes de choix.
Future<void> showChoiceSheet(
  BuildContext context,
  List<Widget> Function(BuildContext sheet) children,
) => showSheet(
  context,
  (sheet) => SingleChildScrollView(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children(sheet),
    ),
  ),
);

/// Un choix, qui ferme le panneau.
class SheetChoice extends StatelessWidget {
  const SheetChoice({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.autofocus = false,
  });

  final String title;
  final String? subtitle;
  final bool selected;

  /// Choisi d'emblée par la télécommande.
  final bool autofocus;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(title),
    subtitle: subtitle == null
        ? null
        : Text(subtitle!, style: const TextStyle(color: ZColors.muted)),
    selected: selected,
    autofocus: autofocus,
    trailing: selected ? const Icon(Icons.check) : null,
    onTap: () {
      Navigator.pop(context);
      onTap();
    },
  );
}

class SheetHeading extends StatelessWidget {
  const SheetHeading(this.title, this.subtitle, {super.key});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        Text(subtitle, style: const TextStyle(color: ZColors.muted)),
      ],
    ),
  );
}
