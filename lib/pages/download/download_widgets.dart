import 'package:flutter/material.dart';

import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/format.dart';

const Duration _kExpandDuration = Duration(milliseconds: 220);
const Curve _kExpandCurve = Curves.easeInOutCubic;

class DownloadRecordCard extends StatelessWidget {
  const DownloadRecordCard({
    super.key,
    required this.record,
    required this.expanded,
    required this.onToggle,
    required this.onResumeAll,
    required this.onDeleteAll,
    required this.totalSpeed,
    required this.episodeTileBuilder,
  });

  final DownloadRecord record;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onResumeAll;
  final VoidCallback onDeleteAll;
  final double totalSpeed;
  final List<Widget> Function() episodeTileBuilder;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final episodes = record.episodes.values;
    final totalCount = episodes.length;
    final completedCount = episodes
        .where((e) => e.status == DownloadStatus.completed)
        .length;
    final activeCount = episodes
        .where(
          (e) =>
              e.status == DownloadStatus.downloading ||
              e.status == DownloadStatus.resolving ||
              e.status == DownloadStatus.pending,
        )
        .length;
    final failedCount = episodes
        .where((e) => e.status == DownloadStatus.failed)
        .length;
    final aggregateProgress = totalCount == 0
        ? 0.0
        : episodes.fold<double>(
                0,
                (sum, e) =>
                    sum +
                    (e.status == DownloadStatus.completed
                        ? 1.0
                        : e.progressPercent),
              ) /
              totalCount;
    final allCompleted = totalCount > 0 && completedCount >= totalCount;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TvFocusFrame(
        radius: 16,
        child: Container(
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: onToggle,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: NetworkImgLayer(
                            src: record.bangumiCover,
                            width: 56,
                            height: 78,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                record.bangumiName,
                                style: textTheme.titleSmall?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _MiniPill(
                                    label: record.pluginName,
                                    color: tokens.textSecondary,
                                    bg: tokens.surface2,
                                    borderColor: tokens.hairline,
                                  ),
                                  _MiniPill(
                                    label: '$completedCount/$totalCount 已完成',
                                    color: allCompleted
                                        ? tokens.healthy
                                        : tokens.accent,
                                    bg: allCompleted
                                        ? tokens.healthy.withValues(alpha: 0.14)
                                        : tokens.accentSoft,
                                  ),
                                  if (activeCount > 0)
                                    _MiniPill(
                                      label: '$activeCount 项进行中',
                                      color: const Color(0xFF38BDF8),
                                      bg: const Color(
                                        0xFF38BDF8,
                                      ).withValues(alpha: 0.14),
                                    ),
                                  if (failedCount > 0)
                                    _MiniPill(
                                      label: '$failedCount 项异常',
                                      color: tokens.danger,
                                      bg: tokens.danger.withValues(alpha: 0.14),
                                    ),
                                  if (totalSpeed > 0)
                                    _MiniPill(
                                      label: formatSpeed(totalSpeed),
                                      color: tokens.accent,
                                      bg: tokens.accentSoft,
                                      borderColor: tokens.accent.withValues(
                                        alpha: 0.4,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        KazumiMenuButton(
                          animated: false,
                          builder: (context, toggle) => IconButton(
                            icon: Icon(
                              Icons.more_horiz_rounded,
                              color: tokens.textSecondary,
                            ),
                            tooltip: '更多操作',
                            onPressed: toggle,
                          ),
                          menuChildren: [
                            KazumiMenuItem(
                              label: '全部开始',
                              onPressed: onResumeAll,
                            ),
                            KazumiMenuItem(
                              label: '全部删除',
                              destructive: true,
                              onPressed: onDeleteAll,
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: AnimatedRotation(
                            turns: expanded ? 0.5 : 0,
                            duration: _kExpandDuration,
                            curve: _kExpandCurve,
                            child: Icon(
                              Icons.expand_more_rounded,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (!allCompleted)
                  LinearProgressIndicator(
                    value: aggregateProgress,
                    minHeight: 3,
                    color: tokens.accent,
                    backgroundColor: tokens.surface2,
                  ),
                AnimatedSize(
                  duration: _kExpandDuration,
                  curve: _kExpandCurve,
                  alignment: Alignment.topCenter,
                  child: expanded
                      ? Container(
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(color: tokens.hairline),
                            ),
                          ),
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                          child: Column(children: episodeTileBuilder()),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPill extends StatelessWidget {
  const _MiniPill({
    required this.label,
    required this.color,
    required this.bg,
    this.borderColor,
  });

  final String label;
  final Color color;
  final Color bg;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class DownloadEpisodeTile extends StatelessWidget {
  const DownloadEpisodeTile({
    super.key,
    required this.episode,
    required this.statusText,
    this.actions = const [],
    this.onPlay,
  });

  final DownloadEpisode episode;
  final String statusText;
  final List<Widget> actions;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final isError = episode.status == DownloadStatus.failed;
    final showProgress =
        episode.status == DownloadStatus.downloading ||
        (episode.status == DownloadStatus.paused &&
            episode.progressPercent > 0);

    final (statusLabel, badgeColor) = switch (episode.status) {
      DownloadStatus.completed => ('完成', tokens.healthy),
      DownloadStatus.downloading => ('下载中', tokens.accent),
      DownloadStatus.resolving => ('解析中', const Color(0xFF38BDF8)),
      DownloadStatus.failed => ('失败', tokens.danger),
      DownloadStatus.paused => ('暂停', tokens.warning),
      _ => ('排队', tokens.textMuted),
    };

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: TvFocusFrame(
        radius: 10,
        child: Material(
          color: tokens.surface2.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPlay,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  _EpisodeStatusBadge(episode: episode),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                episode.episodeName.isNotEmpty
                                    ? episode.episodeName
                                    : '第${episode.episodeNumber}集',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: badgeColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                statusLabel,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: badgeColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          statusText,
                          style: textTheme.bodySmall?.copyWith(
                            color: isError
                                ? tokens.danger
                                : tokens.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (showProgress) ...[
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: episode.progressPercent,
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(3),
                            color: episode.status == DownloadStatus.paused
                                ? tokens.warning
                                : tokens.accent,
                            backgroundColor: tokens.hairline,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  ...actions,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EpisodeStatusBadge extends StatelessWidget {
  const _EpisodeStatusBadge({required this.episode});

  final DownloadEpisode episode;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);

    Color background;
    Widget child;
    switch (episode.status) {
      case DownloadStatus.completed:
        background = tokens.healthy.withValues(alpha: 0.15);
        child = Icon(Icons.check_rounded, size: 17, color: tokens.healthy);
        break;
      case DownloadStatus.downloading:
        background = tokens.accentSoft;
        child = SizedBox(
          width: 19,
          height: 19,
          child: CircularProgressIndicator(
            value: episode.progressPercent > 0 ? episode.progressPercent : null,
            strokeWidth: 2.2,
            color: tokens.accent,
          ),
        );
        break;
      case DownloadStatus.resolving:
        background = tokens.surface3;
        child = const SizedBox(width: 18, height: 18, child: LoadingIndicator());
        break;
      case DownloadStatus.failed:
        background = tokens.danger.withValues(alpha: 0.15);
        child = Icon(
          Icons.error_outline_rounded,
          size: 17,
          color: tokens.danger,
        );
        break;
      case DownloadStatus.paused:
        background = tokens.warning.withValues(alpha: 0.15);
        child = Icon(Icons.pause_rounded, size: 17, color: tokens.warning);
        break;
      case DownloadStatus.pending:
      default:
        background = tokens.surface3;
        child = Icon(
          Icons.schedule_rounded,
          size: 17,
          color: tokens.textSecondary,
        );
        break;
    }

    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Center(child: child),
    );
  }
}
