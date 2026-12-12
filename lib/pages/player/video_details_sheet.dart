import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/connected_tabs.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_proxy_sheet.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

void showVideoDetailsSheet(
  BuildContext context, {
  required PlayerControlsController playerController,
  Future<void> Function()? onRetryPlayback,
}) {
  showAdaptiveBottomSheet<void>(
    context: context,
    maxHeightFactor: 0.86,
    compactLandscapeMaxHeightFactor: 0.95,
    builder: (context) => _VideoDetailsSheet(
      playerController: playerController,
      onRetryPlayback: onRetryPlayback,
    ),
  );
}

class _LogEntry {
  const _LogEntry({
    required this.raw,
    required this.level,
    required this.prefix,
    required this.message,
  });

  static final RegExp _pattern = RegExp(
    r'^PlayerLog\(prefix: (.*?), level: (.*?), text: (.*)\)$',
    dotAll: true,
  );

  factory _LogEntry.parse(String raw) {
    final match = _pattern.firstMatch(raw);
    if (match == null) {
      return _LogEntry(raw: raw, level: '', prefix: '', message: raw);
    }
    return _LogEntry(
      raw: raw,
      level: match.group(2)!.trim(),
      prefix: match.group(1)!.trim(),
      message: match.group(3)!.trim(),
    );
  }

  final String raw;
  final String level;
  final String prefix;
  final String message;

  bool get isProblem =>
      level == 'fatal' || level == 'error' || level == 'warn';
}

class _VideoDetailsSheet extends StatefulWidget {
  const _VideoDetailsSheet({
    required this.playerController,
    this.onRetryPlayback,
  });

  final PlayerControlsController playerController;
  final Future<void> Function()? onRetryPlayback;

  @override
  State<_VideoDetailsSheet> createState() => _VideoDetailsSheetState();
}

