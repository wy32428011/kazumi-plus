import 'package:flutter/material.dart';

import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/modules/bangumi/sync_priority.dart';
import 'package:kazumi/modules/collect/collect_sync_plan.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum CollectSyncDestination { webDavSettings, bangumiSettings }

enum CollectSyncStep {
  webDav('WebDAV 收藏', '合并本地与云端收藏', Icons.cloud_sync_rounded),
  bangumi('Bangumi 状态', '同步追番状态', Icons.bookmarks_rounded),
  upload('回传 WebDAV', '上传合并后的收藏', Icons.cloud_upload_rounded);

  const CollectSyncStep(this._title, this._description, this._icon);

  final String _title;
  final String _description;
  final IconData _icon;

  CollectSyncDestination get _settings => switch (this) {
    bangumi => CollectSyncDestination.bangumiSettings,
    webDav || upload => CollectSyncDestination.webDavSettings,
  };
}

typedef CollectSyncOperation = Future<bool> Function(
  CollectSyncStep step, {
  required ValueChanged<String> onError,
  required void Function(String message, int current, int total) onProgress,
});

enum _StepStatus { waiting, running, succeeded, failed, skipped }

enum _SyncPhase { ready, running, finished }

class _StepState {
  _StepState(this.step);

  final CollectSyncStep step;
  _StepStatus status = _StepStatus.waiting;
  String? message;
  double? progress;
}

class CollectSyncDialog extends StatefulWidget {
  const CollectSyncDialog({
    super.key,
    required this.plan,
    required this.priority,
    required this.onSync,
  });

  final CollectSyncPlan plan;
  final BangumiSyncPriority priority;
  final CollectSyncOperation onSync;

  @override
  State<CollectSyncDialog> createState() => _CollectSyncDialogState();
}

class _CollectSyncDialogState extends State<CollectSyncDialog> {
  late List<_StepState> _steps = _createSteps();
  _SyncPhase _phase = _SyncPhase.ready;

  bool get _running => _phase == _SyncPhase.running;
  bool get _finished => _phase == _SyncPhase.finished;

  List<_StepState> _createSteps() => [
    if (widget.plan.shouldSyncWebDavCollectibles)
      _StepState(CollectSyncStep.webDav),
    if (widget.plan.shouldSyncBangumi) _StepState(CollectSyncStep.bangumi),
    if (widget.plan.shouldSyncWebDavCollectibles &&
        widget.plan.shouldSyncBangumi)
      _StepState(CollectSyncStep.upload),
  ];

  bool get _active => mounted && (ModalRoute.of(context)?.isActive ?? false);
  bool get _hasFailure =>
      _steps.any((step) => step.status == _StepStatus.failed);
  bool get _hasSuccess =>
      _steps.any((step) => step.status == _StepStatus.succeeded);

  Future<void> _start() async {
    if (_running || !widget.plan.canSync) return;
    setState(() {
      _steps = _createSteps();
      _phase = _SyncPhase.running;
    });
    for (final state in _steps) {
      if (!_active) return;
      if (state.step == CollectSyncStep.upload &&
          !widget.plan.shouldUploadWebDavAfterBangumi(
            webDavSynced: _steps.any(
              (s) =>
                  s.step == CollectSyncStep.webDav &&
                  s.status == _StepStatus.succeeded,
            ),
            bangumiSynced: _steps.any(
              (s) =>
                  s.step == CollectSyncStep.bangumi &&
                  s.status == _StepStatus.succeeded,
            ),
          )) {
        setState(() {
          state.status = _StepStatus.skipped;
          state.message = '前两步未全部完成';
        });
        continue;
      }
      setState(() {
        state.status = _StepStatus.running;
        state.message = '正在连接…';
      });
      bool succeeded = false;
      String? failure;
      try {
        succeeded = await widget.onSync(
          state.step,
          onError: (message) => failure = message,
          onProgress: (message, current, total) {
            if (!_active || state.status != _StepStatus.running) return;
            setState(() {
              state.message = total > 0
                  ? '$message · $current / $total'
                  : message;
              state.progress = total > 0
                  ? (current / total).clamp(0.0, 1.0).toDouble()
                  : null;
            });
          },
        );
      } catch (_) {
        failure ??= '连接中断，请检查网络或设置';
      }
      if (!_active) return;
      setState(() {
        state.status = succeeded ? _StepStatus.succeeded : _StepStatus.failed;
        state.message = succeeded ? null : failure ?? '请检查网络或同步设置';
        state.progress = null;
      });
    }
    if (!_active) return;
    setState(() => _phase = _SyncPhase.finished);
  }

  String get _title {
    if (!widget.plan.canSync) return '开启收藏同步';
    if (_running) return '正在同步收藏';
    if (!_finished) return '同步收藏';
    if (!_hasFailure) return '收藏已同步';
    return _hasSuccess ? '部分同步完成' : '同步未完成';
  }

