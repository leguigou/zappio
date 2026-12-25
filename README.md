# Zappio

Application Flutter (Android) qui importe une playlist M3U, affiche ses chaînes
et les lit avec libVLC.

## Lancer l'application

Il faut Flutter 3.50 ou plus récent et un téléphone Android (7.0 minimum) ou un
émulateur.

```sh
flutter pub get
flutter run
```

Pour produire un fichier installable par type de processeur :

```sh
flutter build apk --release --split-per-abi
```

Tests : `flutter test`

## Organisation

| Fichier | Rôle |
| --- | --- |
| `lib/services/m3u_parser.dart` | Analyse des playlists, en Dart pur |
| `lib/services/playlist_repository.dart` | Téléchargement, copie locale, favoris enregistrés |
| `lib/services/catalog.dart` | Recherche, filtres, favoris |
| `lib/services/labels.dart` | Noms français des pays et catégories |
| `lib/screens/home_screen.dart` | Import et catalogue |
| `lib/screens/player_screen.dart` | Lecture libVLC : seul fichier lié au lecteur |

## À savoir

- `flutter_vlc_player` ne gère qu'Android et iOS. Pour Windows, il faudrait un
  autre lecteur dans `player_screen.dart` ; le reste est portable.
- Le pays d'une chaîne est déduit de son `tvg-id` (`6ter.fr@SD` : France),
  convention d'iptv-org. D'autres playlists n'auront pas ce filtre.
- La version release est signée avec la clé de développement : à remplacer
  avant toute diffusion.
