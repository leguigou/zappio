import 'package:flutter/widgets.dart';

import 'services/availability.dart';
import 'services/catalog/catalog.dart';
import 'services/sync/device_link.dart';
import 'services/guide/guide.dart';
import 'services/updates.dart';

/// Met [T] à la portée de tous les écrans, redessinés quand il change.
class Provided<T extends Listenable> extends InheritedNotifier<T> {
  const Provided(T? value, {super.key, required super.child})
    : super(notifier: value);
}

/// Dit aux écrans communs au téléphone et à la télé où ils se trouvent.
class DeviceScope extends InheritedWidget {
  const DeviceScope({super.key, required this.isTv, required super.child});

  final bool isTv;

  @override
  bool updateShouldNotify(DeviceScope oldWidget) => isTv != oldWidget.isTv;
}

/// Ce que l'application partage entre ses écrans.
extension AppScope on BuildContext {
  Catalog get catalog => _watch<Catalog>()!;
  Guide get guide => _watch<Guide>()!;
  Availability get availability => _watch<Availability>()!;
  Updates get updates => _watch<Updates>()!;

  /// Lien avec l'autre appareil : [tvLink] sur une télé, [phoneLink] sur un
  /// téléphone.
  TvLink? get tvLink => _watch<TvLink>();
  PhoneLink? get phoneLink => _watch<PhoneLink>();

  bool get isTv => getInheritedWidgetOfExactType<DeviceScope>()?.isTv ?? false;

  T? _watch<T extends Listenable>() =>
      dependOnInheritedWidgetOfExactType<Provided<T>>()?.notifier;

  /// Sans redessiner ensuite. Le seul accès permis dans `initState`.
  T? read<T extends Listenable>() =>
      getInheritedWidgetOfExactType<Provided<T>>()?.notifier;
}
