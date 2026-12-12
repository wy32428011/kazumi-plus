import 'package:flutter/material.dart';
import 'package:kazumi/utils/constants.dart';

/// 「曜石流光」（Obsidian Cinema v2）全站设计令牌。
///
/// 采用深邃影院曜石层阶（`#080A0F` -> `#10131A` -> `#171B24` -> `#202634`）、
/// 精密微光描边（`#262E3D`）与流光琥珀金（`#E5B45B`），提供曜石暗房、OLED 纯黑、
/// 暖羊皮纸与墨石浅色三套语义令牌，全站零重度模糊满帧复用。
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

  /// 默认主强调色：流光琥珀金（曜石暗房高对比、温润影院质感）。
  /// 保留 [tungstenGold] 标识符以确保全仓向后兼容。
  static const Color tungstenGold = Color(0xFFE5B45B);

  /// 曜石流光琥珀金语义别名。
  static const Color obsidianAmber = tungstenGold;

  /// 浅色模式主强调色：深琥珀古铜（暖羊皮纸底高可读对比度 > 4.6:1）。
  static const Color warmBronze = Color(0xFF9A6718);

  /// 当前令牌是否处于深色基底。
  bool get isDark =>
      ThemeData.estimateBrightnessForColor(canvas) == Brightness.dark;

  /// 高层级弹窗、悬停卡片与浮层使用的强化微光描边。
  Color get hairlineStrong => isDark
      ? Color.lerp(hairline, Colors.white, 0.12)!
      : Color.lerp(hairline, Colors.black, 0.10)!;

  /// 选中胶囊、激活卡片使用的琥珀金半透明描边。
  Color get accentBorder => accent.withValues(alpha: isDark ? 0.52 : 0.40);

  /// 顶部 1px 微光高光边线色值（替代高开销高斯模糊营造通透感）。
  Color get topSheen =>
      isDark ? const Color(0x16FFFFFF) : const Color(0xB3FFFFFF);

  /// 曜石卡片微光分层渐变（零模糊开销）。
  LinearGradient get cardSheenGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: isDark
        ? [Color.lerp(surface1, surface2, 0.42)!, surface1]
        : [surface1, Color.lerp(surface1, surface2, 0.32)!],
  );

  /// 悬浮控制面板/抽屉不透明深曜石渐变。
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

  /// 海报底部电影级暗角渐变遮罩。
  LinearGradient get posterScrimGradient => const LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: [0.0, 0.48, 0.78, 1.0],
    colors: [
      Color(0x00080A0F),
      Color(0x14080A0F),
      Color(0x8C080A0F),
      Color(0xE0080A0F),
    ],
  );

  static const KazumiThemeTokens dark = KazumiThemeTokens(
    canvas: Color(0xFF080A0F),
    surface1: Color(0xFF10131A),
    surface2: Color(0xFF171B24),
    surface3: Color(0xFF202634),
    hairline: Color(0xFF262E3D),
    accent: tungstenGold,
    accentSoft: Color(0x29E5B45B),
    onAccent: Color(0xFF120E07),
    textPrimary: Color(0xFFF3F5F8),
    textSecondary: Color(0xFF9CA5B5),
    textMuted: Color(0xFF667084),
    healthy: Color(0xFF34D399),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFF87171),
  );

  static const KazumiThemeTokens oled = KazumiThemeTokens(
    canvas: Color(0xFF000000),
    surface1: Color(0xFF0A0C12),
    surface2: Color(0xFF12161F),
    surface3: Color(0xFF1B212E),
    hairline: Color(0xFF232B3A),
    accent: tungstenGold,
    accentSoft: Color(0x29E5B45B),
    onAccent: Color(0xFF120E07),
    textPrimary: Color(0xFFF4F6F9),
    textSecondary: Color(0xFF9CA5B5),
    textMuted: Color(0xFF667084),
    healthy: Color(0xFF34D399),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFF87171),
  );

  static const KazumiThemeTokens light = KazumiThemeTokens(
    canvas: Color(0xFFF6F5F2),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEECE6),
    surface3: Color(0xFFE3DFD6),
    hairline: Color(0xFFD9D4C9),
    accent: warmBronze,
    accentSoft: Color(0x1F9A6718),
    onAccent: Color(0xFFFFFFFF),
    textPrimary: Color(0xFF12151C),
    textSecondary: Color(0xFF4C5363),
    textMuted: Color(0xFF788091),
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

