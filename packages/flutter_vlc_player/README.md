# flutter_vlc_player, version de Zappio

Copie de [flutter_vlc_player 7.4.3](https://pub.dev/packages/flutter_vlc_player)
(licence BSD, voir `LICENSE`), partie Android seulement.

Une seule différence, dans `FlutterVlcPlayer.dispose()` et `VLCTextureView` :
l'arrêt de VLC se fait hors du fil principal. `MediaPlayer.stop()` attend la fin
de la lecture ; quand le réseau ne répond pas, toute l'application restait
figée au changement de chaîne.
