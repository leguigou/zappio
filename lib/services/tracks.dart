import 'package:flutter/foundation.dart';

/// Une langue ou des sous-titres proposés par la vidéo.
@immutable
class Track {
  const Track({required this.id, required this.label, this.language});

  final int id;

  /// Par exemple « Français · VFF », ou « Piste 2 » sans autre indication.
  final String label;

  /// Langue en clair, ou `null` si la vidéo ne la dit pas.
  final String? language;

  /// Réservée à une partie des dialogues ou du public : à ne prendre que si
  /// elle a été choisie telle quelle.
  bool get isSpecial => _special.hasMatch(label);

  static final _special = RegExp(
    r'forc|audiodescription|sourds|sdh|comment',
    caseSensitive: false,
  );
}

/// Pistes nommées par VLC, dont les noms ont la forme « Track 1 - [French] »
/// ou « VFF - [French] ».
List<Track> readTracks(Map<int, String> names) {
  final seen = <String, int>{};
  return [
    for (final (index, id) in (names.keys.toList()..sort()).indexed)
      _read(id, names[id]!, index + 1, seen),
  ];
}

Track _read(int id, String name, int number, Map<String, int> seen) {
  final match = _named.firstMatch(name.trim());
  final raw = (match?[2] ?? '').trim();
  final language = _unknown.hasMatch(raw)
      ? null
      : _languages[raw.toLowerCase()] ?? raw;
  final detail = (match?[1] ?? name).trim().replaceFirst(_forced, 'Forcés');
  final parts = [
    ?language,
    if (detail.isNotEmpty &&
        !_generic.hasMatch(detail) &&
        detail.toLowerCase() != language?.toLowerCase() &&
        detail.toLowerCase() != raw.toLowerCase())
      detail,
  ];
  var label = parts.isEmpty ? 'Piste $number' : parts.join(' · ');
  // Deux pistes de même nom doivent rester distinctes.
  final count = seen[label] = (seen[label] ?? 0) + 1;
  if (count > 1) label = '$label ($count)';
  return Track(id: id, label: label, language: language);
}

final _named = RegExp(r'^(.*?)(?:\s*-\s*)?\[([^\]]*)\]$');
final _forced = RegExp(r'\bforced\b', caseSensitive: false);
final _generic = RegExp(
  r'^(track|piste|audio|subtitles?|dvb subtitles?)?\s*\d*$',
  caseSensitive: false,
);
final _unknown = RegExp(r'^(und|undetermined|unknown|)$', caseSensitive: false);

/// La piste qui correspond à un choix fait sur une autre vidéo : la même, ou
/// à défaut la même langue.
Track? matchTrack(List<Track> tracks, String choice) {
  for (final track in tracks) {
    if (track.label == choice) return track;
  }
  final language = choice.split(' · ').first;
  return tracks
      .where((t) => t.language == language && !t.isSpecial)
      .firstOrNull;
}

const _languages = {
  'french': 'Français',
  'fra': 'Français',
  'fre': 'Français',
  'fr': 'Français',
  'english': 'Anglais',
  'eng': 'Anglais',
  'en': 'Anglais',
  'german': 'Allemand',
  'deu': 'Allemand',
  'ger': 'Allemand',
  'de': 'Allemand',
  'spanish': 'Espagnol',
  'spanish; castilian': 'Espagnol',
  'spa': 'Espagnol',
  'es': 'Espagnol',
  'italian': 'Italien',
  'ita': 'Italien',
  'it': 'Italien',
  'portuguese': 'Portugais',
  'por': 'Portugais',
  'pt': 'Portugais',
  'arabic': 'Arabe',
  'ara': 'Arabe',
  'ar': 'Arabe',
  'dutch': 'Néerlandais',
  'dutch; flemish': 'Néerlandais',
  'nld': 'Néerlandais',
  'dut': 'Néerlandais',
  'nl': 'Néerlandais',
  'japanese': 'Japonais',
  'jpn': 'Japonais',
  'ja': 'Japonais',
  'korean': 'Coréen',
  'kor': 'Coréen',
  'ko': 'Coréen',
  'chinese': 'Chinois',
  'zho': 'Chinois',
  'chi': 'Chinois',
  'zh': 'Chinois',
  'russian': 'Russe',
  'rus': 'Russe',
  'ru': 'Russe',
  'turkish': 'Turc',
  'tur': 'Turc',
  'tr': 'Turc',
  'polish': 'Polonais',
  'pol': 'Polonais',
  'pl': 'Polonais',
  'danish': 'Danois',
  'dan': 'Danois',
  'swedish': 'Suédois',
  'swe': 'Suédois',
  'norwegian': 'Norvégien',
  'nor': 'Norvégien',
  'finnish': 'Finnois',
  'fin': 'Finnois',
  'greek': 'Grec',
  'ell': 'Grec',
  'gre': 'Grec',
  'romanian': 'Roumain',
  'ron': 'Roumain',
  'rum': 'Roumain',
  'hebrew': 'Hébreu',
  'heb': 'Hébreu',
  'hindi': 'Hindi',
  'hin': 'Hindi',
  'ukrainian': 'Ukrainien',
  'ukr': 'Ukrainien',
  'breton': 'Breton',
  'corsican': 'Corse',
  'basque': 'Basque',
  // Codes des chaînes de la TNT.
  'qaa': 'Version originale',
  'qad': 'Audiodescription',
};
