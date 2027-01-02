import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:xml/xml_events.dart';

import '../../models/programme.dart';

/// Lit un guide au format XMLTV, compressé (gzip) ou non.
///
/// La lecture se fait par morceaux : décompressé, un guide complet pèse près de
/// cent mégaoctets, trop pour la mémoire d'un téléphone.
///
/// Les émissions sans titre ou sans horaire valable sont ignorées.
void parseXmltv(
  List<int> bytes, {
  required void Function(String id, String name) onChannel,
  required void Function(String channelId, Programme programme) onProgramme,
}) {
  var channelId = '';
  DateTime? start;
  DateTime? stop;
  String? field;

  /// Vrai dans l'âge conseillé, qui a sa propre `value` et parfois son icône.
  var inRating = false;
  final fields = <String, String>{};
  final text = StringBuffer();

  void read(XmlEvent event) {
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
            inRating = false;
          case 'rating':
            inRating = true;
          case 'icon' when !inRating && !fields.containsKey(name):
            final source = event.attributes
                .where((a) => a.name == 'src')
                .firstOrNull
                ?.value;
            if (source != null) fields[name] = source;
          case 'value' when inRating && !fields.containsKey(name):
            field = name;
            text.clear();
          case 'episode-num'
              when !fields.containsKey(name) &&
                  event.attributes.any(
                    (a) => a.name == 'system' && a.value == 'xmltv_ns',
                  ):
            field = name;
            text.clear();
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
        } else if (name == 'rating') {
          inRating = false;
        } else if (name == 'channel') {
          final displayName = fields['display-name'];
          if (displayName != null) onChannel(channelId, displayName);
        } else if (name == 'programme') {
          final title = fields['title'];
          final from = start;
          final to = stop;
          if (title == null || from == null || to == null) return;
          if (!to.isAfter(from)) return;
          final (season, episode) = parseEpisode(fields['episode-num']);
          onProgramme(
            channelId,
            Programme(
              title: title,
              start: from,
              stop: to,
              subtitle: fields['sub-title'],
              description: fields['desc'],
              category: fields['category'],
              image: fields['icon'],
              minimumAge: parseMinimumAge(fields['value']),
              season: season,
              episode: episode,
            ),
          );
        }
    }
  }

  final characters = utf8.decoder.startChunkedConversion(
    _TagSink(XmlEventDecoder().startChunkedConversion(_EventSink(read))),
  );
  final compressed = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  final input = compressed
      ? gzip.decoder.startChunkedConversion(characters)
      : characters;
  for (var i = 0; i < bytes.length; i += _chunk) {
    input.add(bytes.sublist(i, min(i + _chunk, bytes.length)));
  }
  input.close();
}

const _chunk = 32 * 1024;

/// Ne transmet le texte que jusqu'à la fin d'une balise : l'analyseur ne
/// reconnaît pas un « &amp; » coupé entre deux morceaux.
class _TagSink implements Sink<String> {
  _TagSink(this.output);

  final Sink<String> output;
  final _rest = StringBuffer();

  @override
  void add(String text) {
    final end = text.lastIndexOf('>') + 1;
    if (end > 0) {
      _rest.write(text.substring(0, end));
      output.add('$_rest');
      _rest.clear();
    }
    _rest.write(text.substring(end));
  }

  @override
  void close() {
    if (_rest.isNotEmpty) output.add('$_rest');
    output.close();
  }
}

class _EventSink implements Sink<List<XmlEvent>> {
  _EventSink(this.onEvent);

  final void Function(XmlEvent event) onEvent;

  @override
  void add(List<XmlEvent> events) => events.forEach(onEvent);

  @override
  void close() {}
}

/// Saison et épisode au format « xmltv_ns », numérotés à partir de zéro :
/// « 13.73. » est l'épisode 74 de la saison 14. Chacun peut manquer.
(int?, int?) parseEpisode(String? text) {
  final parts = (text ?? '').split('.');
  int? number(int index) {
    if (index >= parts.length) return null;
    // « 2/10 » : le troisième sur dix.
    final value = int.tryParse(parts[index].split('/').first.trim());
    return value == null || value < 0 ? null : value + 1;
  }

  return (number(0), number(1));
}

/// « -12 » donne 12. « Tout public » et « -0 » ne donnent rien.
int? parseMinimumAge(String? text) {
  final age = int.tryParse(_age.firstMatch(text ?? '')?.group(1) ?? '');
  return age == null || age == 0 ? null : age;
}

final _age = RegExp(r'^\s*[-+]?\s*(\d{1,2})\s*$');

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
