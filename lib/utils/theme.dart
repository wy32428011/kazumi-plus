import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

ThemeData oledDarkTheme(ThemeData defaultDarkTheme) {
  final tokens =
      defaultDarkTheme.extension<KazumiThemeTokens>() ?? KazumiThemeTokens.dark;
  final oledTokens = KazumiThemeTokens.oled.copyWith(
    accent: tokens.accent,
    accentSoft: tokens.accentSoft,
    onAccent: tokens.onAccent,
  );
  return defaultDarkTheme.copyWith(
    scaffoldBackgroundColor: Colors.black,
    canvasColor: Colors.black,
    cardColor: oledTokens.surface1,
    dividerColor: oledTokens.hairline,
    extensions: [oledTokens],
    appBarTheme: defaultDarkTheme.appBarTheme.copyWith(
      backgroundColor: Colors.black,
      foregroundColor: oledTokens.textPrimary,
    ),
    cardTheme: defaultDarkTheme.cardTheme.copyWith(
      color: oledTokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: oledTokens.hairline, width: 1),
      ),
    ),
    dialogTheme: defaultDarkTheme.dialogTheme.copyWith(
      backgroundColor: oledTokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: oledTokens.hairlineStrong, width: 1),
      ),
    ),
    bottomSheetTheme: defaultDarkTheme.bottomSheetTheme.copyWith(
      backgroundColor: oledTokens.surface1,
      modalBackgroundColor: oledTokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        side: BorderSide(color: oledTokens.hairlineStrong, width: 1),
      ),
    ),
    navigationBarTheme: defaultDarkTheme.navigationBarTheme.copyWith(
      backgroundColor: oledTokens.surface1,
    ),
    navigationRailTheme: defaultDarkTheme.navigationRailTheme.copyWith(
      backgroundColor: oledTokens.surface1,
    ),
    dividerTheme: defaultDarkTheme.dividerTheme.copyWith(
      color: oledTokens.hairline,
    ),
    colorScheme: defaultDarkTheme.colorScheme.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: oledTokens.surface1,
      surfaceContainer: oledTokens.surface2,
      surfaceContainerHigh: oledTokens.surface2,
      surfaceContainerHighest: oledTokens.surface3,
      outline: oledTokens.hairline,
      outlineVariant: oledTokens.hairline,
      onSurface: Colors.white,
    ),
  );
}
