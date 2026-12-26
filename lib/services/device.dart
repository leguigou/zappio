import 'package:flutter/services.dart';

/// `network` décrit la connexion pour le diagnostic.
typedef DeviceState = ({bool wifi, String network, int freeBytes});

/// L'appareil est une télé, ou une clé branchée dessus.
Future<bool> readIsTv() async {
  try {
    return await const MethodChannel('zappio/device')
            .invokeMethod<bool>('isTv') ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

/// Connexion et place libre du téléphone. `null` si Android ne répond pas.
Future<DeviceState?> readDevice() async {
  try {
    final state = await const MethodChannel('zappio/device')
        .invokeMapMethod<String, Object>('read');
    if (state == null) return null;
    return (
      wifi: state['wifi']! as bool,
      network: state['network']! as String,
      freeBytes: state['free']! as int,
    );
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
