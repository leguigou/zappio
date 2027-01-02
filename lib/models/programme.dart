import 'package:flutter/foundation.dart';

import 'channel.dart';

/// Une émission du guide TV.
@immutable
class Programme {
  const Programme({
    required this.title,
    required this.start,
    required this.stop,
    this.subtitle,
    this.description,
    this.category,
    this.image,
    this.minimumAge,
    this.season,
    this.episode,
  });

  final String title;
  final DateTime start;
  final DateTime stop;
  final String? subtitle;
  final String? description;
  final String? category;

  /// Adresse d'une photo de l'émission.
  final String? image;

  /// Âge conseillé (10, 12, 16 ou 18), ou `null` pour tous les publics.
  final int? minimumAge;
  final int? season;
  final int? episode;

  /// Part déjà diffusée, entre 0 et 1.
  double progressAt(DateTime now) =>
      (now.difference(start).inSeconds / stop.difference(start).inSeconds)
          .clamp(0, 1);
}

/// Une émission et la chaîne où la regarder.
typedef Broadcast = ({Channel channel, Programme programme});
