# Zappio

Application Flutter (Android) qui importe une playlist M3U, affiche ses chaînes
et les lit avec libVLC, sur téléphone et sur télé (Android TV, Google TV).

APK signé et archives : <https://zappio.deloffre.fr/> — dépôt : `/apk/`,
mode d'emploi : `docs/DEPOT-APK.md`.

## Lancer l'application

Il faut Flutter 3.50 ou plus récent et un téléphone Android (7.0 minimum) ou un
émulateur.

```sh
flutter pub get
flutter run
```

Tests : `flutter test`

## APK compilé par GitHub

[Android Zappio](https://github.com/leguigou/zappio/actions/workflows/android.yml)
teste et compile l'application à chaque envoi. L'APK se télécharge en bas de la
page de l'exécution (gardé 14 jours). Il ne contient que la
version 64 bits (`arm64-v8a`), pour réduire sa taille.

Un second APK, `Zappio-Tele-X.apk` (32 bits, `armeabi-v7a`), est destiné aux
télés. À chaque version, il est publié dans sa propre release (`tele-vX`) et
déposé sous `/tele/`, où l'application de la télé cherche ses mises à jour.
Le serveur doit accepter `/tele/upload` : le redéployer si `server/app.py` change.

Quand `main` reçoit une version de `pubspec.yaml` qui n'a pas encore de tag,
l'APK signé est aussi publié dans Releases. Il faut pour cela deux secrets dans
**Settings > Secrets and variables > Actions** :

| Secret | Contenu |
| --- | --- |
| `ZAPPIO_RELEASE_KEYSTORE_BASE64` | Fichier de clé PKCS12 (alias `zappio`), en base64 |
| `ZAPPIO_RELEASE_STORE_PASSWORD` | Mot de passe de ce fichier |

Sans eux, chaque APK est signé avec une clé de développement différente :
il faut désinstaller l'ancien avant d'installer le nouveau.

## Publier une mise à jour

1. Augmenter les deux parties de `version` dans `pubspec.yaml`, par exemple
   `0.2.0+2002` puis `0.2.1+2003`. C'est le numéro après le `+` qui compte.
2. Envoyer sur `main` : GitHub compile l'APK et le met sur le dépôt.
3. Au lancement suivant, l'application la propose sur l'accueil, la télécharge
   si l'utilisateur accepte, vérifie son empreinte et ouvre l'installateur.

## Connecter un téléphone et une télé

La télé affiche un QR code et un code à six chiffres (10 minutes, un seul usage).
Le téléphone envoie ensuite ses sources, favoris et vidéos commencées à chaque
changement ; la télé les relève toutes les minutes. Elle renvoie en retour les favoris,
groupes et vidéos commencées, que le téléphone relève quand l'application est ouverte.
Un journal date chaque choix : le plus récent l'emporte. Les sources, elles, ne vont que
du téléphone vers la télé.

Les données sont chiffrées pour l'appareil qui les reçoit : le serveur (`/sync/` dans
`server/app.py`) ne peut pas les lire. Il doit être redéployé avant la première
version de l'application qui s'en sert. Avec le QR code, le téléphone vérifie la clé
de la télé ; avec le code tapé, il fait confiance au serveur.

## Organisation

| Fichier | Rôle |
| --- | --- |
| `lib/services/m3u_parser.dart` | Analyse des playlists, en Dart pur |
| `lib/services/playlist_repository.dart` | Téléchargement et données gardées sur le téléphone |
| `lib/services/variants.dart` | Regroupement des versions d'une même chaîne |
| `lib/services/catalog.dart` | Recherche, filtres, favoris, groupes, récents |
| `lib/services/video_library.dart` | Bibliothèque : rayons, séries et épisodes (voir `docs/exemple.m3u`) |
| `lib/services/player_session.dart` | Lecture en cours avec libVLC, qualité automatique |
| `lib/services/guide.dart` | Guide TV : téléchargement et émission en cours |
| `lib/services/guide_store.dart` | Base SQLite du guide |
| `lib/services/diagnostics.dart` | Journal du lecteur et contrôle d'un flux |
| `lib/services/picture_in_picture.dart` | Fenêtre flottante, avec `MainActivity.kt` |
| `lib/services/updates.dart` | Mises à jour depuis le dépôt d'APK |
| `lib/services/search.dart` | Recherche unique : chaînes, vidéos et guide |
| `lib/services/tracks.dart` | Langues et sous-titres |
| `lib/services/device_link.dart` | Lien chiffré entre un téléphone et une télé |
| `packages/flutter_vlc_player/` | Copie corrigée du lecteur VLC, voir son `README.md` |
| `lib/tv/` | Interface de la télé, pilotée à la télécommande |
| `lib/screens/shell.dart` | Onglets et navigation |
| `lib/screens/player_panel.dart` | Page de lecture, plein écran et mini-lecteur |
| `lib/theme.dart` | Couleurs et styles |

## À savoir

- `flutter_vlc_player` ne gère qu'Android et iOS. Pour Windows, il faudrait un
  autre lecteur dans `player_session.dart` et `player_panel.dart`.
- Le pays d'une chaîne est déduit de son `tvg-id` (`6ter.fr@SD` : France),
  convention d'iptv-org. D'autres playlists n'auront pas ce filtre.
- Deux entrées sont réunies si elles ont le même identifiant et le même nom,
  mentions de qualité mises à part (« M6 HD » et « M6 SD »).
- En qualité automatique, une image figée 8 secondes, ou 3 coupures en une
  minute, fait baisser d'un cran. Une chaîne qui n'a qu'un flux d'une seule
  qualité ne peut pas baisser.
- Le guide TV vient de [XML TV Fr](https://xmltvfr.fr/), une fois par jour :
  près de 400 chaînes en Wi-Fi (12 Mo), les 30 de la TNT sinon. Ses
  conditions d'utilisation restent à vérifier avant une large diffusion.
