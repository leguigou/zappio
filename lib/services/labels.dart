/// Libellés français des valeurs techniques présentes dans les playlists.
library;

import '../models/channel.dart';
import '../models/programme.dart';
import 'availability.dart';

String categoryLabel(String category) => _categories[category] ?? category;

String countryLabel(String code) => _countries[code] ?? code.toUpperCase();

bool isCountry(String code) => _countries.containsKey(code);

/// Code d'un pays écrit en toutes lettres, comme « France ».
String? countryCode(String label) => _codes[normalize(label.trim())];

final _codes = {
  for (final MapEntry(:key, :value) in _countries.entries)
    normalize(value): key,
};

/// Drapeau emoji d'un code pays.
String countryFlag(String code) {
  // iptv-org utilise « uk », Unicode ne connaît que le code officiel « gb ».
  final iso = code == 'uk' ? 'gb' : code;
  return String.fromCharCodes([
    for (final unit in iso.codeUnits) unit - 0x61 + 0x1F1E6,
  ]);
}

String noteLabel(String note) => switch (note) {
  'Geo-blocked' => 'Bloquée selon le pays',
  'Not 24/7' => 'Pas en continu',
  _ => note,
};

/// Pourquoi une chaîne est grisée, ou `null` si elle ne l'est pas.
String? unavailableLabel(ChannelState? state) => switch (state) {
  ChannelState.blocked => 'Accès bloqué',
  ChannelState.down => 'Hors service',
  ChannelState.working || null => null,
};

/// « 1 chaîne », « 11 335 chaînes ».
String counted(int count, String noun) =>
    '${thousands(count)} ${plural(count, noun)}';

String plural(int count, String noun) => count > 1 ? '${noun}s' : noun;

/// Résumé d'une chaîne : « 🇫🇷 · 1080p · 2 versions · Infos ».
String channelDetails(Channel channel) {
  final country = channel.country;
  final best = channel.sources.first;
  final versions = channel.sources.where((s) => !s.backup).length;
  return [
    if (country != null) countryFlag(country),
    if (channel.duration case final duration?) videoLength(duration),
    if (best.height != null) '${best.height}p',
    if (versions > 1) '$versions versions',
    ...channel.categories.map(categoryLabel),
    ...best.notes.map(noteLabel),
  ].join(' · ');
}