  String? get _description {
    if (!widget.plan.canSync) return '选择同步服务';
    if (_running) {
      final current = _steps.indexWhere((s) => s.status == _StepStatus.running);
      return '第 ${current + 1} / ${_steps.length} 步 · 请保持应用开启';
    }
    if (!_finished) return '同步全部收藏分类';
    if (_hasFailure && _hasSuccess) return '已完成的更改已保留';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final failed = _finished && _hasFailure;
    final description = _description;

    return PopScope(
      canPop: !_running,
      child: AlertDialog(
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 440),
        insetPadding: const EdgeInsets.all(20),
        backgroundColor: tokens.surface2,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        scrollable: true,
        iconPadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        icon: Center(
          child: AnimatedSwitcher(
            duration: duration,
            child: _running
                ? LoadingIndicator(
                    key: const ValueKey('syncing'),
                    size: 56,
                    color: tokens.accent,
                    semanticsLabel: '正在同步收藏',
                  )
                : StateIconBadge(
                    key: ValueKey((_finished, failed)),
                    icon: failed
                        ? Icons.sync_problem_rounded
                        : _finished
                        ? Icons.done_all_rounded
                        : Icons.sync_rounded,
                    size: 56,
                    iconSize: 28,
                    backgroundColor: failed
                        ? tokens.danger.withValues(alpha: 0.16)
                        : _finished
                        ? tokens.healthy.withValues(alpha: 0.16)
                        : tokens.accentSoft,
                    foregroundColor: failed
                        ? tokens.danger
                        : _finished
                        ? tokens.healthy
                        : tokens.accent,
                  ),
          ),
        ),
        titlePadding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
        title: Semantics(
          liveRegion: true,
          child: Text(_title, textAlign: TextAlign.center),
        ),
        titleTextStyle: theme.textTheme.titleLarge?.copyWith(
          color: tokens.textPrimary,
          fontWeight: FontWeight.w700,
        ),
        contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        content: SizedBox(
          width: 392,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (description != null) ...[
                Text(
                  description,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
              ],
              if (!widget.plan.canSync) ...[
                _setupRow(CollectSyncDestination.webDavSettings),
                const SizedBox(height: 8),
                _setupRow(CollectSyncDestination.bangumiSettings),
              ] else ...[
                for (var i = 0; i < _steps.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _stepRow(_steps[i], i),
                ],
                if (_phase == _SyncPhase.ready &&
                    widget.plan.shouldSyncBangumi) ...[
                  const SizedBox(height: 14),
                  Text(
                    '冲突处理：${widget.priority.label}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        actionsOverflowButtonSpacing: 8,
        actions: _running
            ? null
            : [
                if (!_finished || failed)
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(64, 44),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      widget.plan.canSync && !_finished ? '取消' : '关闭',
                    ),
                  ),
                if (widget.plan.canSync)
                  StateActionButton(
                    onPressed: _finished && !failed
                        ? () => Navigator.of(context).pop()
                        : _start,
                    icon: _finished
                        ? (failed ? Icons.refresh_rounded : Icons.check_rounded)
                        : Icons.sync_rounded,
                    text: _finished ? (failed ? '重新同步' : '完成') : '开始同步',
                  ),
              ],
      ),
    );
  }

  Widget _setupRow(CollectSyncDestination destination) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final (title, description, icon) = switch (destination) {
      CollectSyncDestination.webDavSettings => (
        'WebDAV',
        '设置服务器，开启收藏同步',
        Icons.cloud_sync_rounded,
      ),
      CollectSyncDestination.bangumiSettings => (
        'Bangumi',
        '连接账号，开启状态同步',
        Icons.bookmarks_rounded,
      ),
    };
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 4,
          ),
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: tokens.accent),
          ),
          title: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: tokens.textMuted,
          ),
          onTap: () => Navigator.of(context).pop(destination),
        ),
      ),
    );
  }

  Widget _stepRow(_StepState state, int index) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final active = state.status == _StepStatus.running;
    final failed = state.status == _StepStatus.failed;
    final succeeded = state.status == _StepStatus.succeeded;

    final detail = state.status == _StepStatus.waiting
        ? (_running ? null : state.step._description)
        : state.message;
    final statusColor = failed
        ? tokens.danger
        : active
        ? tokens.accent
        : succeeded
        ? tokens.healthy
        : tokens.textSecondary;

    final statusLabel = switch (state.status) {
      _StepStatus.waiting => _running ? '等待中' : '第 ${index + 1} 步',
      _StepStatus.running => '同步中',
      _StepStatus.succeeded => '已完成',
      _StepStatus.failed => '未完成',
      _StepStatus.skipped => '已跳过',
    };
    final icon = switch (state.status) {
      _StepStatus.succeeded => Icons.check_circle_rounded,
      _StepStatus.failed => Icons.error_outline_rounded,
      _StepStatus.skipped => Icons.remove_circle_outline_rounded,
      _ => state.step._icon,
    };

    return Semantics(
      container: true,
      child: Container(
        decoration: BoxDecoration(
          color: failed
              ? tokens.danger.withValues(alpha: 0.10)
              : active
              ? tokens.accentSoft
              : tokens.surface1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: failed
                ? tokens.danger.withValues(alpha: 0.45)
                : active
                ? tokens.accent.withValues(alpha: 0.50)
                : tokens.hairline,
          ),
        ),
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, size: 22, color: statusColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        state.step._title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          statusLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: statusColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (detail != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: failed ? tokens.danger : tokens.textSecondary,
                      ),
                    ),
                  ],
                  if (failed && _finished) ...[
                    const SizedBox(height: 4),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: tokens.danger,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        minimumSize: const Size(48, 36),
                      ),
                      onPressed: () =>
                          Navigator.of(context).pop(state.step._settings),
                      icon: const Icon(Icons.settings_rounded, size: 16),
                      label: const Text('检查设置'),
                    ),
                  ],
                  if (active && state.progress != null) ...[
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: state.progress,
                      color: tokens.accent,
                      backgroundColor: tokens.hairline,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(4),
                      semanticsLabel: state.step._title,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
