import 'package:flutter/material.dart';
import 'package:kazumi/utils/constants.dart';

/// 现代圆角柔和主题令牌（樱花淡粉 + 暖调暗色层阶）。
///
/// 暗色模式采用深莓果暖灰层阶（`#171118` -> `#211823` -> `#2B202E` -> `#37293B`）
/// 与樱花粉强调色（`#FF7CA3`），大幅弱化生硬描边并提升圆角质感。
@immutable
class KazumiThemeTokens extends ThemeExtension<KazumiThemeTokens> {
  const KazumiThemeTokens({
    required this.canvas,
    required this.surface1,
    required this.surface2,
    required this.surface3,
    required this.hairline,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.healthy,
    required this.warning,
    required this.danger,
  });

  final Color canvas;
  final Color surface1;
  final Color surface2;
  final Color surface3;
  final Color hairline;
  final Color accent;
  final Color accentSoft;
  final Color onAccent;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color healthy;
  final Color warning;
  final Color danger;

  /// 默认主强调色：樱花粉（保留 [tungstenGold] 标识符向后兼容）。
  static const Color tungstenGold = Color(0xFFFF7CA3);

  /// 语义别名。
  static const Color obsidianAmber = tungstenGold;

  /// 浅色模式主强调色：深莓果玫红（白底高对比度）。
  static const Color warmBronze = Color(0xFFD85F91);

  /// Kazumi Plus 樱花粉品牌色（用于柔和底色与装饰）。
  static const Color sakuraPink = Color(0xFFF8C8DC);

  /// 当前令牌是否处于深色基底。
  bool get isDark =>
      ThemeData.estimateBrightnessForColor(canvas) == Brightness.dark;

  /// 高层级弹窗、悬停卡片与浮层使用的柔和描边。
  Color get hairlineStrong => isDark
      ? Color.lerp(hairline, Colors.white, 0.12)!
      : Color.lerp(hairline, Colors.black, 0.08)!;

  /// 选中胶囊、激活卡片使用的半透明强调色描边。
  Color get accentBorder => accent.withValues(alpha: isDark ? 0.52 : 0.38);

  /// 顶部 1px 微光高光边线色值。
  Color get topSheen =>
      isDark ? const Color(0x18FFF1F6) : const Color(0xCCFFFFFF);

