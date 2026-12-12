import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/download/download_widgets.dart';
import 'package:kazumi/pages/video/video_playback_args.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/format.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({
    super.key,
    required this.controller,
  });

  final DownloadController controller;

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  DownloadController get downloadController => widget.controller;

  // Keep expansion state across controller snapshot replacements.
  final Map<String, bool> _expanded = {};

  @override
  void initState() {
    super.initState();
    downloadController.refreshRecords();
  }

  bool _isExpanded(String recordKey, DownloadRecord record) {
    return _expanded.putIfAbsent(
      recordKey,
      () => record.episodes.values.any(
        (e) => e.status != DownloadStatus.completed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: SysAppBar(
        title: Text(
          '下载管理',
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w700,
            color: tokens.textPrimary,
          ),
        ),
      ),
      body: Observer(
        builder: (context) {
          final recordKeys = downloadController.recordKeys.toList();
          _expanded.removeWhere((key, _) => !recordKeys.contains(key));
          if (recordKeys.isEmpty) {
            return const GeneralEmptyState(
              icon: Icons.download_rounded,
              title: '还没有下载记录',
            );
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final inset = constraints.maxWidth < 600 ? 16.0 : 24.0;
              return ListView.builder(
                padding: EdgeInsets.fromLTRB(inset, 12, inset, 28),
                itemCount: recordKeys.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1020),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: _buildOverviewBar(recordKeys),
                        ),
                      ),
                    );
                  }
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1020),
                      child: _buildRecordCard(recordKeys[index - 1]),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildOverviewBar(List<String> recordKeys) {
    return Observer(
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        final textTheme = Theme.of(context).textTheme;
        var totalEpisodes = 0;
        var completedEpisodes = 0;
        var activeEpisodes = 0;
        var globalSpeed = 0.0;

        for (final key in recordKeys) {
          final record = downloadController.getRecordSnapshot(key);
          if (record == null) continue;
          for (final ep in record.episodes.values) {
            totalEpisodes++;
            if (ep.status == DownloadStatus.completed) {
              completedEpisodes++;
            } else if (ep.status == DownloadStatus.downloading ||
                ep.status == DownloadStatus.resolving ||
                ep.status == DownloadStatus.pending) {
              activeEpisodes++;
              if (ep.status == DownloadStatus.downloading) {
                globalSpeed += downloadController.getSpeed(
                  record.bangumiId,
                  record.pluginName,
                  ep.episodeNumber,
                );
              }
            }
          }
        }

        final ratio = totalEpisodes == 0
            ? 0.0
            : (completedEpisodes / totalEpisodes).clamp(0.0, 1.0);

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.hairline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          activeEpisodes > 0
                              ? Icons.downloading_rounded
                              : Icons.offline_pin_rounded,
                          size: 19,
                          color: tokens.accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '离线缓存队列 · ${recordKeys.length} 部作品',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$completedEpisodes / $totalEpisodes 集已完成'
                              '${activeEpisodes > 0 ? ' · $activeEpisodes 集传输中' : ' · 全部任务已就绪'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (globalSpeed > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: tokens.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.speed_rounded,
                            size: 15,
                            color: tokens.accent,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            formatSpeed(globalSpeed),
                            style: textTheme.labelMedium?.copyWith(
                              color: tokens.accent,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (totalEpisodes > 0 && completedEpisodes < totalEpisodes) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: ratio,
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(4),
                  color: tokens.accent,
                  backgroundColor: tokens.surface2,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildRecordCard(String recordKey) {
    return Observer(
      builder: (context) {
        final record = downloadController.getRecordSnapshot(recordKey);
        if (record == null) {
          return const SizedBox.shrink();
        }

        var totalSpeed = 0.0;
        for (final e in record.episodes.values) {
          if (e.status == DownloadStatus.downloading) {
            totalSpeed += downloadController.getSpeed(
              record.bangumiId,
              record.pluginName,
              e.episodeNumber,
            );
          }
        }
        final expanded = _isExpanded(recordKey, record);

        return DownloadRecordCard(
          record: record,
          expanded: expanded,
          onToggle: () {
            setState(() => _expanded[recordKey] = !expanded);
          },
          onResumeAll: () {
            downloadController.resumeAllDownloads(
              record.bangumiId,
              record.pluginName,
            );
            KazumiDialog.showToast(message: '已开始恢复下载');
          },
          onDeleteAll: () => _confirmDeleteRecord(record),
          totalSpeed: totalSpeed,
          episodeTileBuilder: () {
            final episodes = record.episodes.values.toList()
              ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
            return episodes.map((ep) => _buildEpisodeTile(record, ep)).toList();
          },
        );
      },
    );
  }

  Widget _buildEpisodeTile(DownloadRecord record, DownloadEpisode episode) {
    return DownloadEpisodeTile(
      episode: episode,
      statusText: _getStatusText(record, episode),
      actions: _getActionButtons(record, episode),
      onPlay: episode.status == DownloadStatus.completed
          ? () => _playEpisode(record, episode)
          : null,
    );
  }

  String _getStatusText(DownloadRecord record, DownloadEpisode episode) {
    switch (episode.status) {
      case DownloadStatus.completed:
        return '已完成 · ${formatBytes(episode.totalBytes)}';
      case DownloadStatus.downloading:
        final speed = downloadController.getSpeed(
          record.bangumiId,
          record.pluginName,
          episode.episodeNumber,
        );
        final speedText = speed > 0 ? ' · ${formatSpeed(speed)}' : '';
        return '${(episode.progressPercent * 100).toStringAsFixed(0)}% · '
            '${episode.downloadedSegments}/${episode.totalSegments} 分片$speedText';
      case DownloadStatus.failed:
        return episode.errorMessage.isNotEmpty ? episode.errorMessage : '下载失败';
      case DownloadStatus.paused:
        return '已暂停 · ${(episode.progressPercent * 100).toStringAsFixed(0)}%';
      case DownloadStatus.pending:
        return '排队中';
      case DownloadStatus.resolving:
        return '正在解析视频源';
      default:
        return '';
    }
  }

  List<Widget> _getActionButtons(
    DownloadRecord record,
    DownloadEpisode episode,
  ) {
    final tokens = KazumiThemeTokens.of(context);
    final buttons = <Widget>[];

    switch (episode.status) {
      case DownloadStatus.completed:
        buttons.add(
          IconButton(
            icon: Icon(
              Icons.play_arrow_rounded,
              size: 20,
              color: tokens.accent,
            ),
            onPressed: () => _playEpisode(record, episode),
            tooltip: '播放',
            visualDensity: VisualDensity.compact,
          ),
        );
        break;
      case DownloadStatus.downloading:
        buttons.add(
          IconButton(
            icon: Icon(
              Icons.pause_rounded,
              size: 20,
              color: tokens.textPrimary,
            ),
            onPressed: () => downloadController.pauseDownload(
              record.bangumiId,
              record.pluginName,
              episode.episodeNumber,
            ),
            tooltip: '暂停',
            visualDensity: VisualDensity.compact,
          ),
        );
        break;
      case DownloadStatus.paused:
        buttons.add(
          IconButton(
            icon: Icon(
              Icons.play_arrow_rounded,
              size: 20,
              color: tokens.accent,
            ),
            onPressed: () => downloadController.retryDownload(
              bangumiId: record.bangumiId,
              pluginName: record.pluginName,
              episodeNumber: episode.episodeNumber,
            ),
            tooltip: '继续',
            visualDensity: VisualDensity.compact,
          ),
        );
        break;
      case DownloadStatus.failed:
        buttons.add(
          IconButton(
            icon: Icon(Icons.refresh_rounded, size: 20, color: tokens.warning),
            onPressed: () => downloadController.retryDownload(
              bangumiId: record.bangumiId,
              pluginName: record.pluginName,
              episodeNumber: episode.episodeNumber,
            ),
            tooltip: '重试',
            visualDensity: VisualDensity.compact,
          ),
        );
        break;
      case DownloadStatus.pending:
        buttons.add(
          IconButton(
            icon: Icon(
              Icons.vertical_align_top_rounded,
              size: 19,
              color: tokens.accent,
            ),
            onPressed: () {
              downloadController.priorityDownload(
                bangumiId: record.bangumiId,
                pluginName: record.pluginName,
                episodeNumber: episode.episodeNumber,
              );
              KazumiDialog.showToast(message: '已插队优先下载');
            },
            tooltip: '优先下载',
            visualDensity: VisualDensity.compact,
          ),
        );
        break;
      default:
        break;
    }

    buttons.add(
      IconButton(
        icon: Icon(
          Icons.delete_outline_rounded,
          size: 19,
          color: tokens.textMuted,
        ),
        onPressed: () => _confirmDeleteEpisode(record, episode),
        tooltip: '删除',
        visualDensity: VisualDensity.compact,
      ),
    );

    return buttons;
  }

  void _playEpisode(DownloadRecord record, DownloadEpisode episode) {
    final localPath = downloadController.getLocalVideoPath(
      record.bangumiId,
      record.pluginName,
      episode.episodeNumber,
    );
    if (localPath == null) {
      KazumiDialog.showToast(message: '本地文件不存在');
      return;
    }

    final bangumiItem = BangumiItem(
      id: record.bangumiId,
      type: 2,
      name: record.bangumiName,
      nameCn: record.bangumiName,
      summary: '',
      airDate: '',
      airWeekday: 0,
      rank: 0,
      images: {'large': record.bangumiCover},
      tags: [],
      alias: [],
      ratingScore: 0.0,
      votes: 0,
      votesCount: [],
      info: '',
    );

    final downloadedEpisodes = downloadController.getCompletedEpisodes(
      record.bangumiId,
      record.pluginName,
    );

    context.pushNamed(
      '/video/',
      arguments: OfflineVideoPlaybackArgs(
        bangumiItem: bangumiItem,
        pluginName: record.pluginName,
        episodeNumber: episode.episodeNumber,
        road: episode.road,
        downloadedEpisodes: downloadedEpisodes,
      ),
    );
  }

  void _confirmDeleteEpisode(DownloadRecord record, DownloadEpisode episode) {
    KazumiDialog.show(
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        return AlertDialog(
          backgroundColor: tokens.surface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: tokens.hairline),
          ),
          title: const Text('删除下载'),
          content: Text(
            '确定要删除「${episode.episodeName.isNotEmpty ? episode.episodeName : '第${episode.episodeNumber}集'}」的下载文件吗？',
          ),
          actions: [
            TextButton(
              onPressed: () => KazumiDialog.dismiss(),
              child: Text('取消', style: TextStyle(color: tokens.textSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                KazumiDialog.dismiss();
                await _deleteDownload(
                  () => downloadController.deleteEpisode(
                    record.bangumiId,
                    record.pluginName,
                    episode.episodeNumber,
                  ),
                );
              },
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
  }

  void _confirmDeleteRecord(DownloadRecord record) {
    KazumiDialog.show(
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        return AlertDialog(
          backgroundColor: tokens.surface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: tokens.hairline),
          ),
          title: const Text('删除全部下载'),
          content: Text('确定要删除「${record.bangumiName}」的所有下载文件吗？'),
          actions: [
            TextButton(
              onPressed: () => KazumiDialog.dismiss(),
              child: Text('取消', style: TextStyle(color: tokens.textSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                KazumiDialog.dismiss();
                await _deleteDownload(
                  () => downloadController.deleteRecord(
                    record.bangumiId,
                    record.pluginName,
                  ),
                );
              },
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _deleteDownload(Future<void> Function() delete) async {
    try {
      await delete();
    } catch (e) {
      KazumiLogger().w('DownloadPage: failed to delete download', error: e);
      if (!mounted) return;
      KazumiDialog.show(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除失败'),
          content: const Text('删除下载文件失败，请稍后重试'),
          actions: [
            TextButton(
              onPressed: () => KazumiDialog.dismiss(context: context),
              child: const Text('确定'),
            ),
          ],
        ),
      );
    }
  }
}
