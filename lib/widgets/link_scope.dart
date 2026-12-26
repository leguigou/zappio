import 'package:flutter/widgets.dart';

import '../services/device_link.dart';

/// Le lien entre un téléphone et une télé, du côté de cet appareil.
class LinkScope extends InheritedWidget {
  const LinkScope({super.key, this.tv, this.phone, required super.child});

  /// Présent sur une télé.
  final TvLink? tv;

  /// Présent sur un téléphone.
  final PhoneLink? phone;

  static LinkScope? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LinkScope>();

  @override
  bool updateShouldNotify(LinkScope oldWidget) => false;
}
