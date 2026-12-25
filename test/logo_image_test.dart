import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zappio/widgets/logo_image.dart';

const _clear = [0, 0, 0, 0];
const _black = [10, 10, 10, 255];
const _red = [230, 0, 30, 255];
const _white = [255, 255, 255, 255];

Uint8List _logo(List<List<int>> pixels) =>
    Uint8List.fromList([for (final p in pixels) ...p]);

void main() {
  test('un logo noir détouré devient clair, ses couleurs restent', () {
    final logo = _logo([_clear, _black, _black, _red]);
    expect(lightenDarkLogo(logo), isTrue);
    expect(
      logo,
      _logo([
        _clear,
        [245, 245, 245, 255],
        [245, 245, 245, 255],
        _red,
      ]),
    );
  });

  test('un bord à demi transparent reste valide', () {
    final logo = _logo([
      _clear,
      _black,
      _black,
      [0, 0, 0, 60],
    ]);
    lightenDarkLogo(logo);
    expect(logo.sublist(12), [60, 60, 60, 60]);
  });

  test('un texte blanc sur plaque noire n’est pas modifié', () {
    final logo = _logo([_clear, _black, _black, _white]);
    expect(lightenDarkLogo(logo), isFalse);
    expect(logo, _logo([_clear, _black, _black, _white]));
  });

  test('un logo sans transparence n’est pas modifié', () {
    expect(lightenDarkLogo(_logo([_black, _black, _black, _red])), isFalse);
  });
}
