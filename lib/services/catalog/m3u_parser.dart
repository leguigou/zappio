import '../../models/channel.dart';
import 'variants.dart';
import '../player/video_check.dart';

/// Le contenu fourni n'est pas une playlist exploitable.
class M3uFormatException implements Exception {
  const M3uFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

final _attribute = RegExp(r'([\w-]+)="([^"]*)"');
final _quality = RegExp(r'\s*\((\d{3,4})[pi]\)');
final _length = RegExp(r'^#EXTINF:\s*(\d+(?:\.\d+)?)');
final _note = RegExp(r'\s*\[([^\]]+)\]');

/// Analyse une playlist M3U et renvoie ses chaînes, dans l'ordre du fichier.
/// Les versions d'une même chaîne sont réunies.
///
/// [source] est l'adresse de la playlist : elle sert à résoudre les chemins
/// relatifs. Sans elle (fichier local), les entrées relatives sont ignorées.
///
/// Un fichier `.m3u8` peut aussi décrire un flux HLS unique (segments ou
/// qualités) au lieu d'une liste de chaînes. Dans ce cas, c'est [source]
/// elle-même qui est la chaîne.
List<Channel> parseM3u(String content, {Uri? source}) {
  if (content.contains('#EXT-X-')) {
    if (source == null) {
      throw const M3uFormatException(
        'Ce fichier décrit un flux vidéo unique, pas une liste de chaînes. '
        'Importez-le plutôt par son adresse.',
      );
    }
    final name = _nameFromUrl(source);
    return [
      Channel(
        name: name,
        sources: [StreamSource(name: name, url: source)],
      ),
    ];
  }

  final channels = <Channel>[];
  _Entry? entry;
  for (final raw in content.split(_lineBreak)) {
    final line = raw.trim();
    if (line.isEmpty) continue;

    if (line.startsWith('#EXTINF:')) {
      entry = _Entry.fromExtInf(line);
    } else if (line.startsWith('#EXTGRP:')) {
      entry?.group ??= line.substring('#EXTGRP:'.length).trim();
    } else if (line.startsWith('#EXTVLCOPT:')) {
      entry?.addVlcOption(line.substring('#EXTVLCOPT:'.length));
    } else if (!line.startsWith('#')) {
      final channel = entry?.toChannel(line, source);
      if (channel != null) channels.add(channel);
      entry = null;
    }
  }

  if (channels.isEmpty) {
    throw const M3uFormatException(
      'Aucune chaîne trouvée : ce contenu ne semble pas être une playlist M3U.',
    );
  }
  return groupVariants(channels);
}

final _lineBreak = RegExp(r'\r\n|\r|\n');

String _nameFromUrl(Uri url) => url.host.isEmpty ? 'Flux' : url.host;

String? _nonEmpty(String? value) {
  final trimmed = value?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

class _Entry {
  _Entry.fromExtInf(String line) {
    final attributes = {
      for (final m in _attribute.allMatches(line))
        m.group(1)!.toLowerCase(): m.group(2)!,
    };
    tvgId = attributes['tvg-id']?.trim() ?? '';
    tvgName = _nonEmpty(attributes['tvg-name']);
    logo = _nonEmpty(attributes['tvg-logo']);
    group = _nonEmpty(attributes['group-title']);
    type = _nonEmpty(attributes['type'] ?? attributes['tvg-type']);
    format = _nonEmpty(attributes['format']);
    seconds = double.tryParse(_length.firstMatch(line)?.group(1) ?? '');
    userAgent = _nonEmpty(attributes['http-user-agent']);
    referrer = _nonEmpty(attributes['http-referrer']);

    // Le titre suit la première virgule hors guillemets : les attributs
    // comme le titre peuvent eux-mêmes en contenir.
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      if (line[i] == '"') quoted = !quoted;
      if (line[i] == ',' && !quoted) {
        title = line.substring(i + 1).trim();
        break;
      }
    }
  }

  late final String tvgId;
  late final String? tvgName;
  late final String? logo;

  /// « video » ou « live », quand l'adresse ne suffit pas à le dire.
  late final String? type;

  /// « affiche » ou « paysage », pour l'image d'une vidéo.
  late final String? format;
  late final double? seconds;
  String title = '';
  String? group;
  String? userAgent;
  String? referrer;

  void addVlcOption(String option) {
    final separator = option.indexOf('=');
    if (separator < 0) return;
    final value = _nonEmpty(option.substring(separator + 1));
    switch (option.substring(0, separator).trim()) {
      case 'http-user-agent':
        userAgent = value ?? userAgent;
      case 'http-referrer':
        referrer = value ?? referrer;
    }
  }

  Channel? toChannel(String location, Uri? source) {
    var url = Uri.tryParse(location);
    if (url != null && !url.hasScheme) url = source?.resolveUri(url);
    if (url == null) return null;

    final notes = [
      for (final m in _note.allMatches(title))
        for (final note in m.group(1)!.split(';'))
          if (note.trim().isNotEmpty) note.trim(),
    ];
    final cleaned = title.replaceAll(_quality, '').replaceAll(_note, '').trim();
    final name = _nonEmpty(cleaned) ?? tvgName ?? _nameFromUrl(url);
    final height = _quality.firstMatch(title)?.group(1);
    final logoUrl = logo == null ? null : Uri.tryParse(logo!);
    final isVideo = switch (type?.toLowerCase()) {
      'video' || 'vod' || 'movie' || 'movies' || 'series' => true,
      'live' || 'stream' || 'channel' => false,
      // Un identifiant de chaîne (« 6ter.fr ») l'emporte sur l'adresse.
      _ => hasVideoExtension(url) && Channel.countryOf(tvgId) == null,
    };
    return Channel(
      isVideo: isVideo,
      isPoster: switch (format?.toLowerCase()) {
        'affiche' || 'portrait' || 'poster' => true,
        'paysage' || 'landscape' => false,
        _ => null,
      },
      duration: isVideo && (seconds ?? 0) > 0
          ? Duration(seconds: seconds!.round())
          : null,
      name: name,
      tvgId: tvgId,
      logo: switch (logoUrl?.scheme) {
        'http' || 'https' => logoUrl,
        _ => null,
      },
      categories: [
        for (final c in (group ?? '').split(';'))
          // « Undefined » est la façon d'iptv-org de dire « aucune ».
          if (c.trim().isNotEmpty && c.trim() != 'Undefined') c.trim(),
      ],
      sources: [
        StreamSource(
          name: name,
          url: url,
          height: height == null
              ? splitQuality(name).height
              : int.parse(height),
          notes: notes,
          userAgent: userAgent,
          referrer: referrer,
        ),
      ],
    );
  }
}
