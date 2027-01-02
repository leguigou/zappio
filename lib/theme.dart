import 'package:material_ui/material_ui.dart';

/// Couleurs de Zappio, relevées sur la maquette.
abstract final class ZColors {
  static const lime = Color(0xFFDAFC12);
  static const background = Color(0xFF060607);
  static const surface = Color(0xFF1C1C1E);
  static const surfaceHigh = Color(0xFF2C2C2E);
  static const outline = Color(0xFF3A3A3C);
  static const active = Color(0xFF262912);
  static const muted = Color(0xFFB4B4B8);
  static const danger = Color(0xFFFF7B72);
}

/// Styles de texte communs, nommés d'après leur force et leur taille.
abstract final class ZText {
  static const bold16 = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);
  static const bold20 = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);
  static const bold22 = TextStyle(fontSize: 22, fontWeight: FontWeight.w700);
  static const heavy24 = TextStyle(fontSize: 24, fontWeight: FontWeight.w800);
  static const heavy30 = TextStyle(fontSize: 30, fontWeight: FontWeight.w800);
  static const heavy32 = TextStyle(fontSize: 32, fontWeight: FontWeight.w800);
  static const muted = TextStyle(color: ZColors.muted);
  static const muted13 = TextStyle(fontSize: 13, color: ZColors.muted);
  static const muted14 = TextStyle(fontSize: 14, color: ZColors.muted);
  static const muted16 = TextStyle(fontSize: 16, color: ZColors.muted);
  static const muted18 = TextStyle(fontSize: 18, color: ZColors.muted);
  static const semi16 = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);
  static const semi17 = TextStyle(fontSize: 17, fontWeight: FontWeight.w600);
}

ThemeData zappioTheme() {
  const scheme = ColorScheme.dark(
    primary: ZColors.lime,
    onPrimary: Colors.black,
    secondary: ZColors.lime,
    onSecondary: Colors.black,
    secondaryContainer: ZColors.lime,
    onSecondaryContainer: Colors.black,
    surface: ZColors.background,
    onSurface: Colors.white,
    onSurfaceVariant: ZColors.muted,
    surfaceContainerLow: ZColors.surface,
    surfaceContainer: ZColors.surface,
    surfaceContainerHigh: ZColors.surface,
    surfaceContainerHighest: ZColors.surfaceHigh,
    outline: ZColors.outline,
    outlineVariant: ZColors.outline,
  );
  final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Figtree',
    scaffoldBackgroundColor: ZColors.background,
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: ZColors.background,
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 28,
          color: states.contains(WidgetState.selected)
              ? ZColors.lime
              : Colors.white,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: 'Figtree',
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? ZColors.lime
              : Colors.white,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: ZColors.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: pill),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: pill),
    ),
    // Sinon le fond des barres est citron, comme leur niveau.
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      linearTrackColor: ZColors.outline,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ZColors.surfaceHigh,
      contentTextStyle: TextStyle(fontFamily: 'Figtree', color: Colors.white),
    ),
  );
}

/// Les boutons ordinaires (réglages, panneaux) doivent montrer ce que la
/// télécommande a choisi.
ThemeData zappioTvTheme() {
  final base = zappioTheme();
  final outline = ButtonStyle(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: Colors.white, width: 3)
          : null,
    ),
  );
  return base.copyWith(
    focusColor: ZColors.lime.withValues(alpha: 0.28),
    filledButtonTheme: FilledButtonThemeData(
      style: outline.merge(base.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: outline.merge(base.outlinedButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(style: outline),
    iconButtonTheme: IconButtonThemeData(style: outline),
  );
}
