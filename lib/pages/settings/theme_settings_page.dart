import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/palette_card.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/color_type.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_dropdown_tile.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/settings/theme_provider.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/device.dart';
import 'package:kazumi/utils/theme.dart';
import 'package:window_manager/window_manager.dart';

class ThemeSettingsPage extends StatefulWidget {
  const ThemeSettingsPage({super.key});

  @override
  State<ThemeSettingsPage> createState() => _ThemeSettingsPageState();
}

class _ThemeSettingsPageState extends State<ThemeSettingsPage> {
  late dynamic defaultThemeMode;
  late dynamic defaultThemeColor;
  late bool oledEnhance;
  late bool useDynamicColor;
  late bool showWindowButton;
  late bool useSystemFont;
  late final ThemeProvider themeProvider;

  @override
  void initState() {
    super.initState();
    defaultThemeMode = GStorage.getSetting(SettingsKeys.themeMode);
    defaultThemeColor = GStorage.getSetting(SettingsKeys.themeColor);
    oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    useDynamicColor = GStorage.getSetting(SettingsKeys.useDynamicColor);
    showWindowButton = GStorage.getSetting(SettingsKeys.showWindowButton);
    useSystemFont = GStorage.getSetting(SettingsKeys.useSystemFont);
    themeProvider = context.read<ThemeProvider>();
  }

  void setTheme(Color? color) {
    final defaultDarkTheme = buildSilverSaltTheme(
      brightness: Brightness.dark,
      fontFamily: themeProvider.currentFontFamily,
      customAccent: color,
    );
    final oledTheme = oledDarkTheme(defaultDarkTheme);
    themeProvider.setTheme(
      buildSilverSaltTheme(
        brightness: Brightness.light,
        fontFamily: themeProvider.currentFontFamily,
        customAccent: color,
      ),
      oledEnhance ? oledTheme : defaultDarkTheme,
    );
    defaultThemeColor = color?.toARGB32().toRadixString(16) ?? 'default';
    GStorage.putSetting(SettingsKeys.themeColor, defaultThemeColor);
    if (mounted) setState(() {});
  }

  void resetTheme() {
    final defaultDarkTheme = buildSilverSaltTheme(
      brightness: Brightness.dark,
      fontFamily: themeProvider.currentFontFamily,
    );
    final oledTheme = oledDarkTheme(defaultDarkTheme);
    themeProvider.setTheme(
      buildSilverSaltTheme(
        brightness: Brightness.light,
        fontFamily: themeProvider.currentFontFamily,
      ),
      oledEnhance ? oledTheme : defaultDarkTheme,
    );
    defaultThemeColor = 'default';
    GStorage.putSetting(SettingsKeys.themeColor, 'default');
    if (mounted) setState(() {});
  }

  void updateTheme(String theme) async {
    if (theme == 'dark') {
      themeProvider.setThemeMode(ThemeMode.dark);
    } else if (theme == 'light') {
      themeProvider.setThemeMode(ThemeMode.light);
    } else if (theme == 'system') {
      themeProvider.setThemeMode(ThemeMode.system);
    }
    await GStorage.putSetting(SettingsKeys.themeMode, theme);
    if (mounted) {
      setState(() {
        defaultThemeMode = theme;
      });
    }

    if (Platform.isWindows) {
      await windowManager.setBrightness(
        themeProvider.isEffectiveDark() ? Brightness.dark : Brightness.light,
      );
    }
  }

  void updateOledEnhance() {
    oledEnhance = GStorage.getSetting(SettingsKeys.oledEnhance);
    if (defaultThemeColor == 'default') {
      resetTheme();
    } else {
      setTheme(Color(int.parse(defaultThemeColor, radix: 16)));
    }
  }

  bool _isPaletteSelected(Map<String, dynamic> entry, int index) {
    final color = entry['color'] as Color;
    final hex = color.toARGB32().toRadixString(16);
    return hex == defaultThemeColor ||
        (defaultThemeColor == 'default' && index == 0);
  }

