import 'package:flutter/foundation.dart';

import '../../models/channel.dart';
import 'user_store.dart';
import 'video_library.dart';

/// Ce que les parties du catalogue ont en commun.
abstract class CatalogBase extends ChangeNotifier {
  /// Les choix et habitudes de l'utilisateur.
  UserStore get user;

  /// Les chaînes, sans les vidéos.
  List<Channel> get channels;
  VideoLibrary get library;

  /// La chaîne ou la vidéo enregistrée sous [key], ou sous une de ses versions.
  Channel? channelOf(String key);

  bool isVideo(Channel channel) =>
      channel.isVideo || (channelOf(channel.key)?.isVideo ?? false);

  /// Celles qui existent encore, dans le même ordre.
  List<Channel> resolve(Iterable<String> keys) =>
      keys.map(channelOf).nonNulls.toList();

  /// Une clé enregistrée sous une version (« M6 HD ») désigne désormais la
  /// chaîne qui réunit toutes les versions.
  String groupedKey(String key) => channelOf(key)?.key ?? key;
}

/// Remplace le contenu d'une liste gardée en mémoire.
void replaceAll<T>(List<T> list, Iterable<T> items) => list
  ..clear()
  ..addAll(items);
