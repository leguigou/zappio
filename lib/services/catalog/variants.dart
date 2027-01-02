import '../../models/channel.dart';
import '../labels.dart';

/// Hauteur d'image correspondant à chaque mention de qualité.
const _heights = {
  '8k': 4320,
  '4k': 2160,
  'uhd': 2160,
  'ᵁᴴᴰ': 2160,
  '⁴ᴷ': 2160,
  'fhd': 1080,
  'ᶠᴴᴰ': 1080,
  'hd': 720,
  'ᴴᴰ': 720,
  'hq': 720,
  'sd': 480,
  'ˢᴰ': 480,
  'lq': 360,
};

/// Une mention de qualité ou de compression en fin de nom : « HD », « 4K »,
/// « (1080p) », « | HEVC »…
final _mention = RegExp(
  r'[\s\-|:_(\[]+(8K|4K|UHD|FHD|HD|SD|HQ|LQ|ᵁᴴᴰ|⁴ᴷ|ᶠᴴᴰ|ᴴᴰ|ˢᴰ'
  r'|HDR|HEVC|AVC|[HX]\.?26[45]|\d{3,4}[pi])[)\]]?\s*$',
  caseSensitive: false,
);

/// Même mention collée à la fin d'un identifiant : « TF1HD.fr ».
final _idMention = RegExp(r'(uhd|fhd|hd|sd|4k)(?=\.[a-z]{2}$|$)');

/// Nom sans ses mentions de qualité, et hauteur d'image qu'elles annoncent.
({String name, int? height}) splitQuality(String name) {
  int? height;
  var rest = name;
  for (;;) {
    final match = _mention.firstMatch(rest);
    // « HD » seul est un nom, pas une mention.
    if (match == null || match.start == 0) break;
    final word = match.group(1)!;
    height ??=
        _heights[word.toLowerCase()] ??
        _heights[word] ??
        (RegExp(r'^\d+[pi]$', caseSensitive: false).hasMatch(word)
            ? int.parse(word.substring(0, word.length - 1))
            : null);
    rest = rest.substring(0, match.start);
  }
  return (name: rest.trim(), height: height);
}

/// Réunit les versions d'une même chaîne.
///
/// L'identifiant ne suffit pas : « France 24 » et « France 24 Arabic » ont le
/// même. Il faut aussi le même nom, une fois la qualité mise à part.
List<Channel> groupVariants(List<Channel> channels) {
  final groups = <String, List<Channel>>{};
  for (final channel in channels) {
    groups.putIfAbsent(_groupKey(channel), () => []).add(channel);
  }
  return [
    for (final group in groups.values)
      if (_areVersions(group)) _merge(group) else ..._byAddress(group),
  ];
}

/// Deux vidéos peuvent porter le même titre. Ce sont deux versions de la même
/// seulement si leurs qualités annoncées diffèrent.
bool _areVersions(List<Channel> group) {
  if (!group.first.isVideo) return true;
  final heights = <int>{};
  final urls = {
    for (final c in group)
      for (final s in c.sources) s.url: s,
  };
  return urls.length == 1 ||
      urls.values.every((s) => s.height != null && heights.add(s.height!));
}

Iterable<Channel> _byAddress(List<Channel> group) {
  final groups = <String, List<Channel>>{};
  for (final channel in group) {
    groups.putIfAbsent(channel.key, () => []).add(channel);
  }
  return groups.values.map(_merge);
}

String _groupKey(Channel channel) {
  final name = normalize(splitQuality(channel.name).name);
  final id = channel.isVideo
      ? ''
      : channel.tvgId.split('@').first.toLowerCase();
  if (id.isNotEmpty) return '${id.replaceFirst(_idMention, '')}\n$name';
  // Sans identifiant, deux pays peuvent avoir une chaîne du même nom : on
  // exige aussi la même catégorie, « FR | HD » et « FR | SD » se valant.
  final categories = {
    for (final category in channel.categories) splitQuality(category).name,
  };
  final kind = channel.isVideo ? 'vidéo' : '';
  return '$kind\n$name\n${normalize(categories.join(';'))}';
}

Channel _merge(List<Channel> group) {
  if (group.length == 1) return group.single;
  final byUrl = {
    for (final channel in group.reversed)
      for (final source in channel.sources) source.url: source,
  };
  // Ordre d'origine conservé à qualité égale : le tri de Dart ne le garantit
  // pas, d'où l'indice.
  final sources = byUrl.values.toList().reversed.indexed.toList()
    ..sort((a, b) {
      final byHeight = b.$2.rank.compareTo(a.$2.rank);
      if (byHeight != 0) return byHeight;
      final byNotes = a.$2.notes.length.compareTo(b.$2.notes.length);
      return byNotes != 0 ? byNotes : a.$1.compareTo(b.$1);
    });
  final first = group.first;
  return Channel(
    name: splitQuality(first.name).name,
    tvgId: first.tvgId,
    logo: group.map((c) => c.logo).nonNulls.firstOrNull,
    categories: {for (final c in group) ...c.categories}.toList(),
    sources: [for (final (_, source) in sources) source],
    origins: {for (final c in group) ...c.origins},
    isVideo: first.isVideo,
    duration: group.map((c) => c.duration).nonNulls.firstOrNull,
    isPoster: group.map((c) => c.isPoster).nonNulls.firstOrNull,
    aliases: {
      ...first.aliases,
      for (final c in group.skip(1)) ...[c.key, ...c.aliases],
    }.where((key) => key != first.key).toList(),
  );
}
