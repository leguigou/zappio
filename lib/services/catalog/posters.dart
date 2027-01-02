import 'dart:async';

import 'catalog_base.dart';
import 'video_library.dart';

/// Format des images : paysage, ou affiche en hauteur.
mixin Posters on CatalogBase {
  late final Map<String, bool> _posters = user.posters;
  Timer? _postersChanged;

  /// L'image de [item] est une affiche en hauteur.
  bool isPoster(LibraryItem item) =>
      item.isPoster ?? _posters['${item.image}'] ?? false;

  /// Le format commun de [items], pour garder une grille régulière : celui que
  /// la playlist impose, sinon celui de la plupart des images déjà vues.
  bool usesPosters(Iterable<LibraryItem> items) {
    var forced = 0, seen = 0;
    for (final item in items) {
      if (item.isPoster case final poster?) {
        forced += poster ? 1 : -1;
      } else if (_posters['${item.image}'] case final poster?) {
        seen += poster ? 1 : -1;
      }
    }
    return forced != 0 ? forced > 0 : seen > 0;
  }

  /// Retient le format d'une image qui vient de s'afficher.
  void savePoster(Uri image, bool isPoster) {
    if (_posters['$image'] == isPoster) return;
    _posters['$image'] = isPoster;
    // Les images d'une page arrivent ensemble : une seule mise à jour.
    _postersChanged ??= Timer(const Duration(milliseconds: 200), () {
      _postersChanged = null;
      notifyListeners();
      user.savePosters(_posters).ignore();
    });
  }
}
