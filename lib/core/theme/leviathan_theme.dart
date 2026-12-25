import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'leviathan_colors.dart';

/// Builds Leviathan's dark theme using bundled-safe typography and system chrome tokens.
abstract final class LeviathanTheme {
  static ThemeData dark() {
    const baseTextTheme = TextTheme(
      displayLarge: TextStyle(
        color: LeviathanColors.textBright,
        fontSize: 32,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
        height: 1.15,
      ),
      headlineLarge: TextStyle(
        color: LeviathanColors.textBright,
        fontSize: 28,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
        height: 1.18,
      ),
      headlineMedium: TextStyle(
        color: LeviathanColors.textBright,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        height: 1.24,
      ),
      titleLarge: TextStyle(
        color: LeviathanColors.textPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: TextStyle(
        color: LeviathanColors.textPrimary,
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyLarge: TextStyle(
        color: LeviathanColors.textPrimary,
        fontSize: 15,
        fontWeight: FontWeight.w400,
      ),
      bodyMedium: TextStyle(
        color: LeviathanColors.textSecondary,
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
      ),
      bodySmall: TextStyle(
        color: LeviathanColors.textMuted,
        fontSize: 12,
        fontWeight: FontWeight.w400,
      ),
      labelLarge: TextStyle(
        color: LeviathanColors.textPrimary,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
      labelMedium: TextStyle(
        color: LeviathanColors.textSubtle,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: LeviathanColors.obsidian,
      canvasColor: LeviathanColors.obsidian,
      colorScheme: const ColorScheme.dark(
        primary: LeviathanColors.primaryPurple,
        secondary: LeviathanColors.accentPurple,
        surface: LeviathanColors.surfaceCard,
        error: LeviathanColors.errorCrimson,
        onPrimary: LeviathanColors.textPrimary,
        onSecondary: LeviathanColors.textPrimary,
        onSurface: LeviathanColors.textPrimary,
        onError: Colors.white,
      ),
      textTheme: baseTextTheme,
      dividerColor: LeviathanColors.divider,
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: LeviathanColors.primaryPurple,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          elevation: 0,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: SystemUiOverlayStyle.light,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: LeviathanColors.surfaceCard,
        contentTextStyle: const TextStyle(
          color: LeviathanColors.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        behavior: SnackBarBehavior.floating,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
      ),
    );
  }

  static const SystemUiOverlayStyle systemOverlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: LeviathanColors.obsidian,
    systemNavigationBarIconBrightness: Brightness.light,
  );
}
