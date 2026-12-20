import 'package:flutter/material.dart';

/// Tillpy design system, palette "Ink and amber" (60–30–10):
/// warm paper surfaces (60), deep ink for structure and text (30),
/// amber for the one accent per screen (10).
abstract final class Palette {
  // Light
  static const paper = Color(0xFFF7F6F2);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1F2A44);
  static const inkSoft = Color(0xFF5B6272);
  static const line = Color(0xFFE4E1D8);
  static const amber = Color(0xFFE8A33D);

  // Dark
  static const night = Color(0xFF12161F);
  static const nightCard = Color(0xFF1B2130);
  static const nightBar = Color(0xFF232C42);
  static const chalk = Color(0xFFECE9E1);
  static const chalkSoft = Color(0xFFA7ACB8);
  static const nightLine = Color(0xFF2C3446);
  static const amberBright = Color(0xFFF0B24F);

  // Shared meaning colors: identical in every theme so "urgent" never changes.
  static const urgent = Color(0xFFD64545);
  static const high = Color(0xFFE8873A);
  static const medium = Color(0xFFD9B23A);
  static const low = Color(0xFF3E7BD6);
  static const none = Color(0xFF9AA0A6);
  static const done = Color(0xFF3E9A6A);
}

/// Colors that Material's ColorScheme has no slot for.
@immutable
class TillpyColors extends ThemeExtension<TillpyColors> {
  const TillpyColors({
    required this.textSecondary,
    required this.line,
    required this.overdueBg,
    required this.overdueFg,
    required this.todayBg,
    required this.todayFg,
    required this.neutralBg,
    required this.neutralFg,
  });

  final Color textSecondary;
  final Color line;
  final Color overdueBg;
  final Color overdueFg;
  final Color todayBg;
  final Color todayFg;
  final Color neutralBg;
  final Color neutralFg;

  static const light = TillpyColors(
    textSecondary: Palette.inkSoft,
    line: Palette.line,
    overdueBg: Color(0xFFFBE9E9),
    overdueFg: Color(0xFF8A2222),
    todayBg: Color(0xFFFBF0DC),
    todayFg: Color(0xFF7A4E0B),
    neutralBg: Color(0xFFECEAE3),
    neutralFg: Color(0xFF4A4E5A),
  );

  static const dark = TillpyColors(
    textSecondary: Palette.chalkSoft,
    line: Palette.nightLine,
    overdueBg: Color(0xFF3A1E22),
    overdueFg: Color(0xFFF2A3A3),
    todayBg: Color(0xFF3A2E17),
    todayFg: Color(0xFFF5CD8A),
    neutralBg: Color(0xFF252C3B),
    neutralFg: Color(0xFFC3C7D0),
  );

  static TillpyColors of(BuildContext context) => Theme.of(context).extension<TillpyColors>()!;

  @override
  TillpyColors copyWith() => this;

  @override
  TillpyColors lerp(TillpyColors? other, double t) => t < 0.5 || other == null ? this : other;
}

abstract final class AppTheme {
  static ThemeData light() => _build(
        brightness: Brightness.light,
        background: Palette.paper,
        card: Palette.card,
        text: Palette.ink,
        textSecondary: Palette.inkSoft,
        bar: Palette.ink,
        onBar: Palette.paper,
        primary: Palette.ink,
        onPrimary: Palette.paper,
        accent: Palette.amber,
        line: Palette.line,
        extra: TillpyColors.light,
      );

  static ThemeData dark() => _build(
        brightness: Brightness.dark,
        background: Palette.night,
        card: Palette.nightCard,
        text: Palette.chalk,
        textSecondary: Palette.chalkSoft,
        bar: Palette.nightBar,
        onBar: Palette.chalk,
        primary: Palette.chalk,
        onPrimary: Palette.ink,
        accent: Palette.amberBright,
        line: Palette.nightLine,
        extra: TillpyColors.dark,
      );

  static ThemeData _build({
    required Brightness brightness,
    required Color background,
    required Color card,
    required Color text,
    required Color textSecondary,
    required Color bar,
    required Color onBar,
    required Color primary,
    required Color onPrimary,
    required Color accent,
    required Color line,
    required TillpyColors extra,
  }) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      secondary: accent,
      onSecondary: Palette.ink,
      tertiary: accent,
      onTertiary: Palette.ink,
      error: Palette.urgent,
      onError: Colors.white,
      surface: background,
      onSurface: text,
      onSurfaceVariant: textSecondary,
      surfaceContainerLowest: card,
      surfaceContainerLow: card,
      surfaceContainer: card,
      surfaceContainerHigh: card,
      surfaceContainerHighest: extra.neutralBg,
      outline: textSecondary,
      outlineVariant: line,
    );
    final base = ThemeData(colorScheme: scheme, useMaterial3: true, brightness: brightness);
    return base.copyWith(
      scaffoldBackgroundColor: background,
      extensions: [extra],
      appBarTheme: AppBarTheme(
        backgroundColor: bar,
        foregroundColor: onBar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(color: onBar, fontWeight: FontWeight.w600),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: line)),
      ),
      dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accent,
        foregroundColor: Palette.ink,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: base.chipTheme.copyWith(
        side: BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: line),
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: textSecondary),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        indicatorColor: accent.withValues(alpha: 0.35),
      ),
    );
  }

  /// Colors users pick for connections.
  static const connectionColors = <int>[
    0xFF1F2A44, 0xFF2E7D6B, 0xFFB5523B, 0xFF8A5CB8, 0xFFC28A1E, 0xFF4F6D7A,
  ];
}
