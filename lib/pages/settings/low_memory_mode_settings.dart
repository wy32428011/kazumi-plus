import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/widget/split_list_row.dart';
import 'package:kazumi/services/network/metered_network_service.dart';
import 'package:kazumi/services/player/low_memory_mode.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class LowMemoryModeSettingsTile extends StatelessWidget {
  const LowMemoryModeSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    return _ModeBuilder(
      builder: (context, mode, isMetered) {
        return SettingsTile(
          leading: Icons.data_saver_on_rounded,
          title: const Text('低内存模式'),
          description: Text(mode.statusDescription(isMetered)),
          value: Text(mode.label),
          trailing: const Icon(Icons.chevron_right_rounded),
          onPressed: (_) => KazumiDialog.show<void>(
            builder: (_) => const _LowMemoryModeDialog(),
          ),
        );
      },
    );
  }
}

class _LowMemoryModeDialog extends StatefulWidget {
  const _LowMemoryModeDialog();

  @override
  State<_LowMemoryModeDialog> createState() => _LowMemoryModeDialogState();
}

class _LowMemoryModeDialogState extends State<_LowMemoryModeDialog> {
  bool _saving = false;

  Future<void> _selectMode(LowMemoryMode? mode) async {
    if (mode == null || _saving) return;
    setState(() => _saving = true);
    try {
      await mode.save();
      if (!mounted) return;
      KazumiDialog.dismiss(context: context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      KazumiDialog.showToast(context: context, message: '设置保存失败，请重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      backgroundColor: tokens.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: tokens.hairline),
      ),
      title: const Text('低内存模式'),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: _ModeBuilder(
          builder: (context, mode, isMetered) {
            final enabled = mode.isEnabled(isMetered: isMetered);
            final accent = enabled ? tokens.accent : tokens.textSecondary;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: enabled ? tokens.accentSoft : tokens.surface1,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: enabled
                            ? tokens.accent.withValues(alpha: 0.45)
                            : tokens.hairline,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          enabled
                              ? Icons.data_saver_on_rounded
                              : Icons.data_usage_rounded,
                          color: accent,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            mode.statusDescription(isMetered),
                            style: textTheme.bodyMedium?.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                RadioGroup<LowMemoryMode>(
                  groupValue: mode,
                  onChanged: _selectMode,
                  child: SplitListGroup(
                    children: [
                      for (final option in LowMemoryMode.values)
                        SettingsTile<LowMemoryMode>.radioTile(
                          title: Text(
                            option == LowMemoryMode.auto
                                ? '${option.label}（默认）'
                                : option.label,
                          ),
                          description: Text(option.description),
                          radioValue: option,
                          enabled: !_saving,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  '减少缓存可显著降低内存占用与预读流量，对 1~2GB 内存电视盒子与 iOS 尤为友好。'
                  '\n选择后立即生效并记住选择；跟随网络仅影响在线播放。',
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => KazumiDialog.dismiss(context: context),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

class _ModeBuilder extends StatefulWidget {
  const _ModeBuilder({required this.builder});

  final Widget Function(BuildContext, LowMemoryMode, bool) builder;

  @override
  State<_ModeBuilder> createState() => _ModeBuilderState();
}

extension _ModePresentation on LowMemoryMode {
  String get label => switch (this) {
    LowMemoryMode.auto => '跟随网络',
    LowMemoryMode.always => '始终开启',
    LowMemoryMode.never => '始终关闭',
  };

  String get description => switch (this) {
    LowMemoryMode.auto => '移动数据自动开启，WLAN / 有线网络自动关闭',
    LowMemoryMode.always => '所有网络均减少缓存，降低内存占用',
    LowMemoryMode.never => '使用完整缓存，移动数据下也不自动开启',
  };

  String statusDescription(bool isMetered) => switch (this) {
    LowMemoryMode.auto =>
      isMetered ? '已自动开启 · 移动数据下减少缓存' : '已自动关闭 · 非移动网络使用完整缓存',
    LowMemoryMode.always => '已手动开启 · 所有网络均减少缓存',
    LowMemoryMode.never => isMetered ? '已手动关闭 · 移动数据使用完整缓存' : '已手动关闭 · 使用完整缓存',
  };
}

class _ModeBuilderState extends State<_ModeBuilder> {
  late final Stream<void> _settingsChanges = LowMemoryMode.watch();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<void>(
      stream: _settingsChanges,
      builder: (context, _) => ValueListenableBuilder<bool>(
        valueListenable: MeteredNetworkService.listenable,
        builder: (context, isMetered, _) =>
            widget.builder(context, LowMemoryMode.current, isMetered),
      ),
    );
  }
}
