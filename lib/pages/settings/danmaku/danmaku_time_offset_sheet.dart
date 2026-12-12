import 'package:flutter/material.dart';

import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

const double _minDanmakuTimeOffset = -180;
const double _maxDanmakuTimeOffset = 180;
const int _danmakuTimeOffsetDivisions = 36;

double normalizeDanmakuTimeOffset(double value) {
  return value
      .round()
      .clamp(_minDanmakuTimeOffset, _maxDanmakuTimeOffset)
      .toDouble();
}

String formatDanmakuTimeOffset(double value) {
  if (value == 0) {
    return '无偏移';
  }
  return '${value > 0 ? '延后' : '提前'} ${_formatDanmakuOffsetDuration(value)}';
}

String _formatDanmakuOffsetDuration(double value) {
  final totalSeconds = value.abs().round();
  final minutes = totalSeconds ~/ Duration.secondsPerMinute;
  final seconds = totalSeconds % Duration.secondsPerMinute;
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}';
}

class DanmakuTimeOffsetSheet extends StatefulWidget {
  const DanmakuTimeOffsetSheet({
    super.key,
    this.onTimelineOffsetChanged,
  });

  final VoidCallback? onTimelineOffsetChanged;

  @override
  State<DanmakuTimeOffsetSheet> createState() => _DanmakuTimeOffsetSheetState();
}

class _DanmakuTimeOffsetSheetState extends State<DanmakuTimeOffsetSheet> {
  late double _offset;

  @override
  void initState() {
    super.initState();
    final storedOffset = GStorage.getSetting<double>(
      SettingsKeys.danmakuTimeOffset,
    );
    _offset = normalizeDanmakuTimeOffset(storedOffset);
    if (_offset != storedOffset) {
      GStorage.putSetting<double>(SettingsKeys.danmakuTimeOffset, _offset);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onTimelineOffsetChanged?.call();
        }
      });
    }
  }

  void _updateOffset(double value) {
    final offset = normalizeDanmakuTimeOffset(value);
    if (_offset == offset) return;
    setState(() => _offset = offset);
    GStorage.putSetting<double>(SettingsKeys.danmakuTimeOffset, offset);
    widget.onTimelineOffsetChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MaterialBottomSheetHeader(
          title: '弹幕时间校准',
          description: '弹幕出现太早就延后，太晚就提前。',
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: materialBottomSheetContentPadding,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: tokens.surface1,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: tokens.hairline),
                  ),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _offset == 0
                              ? tokens.surface2
                              : tokens.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _offset == 0
                              ? '与视频同步'
                              : (_offset > 0 ? '弹幕延后' : '弹幕提前'),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: _offset == 0
                                ? tokens.textSecondary
                                : tokens.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          IconButton(
                            tooltip: '提前 1 秒',
                            style: IconButton.styleFrom(
                              backgroundColor: tokens.surface2,
                              foregroundColor: tokens.textPrimary,
                              side: BorderSide(color: tokens.hairline),
                            ),
                            onPressed: _offset > _minDanmakuTimeOffset
                                ? () => _updateOffset(_offset - 1)
                                : null,
                            icon: const Icon(Icons.remove_rounded),
                          ),
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _formatDanmakuOffsetDuration(_offset),
                                style: theme.textTheme.displaySmall?.copyWith(
                                  color: _offset == 0
                                      ? tokens.textPrimary
                                      : tokens.accent,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '延后 1 秒',
                            style: IconButton.styleFrom(
                              backgroundColor: tokens.surface2,
                              foregroundColor: tokens.textPrimary,
                              side: BorderSide(color: tokens.hairline),
                            ),
                            onPressed: _offset < _maxDanmakuTimeOffset
                                ? () => _updateOffset(_offset + 1)
                                : null,
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          for (final step in [-10, -5, 5, 10])
                            ActionChip(
                              backgroundColor: tokens.surface2,
                              side: BorderSide(color: tokens.hairline),
                              label: Text(
                                step > 0 ? '+${step}s' : '${step}s',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () => _updateOffset(_offset + step),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Slider(
                        value: _offset,
                        min: _minDanmakuTimeOffset,
                        max: _maxDanmakuTimeOffset,
                        divisions: _danmakuTimeOffsetDivisions,
                        label: formatDanmakuTimeOffset(_offset),
                        onChanged: _updateOffset,
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '提前 3 分钟',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                          Text(
                            '延后 3 分钟',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: _offset != 0 ? () => _updateOffset(0) : null,
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: const Text('恢复同步'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