  /// 卡片微光分层渐变（零模糊开销）。
  LinearGradient get cardSheenGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: isDark
        ? [Color.lerp(surface1, surface2, 0.42)!, surface1]
        : [surface1, Color.lerp(surface1, surface2, 0.28)!],
  );

  /// 悬浮控制面板/抽屉柔和渐变。
  LinearGradient get elevatedPanelGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: isDark
        ? [
            surface2.withValues(alpha: 0.96),
            surface1.withValues(alpha: 0.96),
          ]
        : [
            surface1.withValues(alpha: 0.98),
            surface2.withValues(alpha: 0.95),
          ],
  );

  /// 海报底部柔和暗角渐变遮罩。
  LinearGradient get posterScrimGradient => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: const [0.0, 0.50, 0.80, 1.0],
    colors: [
      canvas.withValues(alpha: 0.0),
      canvas.withValues(alpha: 0.12),
      canvas.withValues(alpha: 0.58),
      canvas.withValues(alpha: 0.90),
    ],
  );

  static const KazumiThemeTokens dark = KazumiThemeTokens(
    canvas: Color(0xFF171118),
    surface1: Color(0xFF211823),
    surface2: Color(0xFF2B202E),
    surface3: Color(0xFF37293B),
    hairline: Color(0xFF302434),
    accent: tungstenGold,
    accentSoft: Color(0x28FF7CA3),
    onAccent: Color(0xFF290B17),
    textPrimary: Color(0xFFF8F2F5),
    textSecondary: Color(0xFFC2B2BE),
    textMuted: Color(0xFF887685),
    healthy: Color(0xFF4ADE80),
    warning: Color(0xFFFBBF24),
    danger: Color(0xFFFB7185),
  );

  static const KazumiThemeTokens oled = KazumiThemeTokens(
    canvas: Color(0xFF000000),
    surface1: Color(0xFF140F16),
    surface2: Color(0xFF1E1621),
    surface3: Color(0xFF2A1F2E),
    hairline: Color(0xFF261C2A),
    accent: tungstenGold,
    accentSoft: Color(0x28FF7CA3),
    onAccent: Color(0xFF290B17),
    textPrimary: Color(0xFFFAF4F7),
    textSecondary: Color(0xFFC2B2BE),
    textMuted: Color(0xFF887685),
    healthy: Color(0xFF4ADE80),
    warning: Color(0xFFFBBF24),
    danger: Color(0xFFFB7185),
  );

  static const KazumiThemeTokens light = KazumiThemeTokens(
    canvas: Color(0xFFFFFEFF),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFFFF5F9),
    surface3: Color(0xFFFFEAF2),
    hairline: Color(0xFFF6DDE7),
    accent: warmBronze,
    accentSoft: Color(0x40F8C8DC),
    onAccent: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF22171D),
    textSecondary: Color(0xFF6B5661),
    textMuted: Color(0xFF967F8B),
    healthy: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    danger: Color(0xFFDC2626),
  );

  static KazumiThemeTokens of(BuildContext context) {
    final ext = Theme.of(context).extension<KazumiThemeTokens>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  KazumiThemeTokens copyWith({
    Color? canvas,
    Color? surface1,
    Color? surface2,
    Color? surface3,
    Color? hairline,
    Color? accent,
    Color? accentSoft,
    Color? onAccent,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? healthy,
    Color? warning,
    Color? danger,
  }) {
    return KazumiThemeTokens(
      canvas: canvas ?? this.canvas,
      surface1: surface1 ?? this.surface1,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      hairline: hairline ?? this.hairline,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      onAccent: onAccent ?? this.onAccent,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      healthy: healthy ?? this.healthy,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
    );
  }

  @override
  KazumiThemeTokens lerp(ThemeExtension<KazumiThemeTokens>? other, double t) {
    if (other is! KazumiThemeTokens) return this;
    return KazumiThemeTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface1: Color.lerp(surface1, other.surface1, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      healthy: Color.lerp(healthy, other.healthy, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

/// 构建全局 [ThemeData]（保留原入口名向后兼容）。
ThemeData buildSilverSaltTheme({
  required Brightness brightness,
  String? fontFamily,
  Color? customAccent,
  ColorScheme? dynamicScheme,
  bool oledEnhance = false,
}) {
  final isDark = brightness == Brightness.dark;
  final baseTokens = isDark
      ? (oledEnhance ? KazumiThemeTokens.oled : KazumiThemeTokens.dark)
      : KazumiThemeTokens.light;

  final effectiveAccent =
      dynamicScheme?.primary ?? customAccent ?? baseTokens.accent;
  final effectiveOnAccent =
      ThemeData.estimateBrightnessForColor(effectiveAccent) == Brightness.dark
      ? Colors.white
      : const Color(0xFF290B17);

  final tokens = baseTokens.copyWith(
    accent: effectiveAccent,
    accentSoft: effectiveAccent.withValues(alpha: isDark ? 0.18 : 0.12),
    onAccent: effectiveOnAccent,
  );

  final errorContainer = tokens.danger.withValues(alpha: isDark ? 0.18 : 0.12);
  final onErrorContainer = isDark
      ? Color.lerp(tokens.danger, Colors.white, 0.35)!
      : tokens.danger;

  final scheme =
      (dynamicScheme ??
              ColorScheme.fromSeed(
                seedColor: effectiveAccent,
                brightness: brightness,
              ))
          .copyWith(
            primary: tokens.accent,
            onPrimary: tokens.onAccent,
            primaryContainer: tokens.accentSoft,
            onPrimaryContainer: tokens.accent,
            secondary: tokens.accent,
            onSecondary: tokens.onAccent,
            secondaryContainer: tokens.accentSoft,
            onSecondaryContainer: tokens.accent,
            tertiary: tokens.healthy,
            surface: tokens.canvas,
            onSurface: tokens.textPrimary,
            onSurfaceVariant: tokens.textSecondary,
            surfaceContainerLowest: tokens.canvas,
            surfaceContainerLow: tokens.surface1,
            surfaceContainer: tokens.surface2,
            surfaceContainerHigh: tokens.surface2,
            surfaceContainerHighest: tokens.surface3,
            outline: tokens.hairline,
            outlineVariant: tokens.hairline,
            error: tokens.danger,
            errorContainer: errorContainer,
            onErrorContainer: onErrorContainer,
            inverseSurface: isDark
                ? const Color(0xFFF8F2F5)
                : const Color(0xFF2B202E),
            onInverseSurface: isDark
                ? const Color(0xFF211823)
                : const Color(0xFFF8F2F5),
          );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: fontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: tokens.canvas,
    canvasColor: tokens.canvas,
    cardColor: tokens.surface1,
    dividerColor: tokens.hairline.withValues(alpha: 0.65),
    splashFactory: InkSparkle.constantTurbulenceSeedSplashFactory,
    extensions: [tokens],
    progressIndicatorTheme: progressIndicatorTheme2024.copyWith(
      color: tokens.accent,
      linearTrackColor: tokens.surface3,
      circularTrackColor: tokens.surface3,
    ),
    sliderTheme: sliderTheme2024.copyWith(
      activeTrackColor: tokens.accent,
      inactiveTrackColor: tokens.surface3,
      thumbColor: tokens.accent,
      overlayColor: tokens.accent.withValues(alpha: 0.16),
      valueIndicatorColor: tokens.surface3,
      valueIndicatorTextStyle: TextStyle(
        color: tokens.textPrimary,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
    pageTransitionsTheme: pageTransitionsTheme2024,
    appBarTheme: AppBarTheme(
      backgroundColor: tokens.canvas,
      foregroundColor: tokens.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.25,
      ),
      iconTheme: IconThemeData(color: tokens.textPrimary, size: 22),
    ),
    cardTheme: CardThemeData(
      color: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: tokens.hairline.withValues(alpha: isDark ? 0.30 : 0.50),
          width: 0.8,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: tokens.hairlineStrong.withValues(alpha: 0.6),
          width: 0.8,
        ),
      ),
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 19,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textSecondary,
        fontSize: 14,
        height: 1.55,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.surface1,
      modalBackgroundColor: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        side: BorderSide(
          color: tokens.hairlineStrong.withValues(alpha: 0.5),
          width: 0.8,
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: tokens.surface2,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: tokens.hairlineStrong.withValues(alpha: 0.6),
          width: 0.8,
        ),
      ),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 13.5,
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(tokens.surface2),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(8),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: tokens.hairlineStrong.withValues(alpha: 0.6),
              width: 0.8,
            ),
          ),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tokens.surface3,
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: tokens.accent,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: tokens.hairlineStrong.withValues(alpha: 0.6),
          width: 0.8,
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: isDark ? tokens.surface3 : const Color(0xF02B202E),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark
              ? tokens.hairlineStrong.withValues(alpha: 0.6)
              : const Color(0xFF47354C),
        ),
      ),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        color: const Color(0xFFF8F2F5),
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      backgroundColor: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      indicatorColor: tokens.accentSoft,
      indicatorShape: const StadiumBorder(),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 22,
          color: selected ? tokens.accent : tokens.textSecondary,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontFamily: fontFamily,
          fontSize: 11.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          letterSpacing: 0.15,
          color: selected ? tokens.accent : tokens.textSecondary,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: tokens.surface1,
      indicatorColor: tokens.accentSoft,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      selectedIconTheme: IconThemeData(color: tokens.accent, size: 22),
      unselectedIconTheme: IconThemeData(color: tokens.textSecondary, size: 22),
      selectedLabelTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.accent,
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textSecondary,
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: tokens.surface2,
      selectedColor: tokens.accentSoft,
      disabledColor: tokens.surface1.withValues(alpha: 0.6),
      surfaceTintColor: Colors.transparent,
      checkmarkColor: tokens.accent,
      side: WidgetStateBorderSide.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return BorderSide(color: tokens.accentBorder, width: 1);
        }
        return BorderSide(color: Colors.transparent, width: 0);
      }),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.accent,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return tokens.textMuted.withValues(alpha: 0.45);
        }
        if (states.contains(WidgetState.selected)) {
          return tokens.onAccent;
        }
        return tokens.textSecondary;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return tokens.surface2.withValues(alpha: 0.5);
        }
        if (states.contains(WidgetState.selected)) {
          return tokens.accent;
        }
        return tokens.surface2;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return Colors.transparent;
        }
        return tokens.hairlineStrong;
      }),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide(color: tokens.hairlineStrong, width: 1.4),
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return tokens.accent;
        }
        return Colors.transparent;
      }),
      checkColor: WidgetStatePropertyAll(tokens.onAccent),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return tokens.accent;
        }
        return tokens.textSecondary;
      }),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.accentSoft;
          if (states.contains(WidgetState.hovered)) return tokens.surface2;
          return tokens.surface1;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.accent;
          return tokens.textSecondary;
        }),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(color: tokens.accentBorder, width: 1);
          }
          return BorderSide(
            color: tokens.hairline.withValues(alpha: 0.6),
            width: 0.8,
          );
        }),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        textStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: fontFamily,
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          );
        }),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: tokens.accent,
        foregroundColor: tokens.onAccent,
        elevation: 0,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.textPrimary,
        side: BorderSide(color: tokens.hairlineStrong.withValues(alpha: 0.8)),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: tokens.accent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surface2,
      hintStyle: TextStyle(color: tokens.textMuted, fontSize: 13.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: tokens.accent, width: 1.5),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: tokens.textSecondary,
      textColor: tokens.textPrimary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dividerTheme: DividerThemeData(
      color: tokens.hairline.withValues(alpha: 0.55),
      thickness: 0.8,
      space: 1,
    ),
  );
}

/// 全局主题构建器语义别名。
ThemeData buildObsidianCinemaTheme({
  required Brightness brightness,
  String? fontFamily,
  Color? customAccent,
  ColorScheme? dynamicScheme,
  bool oledEnhance = false,
}) => buildSilverSaltTheme(
  brightness: brightness,
  fontFamily: fontFamily,
  customAccent: customAccent,
  dynamicScheme: dynamicScheme,
  oledEnhance: oledEnhance,
);

/// 观影暗房锁定。
ThemeData buildCinemaDarkTheme(
  BuildContext context, {
  bool oledEnhance = false,
}) {
  final current = Theme.of(context);
  if (current.brightness == Brightness.dark) {
    return current;
  }
  final currentTokens = current.extension<KazumiThemeTokens>();
  final currentAccent = currentTokens?.accent;
  final preserveCustomAccent =
      currentAccent != null &&
      currentAccent != KazumiThemeTokens.warmBronze &&
      currentAccent != KazumiThemeTokens.tungstenGold;
  return buildSilverSaltTheme(
    brightness: Brightness.dark,
    fontFamily: current.textTheme.bodyMedium?.fontFamily,
    customAccent: preserveCustomAccent ? currentAccent : null,
    oledEnhance: oledEnhance,
  );
}
