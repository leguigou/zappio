import 'package:material_ui/material_ui.dart';

/// Texte coupé par « … » au-delà de [maxLines] lignes, une seule en général.
class ShortText extends Text {
  const ShortText(super.data, {super.key, super.style, super.maxLines = 1})
    : super(overflow: TextOverflow.ellipsis);
}
