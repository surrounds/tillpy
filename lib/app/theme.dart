import 'package:flutter/material.dart';

/// Placeholder theme until the design system lands (before phase 2).
abstract final class AppTheme {
  static const _seed = Color(0xFF3A5BA0);

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    );
  }

  /// Colors users pick for connections.
  static const connectionColors = <int>[
    0xFF3A5BA0, 0xFF2E7D6B, 0xFFB5523B, 0xFF8A5CB8, 0xFFC28A1E, 0xFF4F6D7A,
  ];
}
