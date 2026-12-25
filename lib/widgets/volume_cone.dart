import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Niveau du son, affiché à droite de la vidéo pendant le glissé : un cône
/// fait de traits, fins en bas et plus larges en haut, qui s'allument avec le
/// volume. Sans fond : des ombres le détachent des images claires.
class VolumeCone extends StatelessWidget {
  const VolumeCone({super.key, required this.volume});

  /// De 0 à 1.
  final double volume;

  static const _shadows = [Shadow(blurRadius: 6), Shadow(blurRadius: 14)];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Align(
      alignment: Alignment.centerRight,
      child: Container(
        width: 56,
        height: min(constraints.maxHeight * 0.84, 280),
        margin: const EdgeInsets.only(right: 10),
        child: Column(
          spacing: 10,
          children: [
            Text(
              '${(volume * 100).round()} %',
              maxLines: 1,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                shadows: _shadows,
              ),
            ),
            Expanded(
              // Le niveau glisse d'une valeur à l'autre.
              child: TweenAnimationBuilder(
                tween: Tween(end: volume),
                duration: const Duration(milliseconds: 120),
                builder: (_, level, _) => CustomPaint(
                  size: const Size(20, double.infinity),
                  painter: _ConePainter(level),
                ),
              ),
            ),
            Icon(
              volume == 0
                  ? Icons.volume_off_rounded
                  : volume < 0.5
                  ? Icons.volume_down_rounded
                  : Icons.volume_up_rounded,
              size: 22,
              shadows: _shadows,
            ),
          ],
        ),
      ),
    ),
  );
}

class _ConePainter extends CustomPainter {
  const _ConePainter(this.level);

  final double level;

  static const _narrow = 4.0;
  static const _step = 7.0;
  static const _thickness = 3.5;

  @override
  void paint(Canvas canvas, Size size) {
    final count = max(2, size.height ~/ _step);
    final step = size.height / count;
    final shadow = Paint()
      ..color = Colors.black45
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    final glow = Paint()
      ..color = ZColors.lime.withValues(alpha: 0.45)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    for (var i = 0; i < count; i++) {
      final height = i / (count - 1);
      final bar = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width / 2, size.height - (i + 0.5) * step),
          width: _narrow + (size.width - _narrow) * height,
          height: _thickness,
        ),
        const Radius.circular(_thickness / 2),
      );
      // Le trait du niveau s'allume progressivement.
      final lit = (level * count - i).clamp(0.0, 1.0);
      canvas.drawRRect(bar.inflate(1), shadow);
      if (lit == 1) canvas.drawRRect(bar, glow);
      canvas.drawRRect(
        bar,
        Paint()
          ..color = Color.lerp(
            Colors.white38,
            // Plus clair vers le haut, pour donner du relief.
            Color.lerp(ZColors.lime, Colors.white, height * 0.35),
            lit,
          )!,
      );
    }
  }

  @override
  bool shouldRepaint(_ConePainter oldDelegate) => oldDelegate.level != level;
}