/// 构建「曜石流光（Obsidian Cinema v2）」全局 [ThemeData]（保留原入口名向后兼容）。
///
/// - 当 [customAccent] 为空且 [dynamicScheme] 为空时，采用完整曜石流光色阶 + 流光琥珀金；
/// - 当用户主动选择自定义色或开启动态取色时，仅替换强调色，维持深曜石/暖羊皮纸基底不染泥色。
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
      : const Color(0xFF120E07);

  final tokens = baseTokens.copyWith(
    accent: effectiveAccent,
    accentSoft: effectiveAccent.withValues(alpha: isDark ? 0.16 : 0.13),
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
            inverseSurface: isDark ? const Color(0xFFF3F5F8) : const Color(0xFF171B24),
            onInverseSurface: isDark ? const Color(0xFF10131A) : const Color(0xFFF3F5F8),
          );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: fontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: tokens.canvas,
    canvasColor: tokens.canvas,
    cardColor: tokens.surface1,
    dividerColor: tokens.hairline,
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
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.15,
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
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.hairline, width: 1),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: tokens.hairlineStrong, width: 1),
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
        height: 1.5,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.surface1,
      modalBackgroundColor: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        side: BorderSide(color: tokens.hairlineStrong, width: 1),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: tokens.surface2,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.55 : 0.16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.hairlineStrong, width: 1),
      ),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 13,
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(tokens.surface2),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: isDark ? 0.55 : 0.16),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: tokens.hairlineStrong, width: 1),
          ),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: tokens.surface3,
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      actionTextColor: tokens.accent,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tokens.hairlineStrong, width: 1),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: isDark ? tokens.surface3 : const Color(0xF0171B24),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? tokens.hairlineStrong : const Color(0xFF2B3446),
        ),
      ),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        color: const Color(0xFFF3F5F8),
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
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
          fontSize: 11,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          letterSpacing: 0.2,
          color: selected ? tokens.accent : tokens.textSecondary,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: tokens.surface1,
      indicatorColor: tokens.accentSoft,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      selectedIconTheme: IconThemeData(color: tokens.accent, size: 22),
      unselectedIconTheme: IconThemeData(color: tokens.textSecondary, size: 22),
      selectedLabelTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.accent,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textSecondary,
        fontSize: 11,
        fontWeight: FontWeight.w500,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: tokens.surface1,
      selectedColor: tokens.accentSoft,
      disabledColor: tokens.surface1.withValues(alpha: 0.6),
      surfaceTintColor: Colors.transparent,
      checkmarkColor: tokens.accent,
      side: WidgetStateBorderSide.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return BorderSide(color: tokens.accentBorder, width: 1);
        }
        return BorderSide(color: tokens.hairline, width: 1);
      }),
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.textPrimary,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: TextStyle(
        fontFamily: fontFamily,
        color: tokens.accent,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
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
          return BorderSide(color: tokens.hairline, width: 1);
        }),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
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
        side: BorderSide(color: tokens.hairlineStrong),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surface1,
      hintStyle: TextStyle(color: tokens.textMuted, fontSize: 13.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.hairline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: tokens.accent, width: 1.5),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: tokens.textSecondary,
      textColor: tokens.textPrimary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dividerTheme: DividerThemeData(
      color: tokens.hairline,
      thickness: 1,
      space: 1,
    ),
  );
}

/// 「曜石流光（Obsidian Cinema v2）」全局主题构建器语义别名。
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

/// 观影暗房锁定（Cinema Dark Lock）：
/// 无论全局处于画廊浅色还是暗房深色模式，进入播放路由后局部强制锁定暗房主题
/// （若已处于深色则原样保留当前主题与用户自定义强调色/OLED 设置）。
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
