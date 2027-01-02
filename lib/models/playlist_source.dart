/// Une playlist ajoutée par l'utilisateur.
class PlaylistSource {
  const PlaylistSource({
    required this.id,
    required this.label,
    this.url,
    this.file,
    this.updatedAt,
    this.enabled = true,
    this.count = 0,
    this.videos = 0,
  });

  PlaylistSource.fromJson(Map<String, dynamic> json)
    : id = json['id'] as int,
      label = json['label'] as String,
      url = switch (json['url']) {
        final String url => Uri.parse(url),
        _ => null,
      },
      file = json['file'] as String?,
      updatedAt = switch (json['date']) {
        final int date => DateTime.fromMillisecondsSinceEpoch(date),
        _ => null,
      },
      enabled = json['enabled'] as bool,
      count = json['count'] as int,
      videos = json['videos'] as int? ?? 0;

  final int id;

  /// Nom affiché : hôte du site, nom du fichier, ou choisi par l'utilisateur.
  final String label;

  /// Adresse d'origine, absente pour un fichier local.
  final Uri? url;

  /// Nom du fichier importé, pour le reconnaître même renommé dans Zappio.
  final String? file;

  /// Dernier téléchargement, inconnu pour un fichier local.
  final DateTime? updatedAt;
  final bool enabled;

  /// Nombre de chaînes et de vidéos, avant réunion avec les autres sources.
  final int count;
  final int videos;

  PlaylistSource copyWith({
    String? label,
    String? file,
    DateTime? updatedAt,
    bool? enabled,
    int? count,
    int? videos,
  }) => PlaylistSource(
    id: id,
    url: url,
    file: file ?? this.file,
    label: label ?? this.label,
    updatedAt: updatedAt ?? this.updatedAt,
    enabled: enabled ?? this.enabled,
    count: count ?? this.count,
    videos: videos ?? this.videos,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'url': url?.toString(),
    'file': file,
    'date': updatedAt?.millisecondsSinceEpoch,
    'enabled': enabled,
    'count': count,
    'videos': videos,
  };
}
