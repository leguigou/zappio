# Zappio

Application Flutter (Android) qui importe une playlist M3U, affiche ses chaînes
et les lit avec libVLC.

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

Quand `main` reçoit une version de `pubspec.yaml` qui n'a pas encore de tag,
l'APK signé est aussi publié dans Releases. Il faut pour cela deux secrets dans
**Settings > Secrets and variables > Actions** :

| Secret | Contenu |
| --- | --- |
| `ZAPPIO_RELEASE_KEYSTORE_BASE64` | Fichier de clé PKCS12 (alias `zappio`), en base64 |
| `ZAPPIO_RELEASE_STORE_PASSWORD` | Mot de passe de ce fichier |

Sans eux, chaque APK est signé avec une clé de développement différente :
il faut désinstaller l'ancien avant d'installer le nouveau.

## Organisation

| Fichier | Rôle |
| --- | --- |
| `lib/services/m3u_parser.dart` | Analyse des playlists, en Dart pur |
| `lib/services/playlist_repository.dart` | Téléchargement et données gardées sur le téléphone |
| `lib/services/catalog.dart` | Recherche, filtres, favoris, groupes, récents |
| `lib/services/player_session.dart` | Lecture en cours avec libVLC |
| `lib/screens/shell.dart` | Onglets et navigation |
| `lib/screens/player_panel.dart` | Page de lecture, plein écran et mini-lecteur |
| `lib/theme.dart` | Couleurs et styles |

## À savoir

- `flutter_vlc_player` ne gère qu'Android et iOS. Pour Windows, il faudrait un
  autre lecteur dans `player_session.dart` et `player_panel.dart`.
- Le pays d'une chaîne est déduit de son `tvg-id` (`6ter.fr@SD` : France),
  convention d'iptv-org. D'autres playlists n'auront pas ce filtre.
- Le titre et l'horaire des émissions demandent un guide TV (format XMLTV), qui
  n'est pas dans la playlist. Zappio affiche donc les infos de la chaîne.
