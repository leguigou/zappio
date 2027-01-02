import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Volume multimédia du téléphone, de 0 à 1 : le même que celui des boutons.
abstract final class SystemVolume {
  static const _channel = MethodChannel('zappio/volume');

  /// `null` si l'appareil ne permet pas de le régler.
  static Future<double?> read() => _invoke<double>('get');

  static Future<void> write(double value) => _invoke<void>('set', value);

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('Volume : $e');
      return null;
    }
  }
}
