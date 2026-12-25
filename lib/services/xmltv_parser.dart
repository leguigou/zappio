import 'package:xml/xml_events.dart';

import '../models/programme.dart';

/// Lit un guide au format XMLTV, sans le charger entier en arbre : un guide
/// complet pèse plusieurs dizaines de mégaoctets.
///
/// Les émissions sans titre ou sans horaire valable sont ignorées.
void parseXmltv(
  String content, {
  required void Function(String id, String name) onChannel,
  required void Function(String channelId, Programme programme) onProgramme,
}) {
  var channelId = '';
  DateTime? start;
  DateTime? stop;
  String? field;
  final fields = <String, String>{};
  final text = StringBuffer();

  for (final event in parseEvents(content)) {
    switch (event) {
      case XmlStartElementEvent(:final name, :final isSelfClosing):
        switch (name) {
          case 'channel' || 'programme':
            final attributes = {
              for (final a in event.attributes) a.name: a.value,
            };
            channelId = attributes[name == 'channel' ? 'id' : 'channel'] ?? '';
            start = parseXmltvDate(attributes['start']);
            stop = parseXmltvDate(attributes['stop']);
            fields.clear();
          case 'display-name' || 'title' || 'sub-title' || 'desc' || 'category'
              // Le premier l'emporte : les suivants sont des variantes.
              when !isSelfClosing && !fields.containsKey(name):
            field = name;
            text.clear();
        }
      case XmlTextEvent(:final value) || XmlCDATAEvent(:final value):
        if (field != null) text.write(value);
      case XmlEndElementEvent(:final name):
        if (name == field) {
          final value = text.toString().trim();
          if (value.isNotEmpty) fields[name] = value;
          field = null;
        } else if (name == 'channel') {
          final displayName = fields['display-name'];
          if (displayName != null) onChannel(channelId, displayName);
        } else if (name == 'programme') {
          final title = fields['title'];
          if (title == null || start == null || stop == null) continue;
          if (!stop.isAfter(start)) continue;
          onProgramme(
            channelId,
            Programme(
              title: title,
              start: start,
              stop: stop,
              subtitle: fields['sub-title'],
              description: fields['desc'],
              category: fields['category'],
            ),
          );
        }
    }
  }
}

final _date = RegExp(
  r'^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)?\s*(?:([+-])(\d\d)(\d\d))?',
);

/// « 20261224205000 +0100 ». Sans décalage, l'heure est en temps universel.
DateTime? parseXmltvDate(String? text) {
  final match = text == null ? null : _date.firstMatch(text.trim());
  if (match == null) return null;
  int part(int index) => int.parse(match.group(index) ?? '0');
  final offset = Duration(hours: part(8), minutes: part(9));
  final time = DateTime.utc(
    part(1),
    part(2),
    part(3),
    part(4),
    part(5),
    part(6),
  );
  return match.group(7) == '-' ? time.add(offset) : time.subtract(offset);
}
