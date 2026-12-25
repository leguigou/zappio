import 'package:flutter/foundation.dart';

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
  });

  final String title;
  final DateTime start;
  final DateTime stop;
  final String? subtitle;
  final String? description;
  final String? category;

  /// Part déjà diffusée, entre 0 et 1.
  double progressAt(DateTime now) =>
      (now.difference(start).inSeconds / stop.difference(start).inSeconds)
          .clamp(0, 1);
}
