import 'package:flutter/foundation.dart';

/// Un flux d'une chaîne. Une même chaîne peut en avoir plusieurs, de qualité
/// ou de compression différentes.
@immutable
class StreamSource {
  const StreamSource({
    required this.name,
    required this.url,
    this.height,
    this.notes = const [],
    this.userAgent,
    this.referrer,
    this.backup = false,
  });

  /// Nom d'origine dans la playlist, par exemple « M6 HD ».
  final String name;
  final Uri url;

  /// Hauteur d'image annoncée, par exemple 1080. Absente si la playlist ne
  /// donne aucune indication.
  final int? height;

  /// Mentions entre crochets, par exemple « Geo-blocked » ou « Not 24/7 ».
  final List<String> notes;

  /// En-têtes HTTP exigés par certains flux, à transmettre au lecteur.
  final String? userAgent;
  final String? referrer;

  /// Flux de secours, absent des playlists de l'utilisateur : essayé seulement
  /// quand les autres ne marchent pas.
  final bool backup;

  /// Hauteur supposée quand elle n'est pas annoncée : entre SD et HD.
  int get rank => height ?? 540;
}

/// Une chaîne de la playlist, avec toutes ses versions.
@immutable
class Channel {
  const Channel({
    required this.name,
    required this.sources,
    this.tvgId = '',
    this.logo,
    this.categories = const [],
    this.aliases = const [],
    this.origins = const {},
    this.isVideo = false,
    this.duration,
    this.isPoster,
  });

  final String name;

  /// Jamais vide, la meilleure version en premier et les secours à la fin.
  final List<StreamSource> sources;
  final String tvgId;
  final Uri? logo;
  final List<String> categories;

  /// Clés des autres versions regroupées ici. Un favori enregistré avant le
  /// regroupement, ou sous une autre version, est ainsi retrouvé.
  final List<String> aliases;

  /// Sources de l'utilisateur où figure la chaîne.
  final Set<int> origins;

  /// Une vidéo enregistrée, à ranger dans la bibliothèque.
  final bool isVideo;

  /// Durée annoncée par la playlist, pour une vidéo.
  final Duration? duration;

  /// Format de l'image imposé par la playlist : affiche en hauteur, ou paysage.
  final bool? isPoster;

  Channel copyWith({
    String? name,
    List<StreamSource>? sources,
    String? tvgId,
    Uri? logo,
    List<String>? aliases,
    Set<int>? origins,
    bool? isVideo,
  }) => Channel(
    name: name ?? this.name,
    sources: sources ?? this.sources,
    tvgId: tvgId ?? this.tvgId,
    logo: logo ?? this.logo,
    categories: categories,
    aliases: aliases ?? this.aliases,
    origins: origins ?? this.origins,
    isVideo: isVideo ?? this.isVideo,
    duration: duration,
    isPoster: isPoster,
  );

  /// Clé des favoris. L'URL d'une chaîne change souvent, son identifiant non :
  /// on ne se rabat sur l'URL que faute d'identifiant. Celui d'une vidéo n'est
  /// pas fiable : une série entière peut avoir le même.
  String get key =>
      tvgId.isEmpty || isVideo ? sources.first.url.toString() : tvgId;

  /// Code pays ISO en minuscules. iptv-org l'encode dans l'identifiant :
  /// « 6ter.fr@SD » donne « fr ».
  String? get country => countryOf(tvgId);

  static String? countryOf(String tvgId) =>
      _countryPattern.firstMatch(tvgId)?.group(1)!.toLowerCase();

  static final _countryPattern = RegExp(r'\.([A-Za-z]{2})(?:@.*)?$');
}

/// Choix de qualité, valable pour toutes les chaînes.
enum StreamQuality {
  auto,
  high,
  medium,
  low;

  /// Hauteur d'image maximale de la qualité moyenne.
  static const mediumHeight = 720;

  /// La version qui convient le mieux parmi [sources], triées de la meilleure
  /// à la moins bonne.
  StreamSource pick(List<StreamSource> sources) {
    final own = sources.where((s) => !s.backup).toList();
    final usable = own.isEmpty ? sources : own;
    return switch (this) {
      auto || high => usable.first,
      medium => usable.firstWhere(
        (s) => s.rank <= mediumHeight,
        orElse: () => usable.last,
      ),
      low => usable.last,
    };
  }

  /// Beaucoup de flux contiennent eux-mêmes plusieurs qualités, entre
  /// lesquelles VLC choisit selon le débit. Ces options encadrent son choix.
  List<String> get vlcOptions => switch (this) {
    // Seul, VLC commence par la plus basse. On part de la meilleure :
    // `PlayerSession` descend si l'image se fige.
    auto || high => const [':adaptive-logic=highest'],
    medium => const [
      ':adaptive-logic=highest',
      ':adaptive-maxheight=$mediumHeight',
    ],
    low => const [':adaptive-logic=lowest'],
  };
}
