import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:scrollview_observer/scrollview_observer.dart';

import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/download/download_target.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

Future<EpisodeDownloadEnqueueSummary> enqueueVisibleEpisodes({
  required DownloadTarget target,
  required int road,
  required Iterable<int> episodeNumbers,
}) async {
  if (road < 0 || road >= target.roads.length) {
    return const EpisodeDownloadEnqueueSummary(
      queued: 0,
      restarted: 0,
      skipped: 0,
    );
  }
  final roadData = target.roads[road];
  final requests = <EpisodeDownloadRequest>[];
  for (final episodeNumber in episodeNumbers) {
    final index = episodeNumber - 1;
    if (index < 0 || index >= roadData.data.length) continue;
    final label = index < roadData.identifier.length
        ? roadData.identifier[index].trim()
        : '';
    requests.add(
      EpisodeDownloadRequest(
        episodeNumber: episodeNumber,
        episodeName: label.isNotEmpty ? label : '第$episodeNumber集',
        road: road,
        episodePageUrl: roadData.data[index],
      ),
    );
  }
  final summary = await inject<DownloadController>().enqueueEpisodeDownloads(
    bangumiId: target.recordId,
    bangumiName: target.title,
    bangumiCover: target.coverUrl,
    pluginName: target.pluginName,
    episodes: requests,
  );
  KazumiDialog.showToast(message: _enqueueMessage(summary, requests.length));
  return summary;
}

String _enqueueMessage(EpisodeDownloadEnqueueSummary summary, int requested) {
  if (summary.accepted == 0) {
    return requested <= 1 ? '该集已在下载列表中' : '所选剧集已在下载列表中';
  }
  if (summary.accepted == 1) {
    return '已加入下载队列，可在下载管理中查看';
  }
  return '已添加 ${summary.accepted} 集到下载队列，可在下载管理中查看';
}

class DownloadEpisodeSheet extends StatefulWidget {
  final int road;
  final DownloadTarget target;

  const DownloadEpisodeSheet({
    super.key,
    required this.road,
    required this.target,
  });

  @override
  State<DownloadEpisodeSheet> createState() => _DownloadEpisodeSheetState();
}

class _DownloadEpisodeSheetState extends State<DownloadEpisodeSheet> {
  DownloadTarget get target => widget.target;
  final DownloadController downloadController = inject<DownloadController>();
  final GridObserverController _observerController = GridObserverController();

  final Set<int> _selectedEpisodes = {};
  bool _didJumpToPlayingEpisode = false;

  Road get currentRoadData => target.roads[widget.road];
  int get episodeCount => currentRoadData.data.length;