  String _currentPaletteLabel() {
    if (useDynamicColor) return '系统动态取色';
    for (var i = 0; i < colorThemeTypes.length; i++) {
      final item = colorThemeTypes[i];
      if (_isPaletteSelected(item, i)) {
        return item['label'] as String;
      }
    }
    return '默认琥珀金';
  }

  void _openPaletteDialog() {
    KazumiDialog.show(
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        return AlertDialog(
          backgroundColor: tokens.surface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: tokens.hairline),
          ),
          title: const Text('配色方案'),
          content: Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < colorThemeTypes.length; i++)
                GestureDetector(
                  onTap: () {
                    i == 0
                        ? resetTheme()
                        : setTheme(colorThemeTypes[i]['color'] as Color);
                    KazumiDialog.dismiss();
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PaletteCard(
                        color: colorThemeTypes[i]['color'] as Color,
                        selected: _isPaletteSelected(colorThemeTypes[i], i),
                      ),
                      Text(colorThemeTypes[i]['label'] as String),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final modeLabel = switch (defaultThemeMode) {
      'dark' => '深色模式',
      'light' => '浅色模式',
      _ => '跟随系统',
    };

    return SettingsDetailScaffold(
      title: const Text('外观设置'),
      body: SettingsList(
        sections: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: _ThemePreviewCard(
              modeLabel: modeLabel,
              paletteLabel: _currentPaletteLabel(),
              oledEnhance: oledEnhance,
              useDynamicColor: useDynamicColor,
              selectedCheck: _isPaletteSelected,
              onSelectPalette: (index, color) =>
                  index == 0 ? resetTheme() : setTheme(color),
            ),
          ),
          SettingsSection(
            title: const Text('外观'),
            tiles: [
              SettingsDropdownTile<String>(
                leading: Icons.dark_mode_rounded,
                title: const Text('深色模式'),
                value: defaultThemeMode,
                fallbackLabel: '跟随系统',
                options: const {'system': '跟随系统', 'light': '浅色', 'dark': '深色'},
                onChanged: updateTheme,
              ),
              SettingsTile(
                leading: Icons.palette_rounded,
                enabled: !useDynamicColor,
                onPressed: (_) => _openPaletteDialog(),
                title: const Text('配色方案'),
                value: Text(
                  _currentPaletteLabel(),
                  style: TextStyle(
                    color: tokens.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              SettingsTile.switchTile(
                leading: Icons.colorize_rounded,
                enabled: !Platform.isIOS,
                onToggle: (value) async {
                  useDynamicColor = value ?? !useDynamicColor;
                  await GStorage.putSetting(
                    SettingsKeys.useDynamicColor,
                    useDynamicColor,
                  );
                  themeProvider.setDynamic(useDynamicColor);
                  setState(() {});
                },
                title: const Text('动态配色'),
                description: const Text('自动提取桌面或系统壁纸主题色'),
                initialValue: useDynamicColor,
              ),
              SettingsTile.switchTile(
                leading: Icons.font_download_rounded,
                onToggle: (value) async {
                  useSystemFont = value ?? !useSystemFont;
                  await GStorage.putSetting(
                    SettingsKeys.useSystemFont,
                    useSystemFont,
                  );
                  themeProvider.setFontFamily(useSystemFont);
                  if (defaultThemeColor == 'default') {
                    resetTheme();
                  } else {
                    setTheme(Color(int.parse(defaultThemeColor, radix: 16)));
                  }
                  setState(() {});
                },
                title: const Text('使用系统字体'),
                description: const Text('关闭后使用内置 MiSans 高清屏显字体'),
                initialValue: useSystemFont,
              ),
            ],
            bottomInfo: const Text('动态配色仅支持 Android 12 及以上与桌面平台'),
          ),
          SettingsSection(
            title: const Text('显示'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.contrast_rounded,
                onToggle: (value) async {
                  oledEnhance = value ?? !oledEnhance;
                  await GStorage.putSetting(
                    SettingsKeys.oledEnhance,
                    oledEnhance,
                  );
                  updateOledEnhance();
                  setState(() {});
                },
                title: const Text('OLED优化'),
                description: const Text('深色模式下采用 #000000 纯黑暗房画布'),
                initialValue: oledEnhance,
              ),
            ],
          ),
          if (isDesktop())
            SettingsSection(
              title: const Text('窗口'),
              tiles: [
                SettingsTile.switchTile(
                  leading: Icons.web_asset_rounded,
                  onToggle: (value) async {
                    showWindowButton = value ?? !showWindowButton;
                    await GStorage.putSetting(
                      SettingsKeys.showWindowButton,
                      showWindowButton,
                    );
                    setState(() {});
                  },
                  title: const Text('使用系统标题栏'),
                  description: const Text('重启应用生效'),
                  initialValue: showWindowButton,
                ),
              ],
            ),
          if (Platform.isAndroid)
            SettingsSection(
              title: const Text('屏幕'),
              tiles: [
                SettingsTile(
                  leading: Icons.sixty_fps_rounded,
                  onPressed: (_) async {
                    context.pushNamed('/settings/theme/display');
                  },
                  title: const Text('屏幕帧率'),
                  description: const Text('配置设备最高刷新率模式'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ThemePreviewCard extends StatelessWidget {
  const _ThemePreviewCard({
    required this.modeLabel,
    required this.paletteLabel,
    required this.oledEnhance,
    required this.useDynamicColor,
    required this.selectedCheck,
    required this.onSelectPalette,
  });

  final String modeLabel;
  final String paletteLabel;
  final bool oledEnhance;
  final bool useDynamicColor;
  final bool Function(Map<String, dynamic> entry, int index) selectedCheck;
  final void Function(int index, Color color) onSelectPalette;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.hairline),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 模拟放映室界面层次预览卡
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.canvas,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: tokens.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: tokens.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '放映室实时色阶预览',
                          style: textTheme.labelLarge?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _PreviewBadge(text: modeLabel, color: tokens.accent),
                        if (oledEnhance)
                          _PreviewBadge(
                            text: 'OLED 纯黑',
                            color: tokens.healthy,
                          ),
                        _PreviewBadge(
                          text: paletteLabel,
                          color: tokens.textSecondary,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: tokens.surface1,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: tokens.hairline),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 48,
                              height: 6,
                              decoration: BoxDecoration(
                                color: tokens.accent,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Surface 1 卡片基底',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '护眼中性对比度',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                                color: tokens.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: tokens.surface2,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: tokens.accent.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: tokens.accent,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: tokens.onAccent,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '强调色焦点',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: tokens.accent,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    '实测 4K HDR',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelSmall?.copyWith(
                                      fontSize: 10.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text(
                '主题强调色调色盘',
                style: textTheme.labelLarge?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (useDynamicColor)
                Text(
                  '已启用系统动态配色',
                  style: textTheme.labelSmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Opacity(
            opacity: useDynamicColor ? 0.45 : 1.0,
            child: IgnorePointer(
              ignoring: useDynamicColor,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < colorThemeTypes.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: _SwatchPill(
                          color: colorThemeTypes[i]['color'] as Color,
                          label: colorThemeTypes[i]['label'] as String,
                          selected: selectedCheck(colorThemeTypes[i], i),
                          onTap: () => onSelectPalette(
                            i,
                            colorThemeTypes[i]['color'] as Color,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewBadge extends StatelessWidget {
  const _PreviewBadge({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _SwatchPill extends StatelessWidget {
  const _SwatchPill({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return TvFocusFrame(
      radius: 12,
      child: Material(
        color: selected ? color.withValues(alpha: 0.16) : tokens.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? color : tokens.hairline,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                      width: 1,
                    ),
                  ),
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 12,
                          color:
                              ThemeData.estimateBrightnessForColor(color) ==
                                  Brightness.dark
                              ? Colors.white
                              : Colors.black87,
                        )
                      : null,
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
