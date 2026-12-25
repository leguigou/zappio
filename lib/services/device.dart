import 'package:flutter/services.dart';

typedef DeviceState = ({bool unmetered, int freeBytes});

/// Connexion et place libre du téléphone. `null` si Android ne répond pas.
Future<DeviceState?> readDevice() async {
  try {
    final state = await const MethodChannel('zappio/device')
        .invokeMapMethod<String, Object>('read');
    if (state == null) return null;
    return (
      unmetered: state['unmetered']! as bool,
      freeBytes: state['free']! as int,
    );
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