  Set<String> _collectDownloadedUrls() {
    final record = downloadController.getRecord(
      target.recordId,
      target.pluginName,
    );
    final downloadedUrls = <String>{};
    if (record != null) {
      for (final entry in record.episodes.entries) {
        if (isEpisodeDownloadActive(entry.value)) {
          if (entry.value.episodePageUrl.isNotEmpty) {
            downloadedUrls.add(entry.value.episodePageUrl);
          }
        }
      }
    }
    return downloadedUrls;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final downloadedUrls = _collectDownloadedUrls();
    final selectableEpisodes = <int>[
      for (int i = 1; i <= episodeCount; i++)
        if (!downloadedUrls.contains(currentRoadData.data[i - 1])) i,
    ];
    final downloadedCount = episodeCount - selectableEpisodes.length;
    final allSelected =
        selectableEpisodes.isNotEmpty &&
        _selectedEpisodes.length == selectableEpisodes.length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final minSize =
            (240 * math.max(1.0, textScale) / constraints.maxHeight).clamp(
              0.3,
              1.0,
            );
        return DraggableScrollableSheet(
          initialChildSize: math.max(0.6, minSize),
          minChildSize: minSize,
          maxChildSize: math.max(0.9, minSize),
          expand: false,
          builder: (context, scrollController) {
            _observerController.controller = scrollController;
            if (!_didJumpToPlayingEpisode) {
              _didJumpToPlayingEpisode = true;
              WidgetsBinding.instance.addPostFrameCallback((_) async {
                await Future<void>.delayed(Duration.zero);
                if (!mounted ||
                    target.playingRoad != widget.road ||
                    episodeCount == 0 ||
                    !scrollController.hasClients) {
                  return;
                }
                final index = (target.playingEpisode - 1).clamp(
                  0,
                  episodeCount - 1,
                );
                await _observerController.jumpTo(
                  index: index,
                  isFixedHeight: true,
                );
              });
            }
            return Column(
              children: [
                MaterialBottomSheetHeader(
                  title: '下载选集',
                  description: downloadedCount > 0
                      ? '$episodeCount 集 · $downloadedCount 集已在下载列表'
                      : '共 $episodeCount 集',
                  onClose: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: GridViewObserver(
                    controller: _observerController,
                    child: GridView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 152,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            mainAxisExtent: 52,
                          ),
                      itemCount: episodeCount,
                      itemBuilder: (context, index) {
                        final episodeNumber = index + 1;
                        final episodeUrl = currentRoadData.data[index];
                        final isDownloaded = downloadedUrls.contains(
                          episodeUrl,
                        );
                        final isSelected = _selectedEpisodes.contains(
                          episodeNumber,
                        );
                        return _EpisodeTile(
                          identifier: currentRoadData.identifier[index],
                          isDownloaded: isDownloaded,
                          isSelected: isSelected,
                          onTap: isDownloaded
                              ? null
                              : () {
                                  setState(() {
                                    if (isSelected) {
                                      _selectedEpisodes.remove(episodeNumber);
                                    } else {
                                      _selectedEpisodes.add(episodeNumber);
                                    }
                                  });
                                },
                        );
                      },
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: tokens.surface1,
                    border: Border(top: BorderSide(color: tokens.hairline)),
                  ),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: SafeArea(
                    top: false,
                    child: Row(
                      children: [
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            side: BorderSide(color: tokens.hairline),
                          ),
                          onPressed: selectableEpisodes.isEmpty
                              ? null
                              : () {
                                  setState(() {
                                    _selectedEpisodes.clear();
                                    if (!allSelected) {
                                      _selectedEpisodes.addAll(
                                        selectableEpisodes,
                                      );
                                    }
                                  });
                                },
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              const Opacity(opacity: 0, child: Text('取消全选')),
                              Text(allSelected ? '取消全选' : '全选'),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                              backgroundColor: tokens.accent,
                              foregroundColor: tokens.onAccent,
                            ),
                            onPressed: _selectedEpisodes.isEmpty
                                ? null
                                : () => _startBatchDownload(context),
                            icon: const Icon(Icons.download_rounded, size: 19),
                            label: Text(
                              _selectedEpisodes.isEmpty
                                  ? '选择集数'
                                  : '下载 ${_selectedEpisodes.length} 集',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _startBatchDownload(BuildContext context) {
    final sortedEpisodes = _selectedEpisodes.toList()..sort();
    Navigator.pop(context);
    unawaited(
      enqueueVisibleEpisodes(
        target: target,
        road: widget.road,
        episodeNumbers: sortedEpisodes,
      ),
    );
  }
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.identifier,
    required this.isDownloaded,
    required this.isSelected,
    this.onTap,
  });

  final String identifier;
  final bool isDownloaded;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final backgroundColor = isDownloaded
        ? tokens.surface1.withValues(alpha: 0.6)
        : isSelected
        ? tokens.accentSoft
        : tokens.surface1;
    final borderColor = isDownloaded
        ? tokens.hairline
        : isSelected
        ? tokens.accent
        : tokens.hairline;
    final foregroundColor = isDownloaded
        ? tokens.textMuted
        : isSelected
        ? tokens.accent
        : tokens.textPrimary;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: isSelected ? 1.4 : 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    identifier,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: foregroundColor,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
              if (isDownloaded)
                Positioned(
                  top: 4,
                  right: 5,
                  child: Icon(
                    Icons.download_done_rounded,
                    size: 13,
                    color: tokens.healthy,
                  ),
                )
              else if (isSelected)
                Positioned(
                  top: 4,
                  right: 5,
                  child: Icon(
                    Icons.check_circle_rounded,
                    size: 14,
                    color: tokens.accent,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
