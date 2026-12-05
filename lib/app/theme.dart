import 'package:flutter/material.dart';

/// GitHub 风格主题。深浅色都贴近 github.com 的观感，同时保留品牌微调空间。
class AppTheme {
  AppTheme._();

  // 浅色
  static const Color _lightBg = Color(0xFFFFFFFF);
  static const Color _lightSurface = Color(0xFFFFFFFF);
  static const Color _lightSurfaceAlt = Color(0xFFF6F8FA);
  static const Color _lightBorder = Color(0xFFD1D9E0);
  static const Color _lightFg = Color(0xFF1F2328);
  static const Color _lightMuted = Color(0xFF59636E);
  static const Color _accent = Color(0xFF0969DA);

  // 深色
  static const Color _darkBg = Color(0xFF0D1117);
  static const Color _darkSurface = Color(0xFF151B23);
  static const Color _darkSurfaceAlt = Color(0xFF212830);
  static const Color _darkBorder = Color(0xFF3D444D);
  static const Color _darkFg = Color(0xFFE6EDF3);
  static const Color _darkMuted = Color(0xFF9198A1);
  static const Color _accentDark = Color(0xFF4493F8);

  static ThemeData get light => _build(
        brightness: Brightness.light,
        bg: _lightBg,
        surface: _lightSurface,
        surfaceAlt: _lightSurfaceAlt,
        border: _lightBorder,
        fg: _lightFg,
        muted: _lightMuted,
        accent: _accent,
      );

  static ThemeData get dark => _build(
        brightness: Brightness.dark,
        bg: _darkBg,
        surface: _darkSurface,
        surfaceAlt: _darkSurfaceAlt,
        border: _darkBorder,
        fg: _darkFg,
        muted: _darkMuted,
        accent: _accentDark,
      );

  static ThemeData _build({
    required Brightness brightness,
    required Color bg,
    required Color surface,
    required Color surfaceAlt,
    required Color border,
    required Color fg,
    required Color muted,
    required Color accent,
  }) {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
      surface: surface,
      primary: accent,
      error: const Color(0xFFCF222E),
    ).copyWith(
      surfaceContainerHighest: surfaceAlt,
      outlineVariant: border,
      onSurfaceVariant: muted,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: border,
      splashFactory: InkSparkle.splashFactory,
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: fg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        shadowColor: border,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleMedium?.copyWith(
          color: fg,
          fontWeight: FontWeight.w600,
          fontSize: 16,
        ),
        iconTheme: IconThemeData(color: fg, size: 22),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 0.6, space: 0.6),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        textColor: fg,
        dense: true,
      ),
      textTheme: base.textTheme.apply(bodyColor: fg, displayColor: fg),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        hintStyle: TextStyle(color: muted, fontSize: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: accent, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: brightness == Brightness.dark
            ? _darkSurfaceAlt
            : _lightFg,
        contentTextStyle: TextStyle(
          color: brightness == Brightness.dark ? _darkFg : Colors.white,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
    );
  }

  /// 代码/等宽字体族（三端各取系统可用者）。
  static const List<String> monoFallback = <String>[
    'SF Mono',
    'Menlo',
    'Consolas',
    'Roboto Mono',
    'HarmonyOS Sans SC',
    'monospace',
  ];

  static const TextStyle mono = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: monoFallback,
    fontSize: 12.5,
    height: 1.45,
  );
}
