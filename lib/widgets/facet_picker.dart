import 'package:material_ui/material_ui.dart';

import '../services/catalog.dart';
import '../services/labels.dart';

/// Résultat du choix. `null` renvoyé par la feuille signifie « fermée sans
/// choisir », à distinguer de [value] nul, qui veut dire « tout afficher ».
typedef FacetChoice = ({String? value});

Future<FacetChoice?> pickFacet(
  BuildContext context, {
  required String title,
  required String allLabel,
  required List<Facet> facets,
  required String? selected,
  String Function(String value)? leading,
}) {
  return showModalBottomSheet<FacetChoice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _FacetPicker(
      title: title,
      allLabel: allLabel,
      facets: facets,
      selected: selected,
      leading: leading,
    ),
  );
}

class _FacetPicker extends StatefulWidget {
  const _FacetPicker({
    required this.title,
    required this.allLabel,
    required this.facets,
    required this.selected,
    required this.leading,
  });

  final String title;
  final String allLabel;
  final List<Facet> facets;
  final String? selected;
  final String Function(String value)? leading;

  @override
  State<_FacetPicker> createState() => _FacetPickerState();
}

class _FacetPickerState extends State<_FacetPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = normalize(_query.trim());
    final facets = [
      for (final f in widget.facets)
        if (normalize(f.label).contains(query)) f,
    ];
    return FractionallySizedBox(
      heightFactor: 0.8,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                decoration: InputDecoration(
                  hintText: widget.title,
                  prefixIcon: const Icon(Icons.search),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  if (query.isEmpty)
                    ListTile(
                      title: Text(widget.allLabel),
                      selected: widget.selected == null,
                      onTap: () => Navigator.pop(context, (value: null)),
                    ),
                  for (final f in facets)
                    ListTile(
                      leading: widget.leading == null
                          ? null
                          : Text(
                              widget.leading!(f.value),
                              style: const TextStyle(fontSize: 24),
                            ),
                      title: Text(f.label),
                      trailing: Text('${f.count}'),
                      selected: f.value == widget.selected,
                      onTap: () => Navigator.pop(context, (value: f.value)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
