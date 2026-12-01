import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/player/skip_intro_outro_service.dart';

class _SkipPalette {
  static const bg = Color(0xFF121316);
  static const surface = Color(0xFF191C22);
  static const surfaceElevated = Color(0xFF21252D);
  static const hairline = Color(0xFF2B303A);
  static const tungsten = Color(0xFFD8A85B);
  static const tungstenTint = Color(0x24D8A85B);
  static const textPrimary = Color(0xFFF3F4F6);
  static const textSecondary = Color(0xFFA1A7B3);
  static const textMuted = Color(0xFF6B7280);
}

const _presetDurations = <int>[0, 30, 60, 90, 120, 150];
const _stepDeltas = <int>[-15, -5, -1, 1, 5, 15];

/// 打开「跳过片头/片尾」暗房抽屉 / 底部面板（严禁使用 BackdropFilter）。
Future<void> showPlayerSkipSheet(
  BuildContext context, {
  required String workKey,
  required String workTitle,
  required bool isMovie,
  required bool hasMultipleEpisodes,
  required Duration Function() readPosition,
  required Duration Function() readDuration,
  required Future<void> Function(int introSeconds) onSkipIntroNow,
  SkipIntroOutroStore? store,
}) {
  final resolvedStore = store ?? SkipIntroOutroStore.instance;
  final size = MediaQuery.sizeOf(context);
  final isTv = PlatformEnvironmentService.isTelevision;
  final useSideDrawer = isTv || size.width >= 720;

  if (useSideDrawer) {
    final drawerWidth = isTv ? 420.0 : 380.0;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭跳过片头片尾面板',
      barrierColor: Colors.black.withValues(alpha: 0.54),
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final content = Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: drawerWidth,
            height: double.infinity,
            child: Material(
              color: _SkipPalette.bg,
              shape: const Border(
                left: BorderSide(color: _SkipPalette.hairline, width: 1),
              ),
              child: SafeArea(
                child: PlayerSkipPanel(
                  workKey: workKey,
                  workTitle: workTitle,
                  isMovie: isMovie,
                  hasMultipleEpisodes: hasMultipleEpisodes,
                  readPosition: readPosition,
                  readDuration: readDuration,
                  onSkipIntroNow: onSkipIntroNow,
                  store: resolvedStore,
                  onClose: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
          ),
        );
        return isTv ? FocusScope(autofocus: true, child: content) : content;
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: _SkipPalette.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      side: BorderSide(color: _SkipPalette.hairline, width: 1),
    ),
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 0.84,
      child: PlayerSkipPanel(
        workKey: workKey,
        workTitle: workTitle,
        isMovie: isMovie,
        hasMultipleEpisodes: hasMultipleEpisodes,
        readPosition: readPosition,
        readDuration: readDuration,
        onSkipIntroNow: onSkipIntroNow,
        store: resolvedStore,
        showDragHandle: true,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    ),
  );
}

class PlayerSkipPanel extends StatelessWidget {
  const PlayerSkipPanel({
    super.key,
    required this.workKey,
    required this.workTitle,
    required this.isMovie,
    required this.hasMultipleEpisodes,
    required this.readPosition,
    required this.readDuration,
    required this.onSkipIntroNow,
    required this.store,
    this.showDragHandle = false,
    this.onClose,
  });

  final String workKey;
  final String workTitle;
  final bool isMovie;
  final bool hasMultipleEpisodes;
  final Duration Function() readPosition;
  final Duration Function() readDuration;
  final Future<void> Function(int introSeconds) onSkipIntroNow;
  final SkipIntroOutroStore store;
  final bool showDragHandle;
  final VoidCallback? onClose;