class _VideoDetailsSheetState extends State<_VideoDetailsSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 2,
    vsync: this,
  );
  final ScrollController _logScrollController = ScrollController();
  bool _logInitialScrollDone = false;
  int _lastLogCount = 0;

  PlayerControlsController get playerController => widget.playerController;

  @override
  void dispose() {
    _tabController.dispose();
    _logScrollController.dispose();
    super.dispose();
  }

  void _copyToClipboard(BuildContext context, String value) {
    Clipboard.setData(ClipboardData(text: value));
    KazumiDialog.showToast(message: '已复制到剪贴板', context: context);
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldMessenger(
      child: Builder(
        builder: (context) => Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            children: [
              MaterialBottomSheetHeader(
                title: '播放信息',
                onClose: () => Navigator.of(context).pop(),
              ),
              ConnectedTabs(
                padding: materialBottomSheetTabsPadding,
                controller: _tabController,
                labels: const ['概览', '日志'],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [_buildStatusTab(context), _buildLogTab(context)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusTab(BuildContext context) {
    return Observer(
      builder: (context) {
        final debug = playerController.debug;
        final tokens = KazumiThemeTokens.of(context);
        final sourceResolution =
            debug.playerWidth > 0 && debug.playerHeight > 0
            ? '${debug.playerWidth} × ${debug.playerHeight}'
            : '等待画面';
        final hasOutputResolution =
            debug.outputWidth > 0 && debug.outputHeight > 0;
        final resolution =
            debug.playerWidth > 0 &&
                debug.playerHeight > 0 &&
                hasOutputResolution
            ? '$sourceResolution → ${debug.outputWidth} × ${debug.outputHeight}'
            : sourceResolution;
        return ListView(
          key: const PageStorageKey('video-details-overview'),
          padding: materialBottomSheetContentPadding,
          children: [
            _sectionHeader(tokens, Icons.monitor_heart_outlined, '画面与声音'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: tokens.surface2,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: tokens.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '实时解码与输出分辨率',
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    resolution,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _metricTile(
                          tokens,
                          '视频码率',
                          debug.playerVideoBitrate,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _metricTile(
                          tokens,
                          '音频码率',
                          debug.playerAudioBitrate,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _metricTile(
                          tokens,
                          '画质增强',
                          debug.activeEnhancementSummary,
                          highlight:
                              debug.activeEnhancementSummary.isNotEmpty &&
                              debug.activeEnhancementSummary != '关闭',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _metricTile(
                          tokens,
                          '丢帧数',
                          '${debug.droppedFrames}',
                          valueColor: debug.droppedFrames > 0
                              ? tokens.warning
                              : tokens.healthy,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _sectionHeader(tokens, Icons.hub_outlined, '媒体'),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: tokens.surface2,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: tokens.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _statusField(
                    context,
                    tokens,
                    '媒体地址',
                    playerController.videoUrl,
                    compact: true,
                    monospace: true,
                  ),
                  Divider(height: 1, color: tokens.hairline),
                  ValueListenableBuilder<int>(
                    valueListenable: ProxyRoutingService.changes,
                    builder: (context, _, _) {
                      final decision = ProxyRoutingService.describeRouteForUrl(
                        playerController.videoUrl,
                      );
                      final effectiveLabel =
                          decision.summaryLabel == debug.activeProxySummary
                          ? decision.summaryLabel
                          : '${decision.summaryLabel}（当前播放：${debug.activeProxySummary}）';
                      return ListTile(
                        title: Text(
                          '代理路由',
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          effectiveLabel,
                          style: TextStyle(
                            color: tokens.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        trailing: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: tokens.accent,
                            backgroundColor: tokens.accentSoft,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          onPressed: () {
                            showPlayerProxyQuickSheet(
                              context,
                              videoUrl: playerController.videoUrl,
                              onRetry: widget.onRetryPlayback,
                            );
                          },
                          child: const Text(
                            '设置',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  Divider(height: 1, color: tokens.hairline),
                  _statusField(
                    context,
                    tokens,
                    '播放列表',
                    debug.playerPlaylist,
                    compact: true,
                    monospace: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _sectionHeader(tokens, Icons.memory_rounded, '技术信息'),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: tokens.surface2,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: tokens.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: Theme(
                data: Theme.of(context).copyWith(
                  dividerColor: Colors.transparent,
                ),
                child: Column(
                  children: [
                    ExpansionTile(
                      key: const PageStorageKey('video-parameters'),
                      title: Text(
                        '视频参数',
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      iconColor: tokens.accent,
                      collapsedIconColor: tokens.textSecondary,
                      children: [
                        _statusField(
                          context,
                          tokens,
                          '着色器链',
                          debug.activeShaders,
                          monospace: true,
                        ),
                        _statusField(
                          context,
                          tokens,
                          '编码参数',
                          debug.playerVideoParams,
                          monospace: true,
                        ),
                        _statusField(
                          context,
                          tokens,
                          '轨道',
                          debug.playerVideoTracks,
                          monospace: true,
                        ),
                      ],
                    ),
                    Divider(height: 1, color: tokens.hairline),
                    ExpansionTile(
                      key: const PageStorageKey('audio-parameters'),
                      title: Text(
                        '音频参数',
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      iconColor: tokens.accent,
                      collapsedIconColor: tokens.textSecondary,
                      children: [
                        _statusField(
                          context,
                          tokens,
                          '编码参数',
                          debug.playerAudioParams,
                          monospace: true,
                        ),
                        _statusField(
                          context,
                          tokens,
                          '轨道',
                          debug.playerAudioTracks,
                          monospace: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _sectionHeader(
    KazumiThemeTokens tokens,
    IconData icon,
    String title,
  ) {
    return Row(
      children: [
        Icon(icon, size: 16, color: tokens.accent),
        const SizedBox(width: 6),
        Text(
          title,
          style: TextStyle(
            color: tokens.textSecondary,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _metricTile(
    KazumiThemeTokens tokens,
    String label,
    String value, {
    bool highlight = false,
    Color? valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: highlight ? tokens.accentSoft : tokens.surface3,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlight
              ? tokens.accent.withValues(alpha: 0.4)
              : tokens.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value.isEmpty ? '—' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color:
                  valueColor ??
                  (highlight ? tokens.accent : tokens.textPrimary),
              fontSize: 14,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusField(
    BuildContext context,
    KazumiThemeTokens tokens,
    String label,
    String value, {
    bool compact = false,
    bool monospace = false,
  }) {
    return ListTile(
      title: Text(
        label,
        style: TextStyle(
          color: tokens.textPrimary,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Text(
          value.isEmpty ? '尚未获取' : value,
          maxLines: compact ? 2 : null,
          overflow: compact ? TextOverflow.ellipsis : null,
          style: TextStyle(
            color: value.isEmpty ? tokens.textMuted : tokens.textSecondary,
            fontSize: 12,
            fontFamily: monospace && value.isNotEmpty ? 'monospace' : null,
            height: 1.38,
          ),
        ),
      ),
      trailing: value.isEmpty
          ? null
          : IconButton(
              tooltip: '复制$label',
              icon: Icon(
                Icons.content_copy_rounded,
                size: 18,
                color: tokens.textSecondary,
              ),
              onPressed: () => _copyToClipboard(context, value),
            ),
      onTap: value.isEmpty ? null : () => _copyToClipboard(context, value),
    );
  }

  // Follow new logs only while the user stays near the bottom.
  void _scheduleLogAutoScroll(int logCount) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_logScrollController.hasClients) {
        return;
      }
      final position = _logScrollController.position;
      if (!_logInitialScrollDone) {
        _logInitialScrollDone = true;
        _lastLogCount = logCount;
        position.jumpTo(position.maxScrollExtent);
        return;
      }
      if (logCount != _lastLogCount) {
        _lastLogCount = logCount;
        if (position.maxScrollExtent - position.pixels < 120) {
          position.jumpTo(position.maxScrollExtent);
        }
      }
    });
  }

  Widget _buildLogTab(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Observer(
      builder: (context) {
        final logs = playerController.debug.playerLog;
        _scheduleLogAutoScroll(logs.length);
        return Padding(
          padding: materialBottomSheetContentPadding,
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.surface2,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.hairline),
                    ),
                    child: Text(
                      '${logs.length} 条记录',
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      foregroundColor: tokens.accent,
                      side: BorderSide(
                        color: tokens.accent.withValues(alpha: 0.45),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed: logs.isEmpty
                        ? null
                        : () => _copyToClipboard(context, logs.join('\n')),
                    icon: const Icon(Icons.content_copy_rounded, size: 15),
                    label: const Text(
                      '复制全部',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: tokens.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: logs.isEmpty
                      ? const GeneralEmptyState(
                          icon: Icons.receipt_long_rounded,
                          title: '还没有运行日志',
                          compact: true,
                        )
                      : ListView.builder(
                          key: const PageStorageKey('videoDetailsLogList'),
                          controller: _logScrollController,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          itemCount: logs.length,
                          itemBuilder: (context, index) => _buildLogRow(
                            context,
                            tokens,
                            _LogEntry.parse(logs[index]),
                          ),
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLogRow(
    BuildContext context,
    KazumiThemeTokens tokens,
    _LogEntry entry,
  ) {
    final levelColor = switch (entry.level) {
      'fatal' || 'error' => tokens.danger,
      'warn' => tokens.warning,
      'info' || 'status' => tokens.accent,
      _ => tokens.textMuted,
    };

    return InkWell(
      onTap: () => _copyToClipboard(context, entry.raw),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        child: Text.rich(
          TextSpan(
            children: [
              if (entry.level.isNotEmpty)
                TextSpan(
                  text: '[${entry.level}] ',
                  style: TextStyle(
                    color: levelColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              if (entry.prefix.isNotEmpty)
                TextSpan(
                  text: '${entry.prefix}  ',
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              TextSpan(
                text: entry.message,
                style: TextStyle(
                  color: entry.isProblem
                      ? tokens.textPrimary
                      : tokens.textSecondary,
                ),
              ),
            ],
          ),
          style: const TextStyle(
            fontSize: 12,
            height: 1.42,
            fontFamily: 'monospace',
          ),
        ),
      ),
    );
  }
}
