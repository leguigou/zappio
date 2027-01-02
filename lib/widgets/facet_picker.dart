import 'package:material_ui/material_ui.dart';

import '../services/labels.dart';
import 'channel_filter.dart';
import 'sheets.dart';

/// Fait choisir une valeur de [filter], avec une recherche.
Future<void> pickFacet(BuildContext context, ChannelFilter filter) =>
    showSheet(context, (_) => _FacetPicker(filter));

class _FacetPicker extends StatefulWidget {
  const _FacetPicker(this.filter);

  final ChannelFilter filter;

  @override
  State<_FacetPicker> createState() => _FacetPickerState();
}

class _FacetPickerState extends State<_FacetPicker> {
  String _query = '';

  void _select(String? value) {
    Navigator.pop(context);
    widget.filter.onSelect(value);
  }

  @override
  Widget build(BuildContext context) {
    final filter = widget.filter;
    final query = normalize(_query.trim());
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
                  hintText: filter.hint,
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
                      title: Text(filter.all),
                      selected: filter.selected == null,
                      onTap: () => _select(null),
                    ),
                  for (final f in filter.facets)
                    if (normalize(f.label).contains(query))
                      ListTile(
                        leading: filter.leading == null
                            ? null
                            : Text(
                                filter.leading!(f.value),
                                style: const TextStyle(fontSize: 24),
                              ),
                        title: Text(f.label),
                        trailing: Text('${f.count}'),
                        selected: f.value == filter.selected,
                        onTap: () => _select(f.value),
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