  Future<void> _updateConfig({
    int? introSeconds,
    int? outroSeconds,
  }) async {
    final override = store.getWorkOverride(workKey);
    final resolved = store.resolve(
      workKey: workKey,
      isMovie: isMovie,
      hasMultipleEpisodes: hasMultipleEpisodes,
    );
    final base = override ?? resolved.config;
    final next = SkipIntroOutroConfig.clamped(
      introSeconds: introSeconds ?? base.introSeconds,
      outroSeconds: isMovie ? 0 : (outroSeconds ?? base.outroSeconds),
    );
    await store.setWorkOverride(workKey, next);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final masterEnabled = store.autoSkipEnabled;
        final override = store.getWorkOverride(workKey);
        final resolved = store.resolve(
          workKey: workKey,
          isMovie: isMovie,
          hasMultipleEpisodes: hasMultipleEpisodes,
        );
        final globalDefault = store.globalDefault;
        final displayed =
            (override ?? resolved.config).effectiveFor(isMovie: isMovie);

        final String scopeText;
        if (!masterEnabled) {
          scopeText = '全局自动跳过已关闭';
        } else if (override != null) {
          scopeText = !override.effectiveFor(isMovie: isMovie).isEnabled
              ? '本作品已关闭'
              : '当前作品独立设置';
        } else if (!isMovie && hasMultipleEpisodes) {
          scopeText =
              '跟随全局默认（片头 ${formatSkipSeconds(globalDefault.introSeconds)} · 片尾 ${formatSkipSeconds(globalDefault.outroSeconds)}）';
        } else {
          scopeText = '单集/电影不继承全局默认值';
        }

        final position = readPosition();
        final duration = readDuration();
        final positionSec = position.inSeconds.clamp(
          0,
          SkipIntroOutroConfig.maxSeconds,
        );
        final remainingSec = duration > position
            ? (duration - position).inSeconds.clamp(
                0,
                SkipIntroOutroConfig.maxSeconds,
              )
            : null;

        return Column(
          children: [
            if (showDragHandle) ...[
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: _SkipPalette.hairline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '跳过片头/片尾',
                          style: TextStyle(
                            color: _SkipPalette.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (workTitle.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              workTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _SkipPalette.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (onClose != null)
                    IconButton(
                      tooltip: '关闭',
                      onPressed: onClose,
                      icon: const Icon(
                        Icons.close_rounded,
                        color: _SkipPalette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1, color: _SkipPalette.hairline),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _StatusHeaderCard(
                    scopeText: scopeText,
                    isOverride: override != null,
                    masterEnabled: masterEnabled,
                    onMasterChanged: (value) {
                      unawaited(store.setAutoSkipEnabled(value));
                    },
                  ),
                  const SizedBox(height: 12),
                  _DurationSectionCard(
                    title: '跳过片头',
                    subtitle: '每集开播后自动快进至指定时间点',
                    seconds: displayed.introSeconds,
                    captureLabel:
                        '设为当前时间 (${formatSkipSeconds(positionSec == 0 ? 0 : positionSec)})',
                    captureZeroText: positionSec == 0 ? '设为当前时间 (0:00)' : null,
                    onCapturePressed: () =>
                        unawaited(_updateConfig(introSeconds: positionSec)),
                    onSelectSeconds: (sec) =>
                        unawaited(_updateConfig(introSeconds: sec)),
                    extraAction: displayed.introSeconds > 0
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: _SkipPalette.tungsten,
                                  side: const BorderSide(
                                    color: _SkipPalette.tungsten,
                                  ),
                                ),
                                onPressed: () {
                                  unawaited(
                                    onSkipIntroNow(displayed.introSeconds),
                                  );
                                  onClose?.call();
                                },
                                icon: const Icon(
                                  Icons.fast_forward_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  '立即跳到片头结束 (${formatSkipSeconds(displayed.introSeconds)})',
                                ),
                              ),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 12),
                  if (isMovie)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _SkipPalette.surface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _SkipPalette.hairline),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.movie_filter_rounded,
                            size: 18,
                            color: _SkipPalette.textMuted,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '电影不自动跳过片尾，避免在正片结尾误切版本或片源。',
                              style: TextStyle(
                                color: _SkipPalette.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    _DurationSectionCard(
                      title: '跳过片尾',
                      subtitle: hasMultipleEpisodes
                          ? '到达剩余时长时倒计时 3 秒自动切换下一集'
                          : '存在下一集时倒计时 3 秒自动切换下一集',
                      seconds: displayed.outroSeconds,
                      captureLabel: remainingSec != null
                          ? '设为当前剩余 (${formatSkipSeconds(remainingSec)})'
                          : '等待获取总时长后可捕获剩余时间',
                      onCapturePressed: remainingSec != null
                          ? () => unawaited(
                              _updateConfig(outroSeconds: remainingSec),
                            )
                          : null,
                      onSelectSeconds: (sec) =>
                          unawaited(_updateConfig(outroSeconds: sec)),
                    ),
                ],
              ),
            ),
            const Divider(height: 1, color: _SkipPalette.hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _SkipPalette.textPrimary,
                        side: const BorderSide(color: _SkipPalette.hairline),
                      ),
                      onPressed: override == null
                          ? null
                          : () => unawaited(store.setWorkOverride(workKey, null)),
                      child: const Text('恢复跟随全局默认'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _SkipPalette.tungsten,
                        side: const BorderSide(color: _SkipPalette.hairline),
                      ),
                      onPressed: () => unawaited(
                        store.setWorkOverride(
                          workKey,
                          SkipIntroOutroConfig.disabled,
                        ),
                      ),
                      child: const Text('本作品关闭跳过'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StatusHeaderCard extends StatelessWidget {
  const _StatusHeaderCard({
    required this.scopeText,
    required this.isOverride,
    required this.masterEnabled,
    required this.onMasterChanged,
  });

  final String scopeText;
  final bool isOverride;
  final bool masterEnabled;
  final ValueChanged<bool> onMasterChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _SkipPalette.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _SkipPalette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '自动跳过片头片尾',
                      style: TextStyle(
                        color: _SkipPalette.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      '全局主开关（影响所有作品自动行为）',
                      style: TextStyle(
                        color: _SkipPalette.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: masterEnabled,
                activeThumbColor: _SkipPalette.tungsten,
                onChanged: onMasterChanged,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isOverride
                  ? _SkipPalette.tungstenTint
                  : _SkipPalette.surfaceElevated,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              scopeText,
              style: TextStyle(
                color: isOverride
                    ? _SkipPalette.tungsten
                    : _SkipPalette.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DurationSectionCard extends StatelessWidget {
  const _DurationSectionCard({
    required this.title,
    required this.subtitle,
    required this.seconds,
    required this.captureLabel,
    this.captureZeroText,
    required this.onCapturePressed,
    required this.onSelectSeconds,
    this.extraAction,
  });

  final String title;
  final String subtitle;
  final int seconds;
  final String captureLabel;
  final String? captureZeroText;
  final VoidCallback? onCapturePressed;
  final ValueChanged<int> onSelectSeconds;
  final Widget? extraAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _SkipPalette.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _SkipPalette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: _SkipPalette.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: _SkipPalette.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                formatSkipSeconds(seconds),
                style: TextStyle(
                  color: seconds > 0
                      ? _SkipPalette.tungsten
                      : _SkipPalette.textMuted,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: _SkipPalette.surfaceElevated,
                foregroundColor: _SkipPalette.tungsten,
              ),
              onPressed: onCapturePressed,
              icon: const Icon(Icons.my_location_rounded, size: 16),
              label: Text(captureZeroText ?? captureLabel),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset in _presetDurations)
                ChoiceChip(
                  label: Text(formatSkipSeconds(preset)),
                  selected: seconds == preset,
                  selectedColor: _SkipPalette.tungstenTint,
                  backgroundColor: _SkipPalette.surfaceElevated,
                  side: BorderSide(
                    color: seconds == preset
                        ? _SkipPalette.tungsten
                        : _SkipPalette.hairline,
                  ),
                  labelStyle: TextStyle(
                    color: seconds == preset
                        ? _SkipPalette.tungsten
                        : _SkipPalette.textPrimary,
                    fontSize: 12,
                  ),
                  showCheckmark: false,
                  onSelected: (_) => onSelectSeconds(preset),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final delta in _stepDeltas)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _SkipPalette.textPrimary,
                    side: const BorderSide(color: _SkipPalette.hairline),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () {
                    final next = (seconds + delta).clamp(
                      0,
                      SkipIntroOutroConfig.maxSeconds,
                    );
                    onSelectSeconds(next);
                  },
                  child: Text(
                    delta > 0 ? '+${delta}s' : '${delta}s',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
          ?extraAction,
        ],
      ),
    );
  }
}
