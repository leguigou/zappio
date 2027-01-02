import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Le « Z » éclair de Zappio.
class ZappioMark extends StatelessWidget {
  const ZappioMark({super.key, this.height = 32});

  final double height;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(height * _MarkPainter.ratio, height),
    painter: const _MarkPainter(),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  static const ratio = 657 / 510;

  /// Mêmes points que `ic_launcher_foreground.xml`.
  static const _points = [
    Offset(247, 0),
    Offset(657, 0),
    Offset(352, 320),
    Offset(587, 320),
    Offset(420, 510),
    Offset(0, 510),
    Offset(297, 185),
    Offset(92, 185),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / 657, size.height / 510)
      ..drawPath(
        Path()..addPolygon(_points, true),
        Paint()..color = ZColors.lime,
      );
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}

class ZappioLogo extends StatelessWidget {
  const ZappioLogo({super.key});

  @override
  Widget build(BuildContext context) => const Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 10,
    children: [
      ZappioMark(),
      Text(
        'Zappio',
        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
      ),
    ],
  );
}

/// Halo citron en haut de l'accueil.
class BrandGlow extends StatelessWidget {
  const BrandGlow({super.key});

  @override
  Widget build(BuildContext context) => const IgnorePointer(
    child: CustomPaint(
      size: Size(double.infinity, 190),
      painter: _GlowPainter(),
    ),
  );
}

class _GlowPainter extends CustomPainter {
  const _GlowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // Bord d'un grand disque sombre, éclairé de l'intérieur.
    final center = Offset(size.width * 0.02, -size.height * 0.75);
    final radius = size.width * 0.72;
    final circle = Rect.fromCircle(center: center, radius: radius);
    canvas
      ..clipRect(Offset.zero & size)
      ..drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              ZColors.lime.withValues(alpha: 0),
              ZColors.lime.withValues(alpha: 0),
              ZColors.lime.withValues(alpha: 0.26),
            ],
            stops: const [0, 0.78, 1],
          ).createShader(circle),
      )
      // S'éteint vers la gauche, pour laisser le logo et le titre lisibles.
      ..drawRect(
        Offset.zero & size,
        Paint()
          ..shader = LinearGradient(
            colors: [
              ZColors.background,
              ZColors.background.withValues(alpha: 0),
            ],
            stops: const [0.3, 0.68],
          ).createShader(Offset.zero & size),
      );
  }

  @override
  bool shouldRepaint(_GlowPainter oldDelegate) => false;
}

/// Grand titre d'un onglet, avec une action facultative à droite.
class TabTitle extends StatelessWidget {
  const TabTitle(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w800),
          ),
        ),
        // Même hauteur de titre avec ou sans action.
        SizedBox(height: 48, child: action),
      ],
    ),
  );
}

/// Titre d'une rangée, avec « Tout voir » si elle ne montre pas tout.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.onSeeAll});

  final String text;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 20, right: 8, top: 10),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
          ),
          if (onSeeAll != null)
            TextButton(
              style: TextButton.styleFrom(foregroundColor: ZColors.muted),
              onPressed: onSeeAll,
              child: const Row(
                children: [Text('Tout voir'), Icon(Icons.chevron_right)],
              ),
            ),
        ],
      ),
    ),
  );
}

/// Pastille de filtre ou de groupe, citron quand elle est active.
class PillChip extends StatelessWidget {
  const PillChip({
    super.key,
    required this.child,
    required this.onTap,
    this.selected = false,
    this.onLongPress,
    this.tooltip,
  });

  final Widget child;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.black : Colors.white;
    final chip = Material(
      color: selected ? ZColors.lime : ZColors.surfaceHigh,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 56),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
          child: Center(
            widthFactor: 1,
            child: IconTheme.merge(
              data: IconThemeData(color: color, size: 22),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  color: color,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: tooltip == null ? chip : Tooltip(message: tooltip, child: chip),
    );
  }
}

/// Rangée de pastilles défilant horizontalement.
class PillRow extends StatelessWidget {
  const PillRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    child: Row(spacing: 12, children: children),
  );
}

/// Message centré d'un écran vide.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        spacing: 16,
        children: [
          Icon(icon, size: 48, color: ZColors.muted),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, color: ZColors.muted),
          ),
          ?action,
        ],
      ),
    ),
  );
}
