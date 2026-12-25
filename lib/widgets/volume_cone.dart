import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Niveau du son, affiché à droite de la vidéo pendant le glissé : un cône
/// fin en bas et large en haut, qui se remplit vers le haut.
class VolumeCone extends StatelessWidget {
  const VolumeCone({super.key, required this.volume});

  /// De 0 à 1.
  final double volume;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Align(
      alignment: Alignment.centerRight,
      child: Container(
        width: 64,
        height: min(constraints.maxHeight * 0.86, 280),
        margin: const EdgeInsets.only(right: 14),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          spacing: 10,
          children: [
            Text(
              '${(volume * 100).round()} %',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Expanded(
              child: CustomPaint(
                size: const Size(32, double.infinity),
                painter: _ConePainter(volume),
              ),
            ),
            Icon(volume == 0 ? Icons.volume_off : Icons.volume_up, size: 22),
          ],
        ),
      ),
    ),
  );
}

class _ConePainter extends CustomPainter {
  const _ConePainter(this.volume);

  final double volume;

  @override
  void paint(Canvas canvas, Size size) {
    const narrow = 3.0;
    final wide = size.width / 2;
    final bottom = size.height - narrow;
    final cone = Path()
      ..moveTo(0, wide)
      ..arcToPoint(Offset(size.width, wide), radius: Radius.circular(wide))
      ..lineTo(wide + narrow, bottom)
      ..arcToPoint(
        Offset(wide - narrow, bottom),
        radius: const Radius.circular(narrow),
      )
      ..close();
    canvas
      ..drawPath(cone, Paint()..color = Colors.white24)
      ..clipPath(cone)
      ..drawRect(
        Rect.fromLTRB(0, size.height * (1 - volume), size.width, size.height),
        Paint()..color = ZColors.lime,
      );
  }

  @override
  bool shouldRepaint(_ConePainter oldDelegate) => oldDelegate.volume != volume;
}