/// « 20:50 », à l'heure du téléphone.
String clock(DateTime time) {
  final local = time.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// « Aujourd’hui », « Demain », puis « Sam. 26 ».
String dayLabel(DateTime day, DateTime now) {
  final local = day.toLocal(), today = now.toLocal();
  final days = DateTime.utc(
    local.year,
    local.month,
    local.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (days) {
    0 => 'Aujourd’hui',
    1 => 'Demain',
    _ => '${_weekdays[local.weekday - 1]} ${local.day}',
  };
}

const _weekdays = ['Lun.', 'Mar.', 'Mer.', 'Jeu.', 'Ven.', 'Sam.', 'Dim.'];

String guideStatus(DateTime? updated) {
  if (updated == null) return 'pas encore téléchargé';
  return 'mis à jour le ${shortDate(updated)}';
}

/// Durée d'une vidéo : « 1 h 42 », « 24 min » ou « 45 s ».
String videoLength(Duration time) {
  if (time.inMinutes == 0) return '${time.inSeconds} s';
  final minutes = (time.inSeconds / 60).round();
  if (minutes < 60) return '$minutes min';
  final rest = minutes % 60;
  return '${minutes ~/ 60} h${rest == 0 ? '' : ' ${'$rest'.padLeft(2, '0')}'}';
}

/// Instant d'une vidéo : `4:07`, ou `1:04:07`.
String playTime(Duration time) {
  String two(int value) => '$value'.padLeft(2, '0');
  final minutes = time.inMinutes % 60, seconds = two(time.inSeconds % 60);
  return time.inHours > 0
      ? '${time.inHours}:${two(minutes)}:$seconds'
      : '$minutes:$seconds';
}

/// Durée affichée comme sur un lecteur : `4:07`.
String delay(Duration duration) =>
    '${duration.inMinutes}:'
    '${'${duration.inSeconds % 60}'.padLeft(2, '0')}';

String shortDate(DateTime date) {
  final local = date.toLocal();
  return '${local.day}/${local.month} à ${clock(local)}';
}

/// `11335` devient `11 335`.
String thousands(int number) => '$number'.replaceAllMapped(
  RegExp(r'(?<=\d)(?=(\d{3})+$)'),
  (_) => '\u202f',
);

/// « Saison 14, épisode 74 », ou `null` si le guide n'en dit rien.
String? episodeLabel(Programme programme) =>
    switch ((programme.season, programme.episode)) {
      (final season?, final episode?) => 'Saison $season, épisode $episode',
      (final season?, null) => 'Saison $season',
      (null, final episode?) => 'Épisode $episode',
      _ => null,
    };

String timeRange(Programme programme) =>
    '${clock(programme.start)} – ${clock(programme.stop)}';

String qualityLabel(StreamQuality quality) => switch (quality) {
  StreamQuality.auto => 'Automatique',
  StreamQuality.high => 'Haute',
  StreamQuality.medium => 'Moyenne',
  StreamQuality.low => 'Basse',
};

/// Minuscules sans accents, pour la recherche et le tri.
/// « En ce moment, jusqu'à 21:05 » ou « Demain · 21:05 – 22:40 ».
String broadcastTime(Programme programme, DateTime now) =>
    programme.start.isAfter(now)
    ? '${dayLabel(programme.start, now)} · ${timeRange(programme)}'
    : 'En ce moment, jusqu’à ${clock(programme.stop)}';

/// Les mots d'une recherche, à retrouver dans n'importe quel ordre.
List<String> searchWords(String query) =>
    normalize(query).split(' ').where((w) => w.isNotEmpty).toList();

String normalize(String text) => text.toLowerCase().replaceAllMapped(
  _accented,
  (m) => _plain[_accents.indexOf(m[0]!)],
);

const _accents = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ’';
const _plain = "aaaaaaceeeeiiiinooooouuuuyy'";
final _accented = RegExp('[$_accents]');

const _categories = {
  'General': 'Généraliste',
  'News': 'Infos',
  'Entertainment': 'Divertissement',
  'Religious': 'Religion',
  'Movies': 'Films',
  'Music': 'Musique',
  'Sports': 'Sport',
  'Series': 'Séries',
  'Kids': 'Enfants',
  'Documentary': 'Documentaires',
  'Education': 'Éducation',
  'Culture': 'Culture',
  'Comedy': 'Humour',
  'Animation': 'Animation',
  'Legislative': 'Parlement',
  'Lifestyle': 'Art de vivre',
  'Classic': 'Classiques',
  'Business': 'Économie',
  'Shop': 'Télé-achat',
  'Outdoor': 'Plein air',
  'Travel': 'Voyage',
  'Cooking': 'Cuisine',
  'Family': 'Famille',
  'Public': 'Service public',
  'Auto': 'Auto',
  'Science': 'Science',
  'Weather': 'Météo',
  'Relax': 'Détente',
  'Interactive': 'Interactif',
};

const _countries = {
  'ad': 'Andorre',
  'ae': 'Émirats arabes unis',
  'af': 'Afghanistan',
  'ag': 'Antigua-et-Barbuda',
  'ai': 'Anguilla',
  'al': 'Albanie',
  'am': 'Arménie',
  'ao': 'Angola',
  'ar': 'Argentine',
  'as': 'Samoa américaines',
  'at': 'Autriche',
  'au': 'Australie',
  'aw': 'Aruba',
  'ax': 'Îles Åland',
  'az': 'Azerbaïdjan',
  'ba': 'Bosnie-Herzégovine',
  'bb': 'Barbade',
  'bd': 'Bangladesh',
  'be': 'Belgique',
  'bf': 'Burkina Faso',
  'bg': 'Bulgarie',
  'bh': 'Bahreïn',
  'bi': 'Burundi',
  'bj': 'Bénin',
  'bl': 'Saint-Barthélemy',
  'bm': 'Bermudes',
  'bn': 'Brunei',
  'bo': 'Bolivie',
  'bq': 'Bonaire',
  'br': 'Brésil',
  'bs': 'Bahamas',
  'bt': 'Bhoutan',
  'bw': 'Botswana',
  'by': 'Biélorussie',
  'bz': 'Belize',
  'ca': 'Canada',
  'cd': 'Congo (RDC)',
  'cf': 'Centrafrique',
  'cg': 'Congo',
  'ch': 'Suisse',
  'ci': 'Côte d’Ivoire',
  'ck': 'Îles Cook',
  'cl': 'Chili',
  'cm': 'Cameroun',
  'cn': 'Chine',
  'co': 'Colombie',
  'cr': 'Costa Rica',
  'cu': 'Cuba',
  'cv': 'Cap-Vert',
  'cw': 'Curaçao',
  'cy': 'Chypre',
  'cz': 'Tchéquie',
  'de': 'Allemagne',
  'dj': 'Djibouti',
  'dk': 'Danemark',
  'dm': 'Dominique',
  'do': 'République dominicaine',
  'dz': 'Algérie',
  'ec': 'Équateur',
  'ee': 'Estonie',
  'eg': 'Égypte',
  'eh': 'Sahara occidental',
  'er': 'Érythrée',
  'es': 'Espagne',
  'et': 'Éthiopie',
  'fi': 'Finlande',
  'fj': 'Fidji',
  'fm': 'Micronésie',
  'fo': 'Îles Féroé',
  'fr': 'France',
  'ga': 'Gabon',
  'gd': 'Grenade',
  'ge': 'Géorgie',
  'gf': 'Guyane',
  'gg': 'Guernesey',
  'gh': 'Ghana',
  'gi': 'Gibraltar',
  'gl': 'Groenland',
  'gm': 'Gambie',
  'gn': 'Guinée',
  'gp': 'Guadeloupe',
  'gq': 'Guinée équatoriale',
  'gr': 'Grèce',
  'gt': 'Guatemala',
  'gu': 'Guam',
  'gw': 'Guinée-Bissau',
  'gy': 'Guyana',
  'hk': 'Hong Kong',
  'hn': 'Honduras',
  'hr': 'Croatie',
  'ht': 'Haïti',
  'hu': 'Hongrie',
  'id': 'Indonésie',
  'ie': 'Irlande',
  'il': 'Israël',
  'im': 'Île de Man',
  'in': 'Inde',
  'iq': 'Irak',
  'ir': 'Iran',
  'is': 'Islande',
  'it': 'Italie',
  'je': 'Jersey',
  'jm': 'Jamaïque',
  'jo': 'Jordanie',
  'jp': 'Japon',
  'ke': 'Kenya',
  'kg': 'Kirghizistan',
  'kh': 'Cambodge',
  'ki': 'Kiribati',
  'km': 'Comores',
  'kn': 'Saint-Christophe-et-Niévès',
  'kp': 'Corée du Nord',
  'kr': 'Corée du Sud',
  'kw': 'Koweït',
  'ky': 'Îles Caïmans',
  'kz': 'Kazakhstan',
  'la': 'Laos',
  'lb': 'Liban',
  'lc': 'Sainte-Lucie',
  'li': 'Liechtenstein',
  'lk': 'Sri Lanka',
  'lr': 'Liberia',
  'ls': 'Lesotho',
  'lt': 'Lituanie',
  'lu': 'Luxembourg',
  'lv': 'Lettonie',
  'ly': 'Libye',
  'ma': 'Maroc',
  'mc': 'Monaco',
  'md': 'Moldavie',
  'me': 'Monténégro',
  'mf': 'Saint-Martin',
  'mg': 'Madagascar',
  'mh': 'Îles Marshall',
  'mk': 'Macédoine du Nord',
  'ml': 'Mali',
  'mm': 'Birmanie',
  'mn': 'Mongolie',
  'mo': 'Macao',
  'mq': 'Martinique',
  'mr': 'Mauritanie',
  'ms': 'Montserrat',
  'mt': 'Malte',
  'mu': 'Maurice',
  'mv': 'Maldives',
  'mw': 'Malawi',
  'mx': 'Mexique',
  'my': 'Malaisie',
  'mz': 'Mozambique',
  'na': 'Namibie',
  'nc': 'Nouvelle-Calédonie',
  'ne': 'Niger',
  'ng': 'Nigeria',
  'ni': 'Nicaragua',
  'nl': 'Pays-Bas',
  'no': 'Norvège',
  'np': 'Népal',
  'nr': 'Nauru',
  'nz': 'Nouvelle-Zélande',
  'om': 'Oman',
  'pa': 'Panama',
  'pe': 'Pérou',
  'pf': 'Polynésie française',
  'pg': 'Papouasie-Nouvelle-Guinée',
  'ph': 'Philippines',
  'pk': 'Pakistan',
  'pl': 'Pologne',
  'pm': 'Saint-Pierre-et-Miquelon',
  'pr': 'Porto Rico',
  'ps': 'Palestine',
  'pt': 'Portugal',
  'pw': 'Palaos',
  'py': 'Paraguay',
  'qa': 'Qatar',
  're': 'La Réunion',
  'ro': 'Roumanie',
  'rs': 'Serbie',
  'ru': 'Russie',
  'rw': 'Rwanda',
  'sa': 'Arabie saoudite',
  'sb': 'Îles Salomon',
  'sc': 'Seychelles',
  'sd': 'Soudan',
  'se': 'Suède',
  'sg': 'Singapour',
  'si': 'Slovénie',
  'sk': 'Slovaquie',
  'sl': 'Sierra Leone',
  'sm': 'Saint-Marin',
  'sn': 'Sénégal',
  'so': 'Somalie',
  'sr': 'Suriname',
  'ss': 'Soudan du Sud',
  'st': 'Sao Tomé-et-Principe',
  'sv': 'Salvador',
  'sx': 'Sint Maarten',
  'sy': 'Syrie',
  'sz': 'Eswatini',
  'tc': 'Îles Turques-et-Caïques',
  'td': 'Tchad',
  'tg': 'Togo',
  'th': 'Thaïlande',
  'tj': 'Tadjikistan',
  'tl': 'Timor oriental',
  'tm': 'Turkménistan',
  'tn': 'Tunisie',
  'to': 'Tonga',
  'tr': 'Turquie',
  'tt': 'Trinité-et-Tobago',
  'tv': 'Tuvalu',
  'tw': 'Taïwan',
  'tz': 'Tanzanie',
  'ua': 'Ukraine',
  'ug': 'Ouganda',
  'uk': 'Royaume-Uni',
  'us': 'États-Unis',
  'uy': 'Uruguay',
  'uz': 'Ouzbékistan',
  'va': 'Vatican',
  'vc': 'Saint-Vincent-et-les-Grenadines',
  've': 'Venezuela',
  'vg': 'Îles Vierges britanniques',
  'vi': 'Îles Vierges américaines',
  'vn': 'Viêt Nam',
  'vu': 'Vanuatu',
  'wf': 'Wallis-et-Futuna',
  'ws': 'Samoa',
  'xk': 'Kosovo',
  'ye': 'Yémen',
  'yt': 'Mayotte',
  'za': 'Afrique du Sud',
  'zm': 'Zambie',
  'zw': 'Zimbabwe',
};
