import 'package:flutter/foundation.dart';

/// Une chaîne issue d'une playlist M3U.
@immutable
class Channel {
  const Channel({
    required this.name,
    required this.url,
    this.tvgId = '',
    this.logo,
    this.categories = const [],
    this.quality,
    this.notes = const [],
    this.userAgent,
    this.referrer,
  });

  /// Nom sans la qualité ni les mentions (« France 24 », pas « France 24 (1080p) »).
  final String name;
  final Uri url;
  final String tvgId;
  final Uri? logo;
  final List<String> categories;

  /// Par exemple « 1080p ».
  final String? quality;

  /// Mentions entre crochets, par exemple « Geo-blocked » ou « Not 24/7 ».
  final List<String> notes;

  /// En-têtes HTTP exigés par certains flux, à transmettre au lecteur.
  final String? userAgent;
  final String? referrer;

  /// Clé des favoris. L'URL d'une chaîne change souvent, son identifiant non :
  /// on ne se rabat sur l'URL que faute d'identifiant.
  String get key => tvgId.isEmpty ? url.toString() : tvgId;

  /// Code pays ISO en minuscules. iptv-org l'encode dans l'identifiant :
  /// « 6ter.fr@SD » donne « fr ».
  String? get country =>
      _countryPattern.firstMatch(tvgId)?.group(1)!.toLowerCase();

  static final _countryPattern = RegExp(r'\.([A-Za-z]{2})(?:@.*)?$');
}
