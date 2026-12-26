import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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

/// Dit aux écrans communs au téléphone et à la télé où ils se trouvent.
class DeviceScope extends InheritedWidget {
  const DeviceScope({super.key, required this.isTv, required super.child});

  final bool isTv;

  static bool isTvOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<DeviceScope>()?.isTv ?? false;

  @override
  bool updateShouldNotify(DeviceScope oldWidget) => isTv != oldWidget.isTv;
}

/// Appelle [onLink] pour chaque adresse qui ouvre Zappio, y compris celle qui
/// l'a lancé. Renvoie de quoi arrêter.
VoidCallback listenLinks(ValueChanged<Uri> onLink) {
  const channel = MethodChannel('zappio/link');
  void receive(Object? link) {
    if (link is! String) return;
    if (Uri.tryParse(link) case final uri?) onLink(uri);
  }

  channel.setMethodCallHandler((call) async => receive(call.arguments));
  // Sans réponse (essais, autre système), aucune adresse n'est arrivée.
  channel
      .invokeMethod<String>('initial')
      .then(receive, onError: (Object _) {})
      .ignore();
  return () => channel.setMethodCallHandler(null);
}

/// Demande un texte sur une télé, avec le champ de saisie d'Android : ceux de
/// Flutter empêchent la télécommande d'atteindre le clavier. `null` si on
/// renonce.
Future<String?> askOnTv({
  required String title,
  required String action,
  String initial = '',
  String? hint,
  String? error,
  bool url = false,
}) async {
  final text = await const MethodChannel('zappio/device')
      .invokeMethod<String>('ask', {
        'title': title,
        'action': action,
        'initial': initial,
        'hint': hint,
        'error': error,
        'url': url,
      });
  return text?.trim();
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
