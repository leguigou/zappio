import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Wikimedia demande aux applications de s'identifier.
const _headers = {'User-Agent': 'Zappio (Android)'};

/// Même dossier que le cache par défaut du plugin, limité à 1 000 images : les
/// logos déjà téléchargés restent utilisables.
final _logos = CacheManager(
  Config(DefaultCacheManager.key, maxNrOfCacheObjects: 1000),
);

/// Photos des émissions et images des vidéos, à part : elles ne doivent pas
/// chasser les logos.
final _photos = CacheManager(Config('zappio-photos', maxNrOfCacheObjects: 500));

/// Logo gardé sur le téléphone après le premier téléchargement, réduit à la
/// taille affichée et éclairci s'il est trop sombre pour l'interface. Une
/// [photo] n'est jamais retouchée.
@immutable
class LogoImage extends ImageProvider<LogoImage> {
  const LogoImage(this.url, {required this.maxSize, this.photo = false});

  final String url;

  /// Plus grand côté, en pixels. Certains logos d'origine en font plusieurs
  /// milliers et satureraient la mémoire.
  final int maxSize;
  final bool photo;

  @override
  Future<LogoImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(LogoImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    final file = await (photo ? _photos : _logos).getSingleFile(
      url,
      headers: _headers,
    );
    final bytes = await file.readAsBytes();
    final image = Uri.parse(url).path.toLowerCase().endsWith('.svg')
        ? await _drawSvg(bytes)
        : await _decode(bytes);
    if (photo) return ImageInfo(image: image);
    final pixels = (await image.toByteData())!.buffer.asUint8List();
    if (!lightenDarkLogo(pixels)) return ImageInfo(image: image);

    final lightened = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      image.width,
      image.height,
      ui.PixelFormat.rgba8888,
      lightened.complete,
    );
    image.dispose();
    return ImageInfo(image: await lightened.future);
  }

  Future<ui.Image> _decode(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) {
        final scale = min(1.0, maxSize / max(width, height));
        return ui.TargetImageSize(
          width: max(1, (width * scale).round()),
          height: max(1, (height * scale).round()),
        );
      },
    );
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    return image;
  }

  /// Flutter ne lit pas le SVG : on le dessine dans une image ordinaire.
  Future<ui.Image> _drawSvg(Uint8List bytes) async {
    final svg = await vg.loadPicture(SvgBytesLoader(bytes), null);
    final scale = maxSize / svg.size.longestSide;
    final width = max(1, (svg.size.width * scale).round());
    final height = max(1, (svg.size.height * scale).round());
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..scale(scale)
      ..drawPicture(svg.picture);
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    picture.dispose();
    svg.picture.dispose();
    return image;
  }

  @override
  bool operator ==(Object other) =>
      other is LogoImage &&
      other.url == url &&
      other.maxSize == maxSize &&
      other.photo == photo;

  @override
  int get hashCode => Object.hash(url, maxSize, photo);
}

/// Passe en clair les parties noires ou gris foncé d'un logo détouré, et garde
/// ses couleurs. Renvoie `false`, sans rien modifier, si le logo est déjà
/// lisible sur fond sombre.
///
/// [pixels] est en RGBA prémultiplié, le format de [ui.Image.toByteData].
@visibleForTesting
bool lightenDarkLogo(Uint8List pixels) {
  var visible = 0, dark = 0, light = 0;
  for (var i = 0; i < pixels.length; i += 4) {
    if (pixels[i + 3] < 128) continue;
    visible++;
    if (_isDarkGrey(pixels, i)) {
      dark++;
    } else if (min(pixels[i], min(pixels[i + 1], pixels[i + 2])) > 190) {
      light++;
    }
  }
  final total = pixels.length ~/ 4;
  final cutOut = visible < total * 0.95;
  // Un logo qui contient déjà du clair a son propre contraste, par exemple un
  // texte blanc sur une plaque noire : l'inverser l'effacerait.
  if (!cutOut || dark < visible * 0.2 || light > visible * 0.05) return false;

  for (var i = 0; i < pixels.length; i += 4) {
    final alpha = pixels[i + 3];
    if (alpha == 0 || !_isDarkGrey(pixels, i)) continue;
    for (var c = i; c < i + 3; c++) {
      pixels[c] = alpha - pixels[c];
    }
  }
  return true;
}

bool _isDarkGrey(Uint8List pixels, int i) {
  final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
  final alpha = pixels[i + 3];
  final high = max(r, max(g, b)), low = min(r, min(g, b));
  // Seuils sur 255, ramenés à l'opacité du pixel.
  return high * 255 < 100 * alpha && (high - low) * 255 <= 36 * alpha;
}
