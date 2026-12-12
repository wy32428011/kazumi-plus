import 'package:flutter/material.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/modules/collect/collect_type.dart';
import 'package:kazumi/modules/history/history_module.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class HistoryRecordTile extends StatelessWidget {
  const HistoryRecordTile({
    super.key,
    required this.history,
    required this.onPlay,
    required this.onDetails,
    required this.onDelete,
    required this.collectType,
    required this.onChangeCollect,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.editing = false,
    this.busy = false,
  });

  final History history;
  final VoidCallback onPlay;
  final VoidCallback onDetails;
  final Future<void> Function() onDelete;
  final CollectType collectType;
  final ValueChanged<CollectType>? onChangeCollect;
  final BorderRadius borderRadius;
  final bool editing;
  final bool busy;

  String get _position {
    final progress = history.progresses[history.lastWatchEpisode]?.progress;
    if (progress == null || progress.inSeconds <= 0) return '';
    final seconds = (progress.inSeconds % 60).toString().padLeft(2, '0');
    final minutes = (progress.inMinutes % 60).toString().padLeft(2, '0');
    final position = progress.inHours > 0
        ? '${progress.inHours}:$minutes:$seconds'
        : '${progress.inMinutes}:$seconds';
    return '看到 $position';
  }

  double? get _estimatedProgressRatio {
    final progress = history.progresses[history.lastWatchEpisode]?.progress;
    if (progress == null || progress.inSeconds <= 0) return null;
    // 标准番剧单集约 24 分钟，用于底部轻量进度指示（不超过 95%）
    return (progress.inSeconds / 1440.0).clamp(0.04, 0.95);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final title = history.bangumiItem.nameCn.isEmpty
        ? history.bangumiItem.name
        : history.bangumiItem.nameCn;
    final episode = history.lastWatchEpisodeName.isEmpty
        ? '第 ${history.lastWatchEpisode} 话'
        : history.lastWatchEpisodeName;
    final isOffline =
        HistoryEntryKind.normalize(history.entryKind) ==
        HistoryEntryKind.offline;
    final source = isOffline ? '缓存' : '在线';
    final time = TimeOfDay.fromDateTime(
      history.lastWatchTime.toLocal(),
    ).format(context);
    final image = history.bangumiItem.images['large'] ?? '';
    final position = _position;
    final ratio = _estimatedProgressRatio;

    final tile = Dismissible(
      key: ValueKey(history.key),
      direction: busy || editing
          ? DismissDirection.none
          : DismissDirection.endToStart,
      confirmDismiss: (_) async {
        await onDelete();
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 22),
        decoration: BoxDecoration(
          color: tokens.danger.withValues(alpha: 0.18),
          borderRadius: borderRadius,
          border: Border.all(color: tokens.danger.withValues(alpha: 0.45)),
        ),
        child: Icon(
          Icons.delete_outline_rounded,
          color: tokens.danger,
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: borderRadius,
          border: Border.all(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Positioned.fill(
                child: Semantics(
                  button: !editing && !busy,
                  label: [
                    title,
                    episode,
                    position,
                    source,
                    history.adapterName,
                    time,
                  ].where((text) => text.isNotEmpty).join('，'),
                  child: InkWell(onTap: editing || busy ? null : onPlay),
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(13),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 560;
                        final largeText =
                            MediaQuery.textScalerOf(context).scale(14) > 21;
                        final coverWidth = wide ? 66.0 : 58.0;

                        final content = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w700,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.surface2,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: tokens.hairline),
                                  ),
                                  child: Text(
                                    episode,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (position.isNotEmpty)
                                  Text(
                                    position,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: tokens.accent,
                                          fontWeight: FontWeight.w700,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isOffline
                                        ? tokens.healthy.withValues(alpha: 0.14)
                                        : tokens.accentSoft,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    source,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: isOffline
                                          ? tokens.healthy
                                          : tokens.accent,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Text(
                                  [
                                    if (history.adapterName.isNotEmpty)
                                      history.adapterName,
                                    time,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        );

                        final actions = _actions(context, wide: wide);
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                ExcludeSemantics(
                                  child: IgnorePointer(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: image.isEmpty
                                          ? Container(
                                              width: coverWidth,
                                              height: coverWidth * 1.42,
                                              color: tokens.surface2,
                                              child: Icon(
                                                Icons.movie_outlined,
                                                color: tokens.textMuted,
                                              ),
                                            )
                                          : NetworkImgLayer(
                                              src: image,
                                              width: coverWidth,
                                              height: coverWidth * 1.42,
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: ExcludeSemantics(
                                    child: IgnorePointer(child: content),
                                  ),
                                ),
                                if (!largeText) ...[
                                  const SizedBox(width: 8),
                                  actions,
                                ],
                              ],
                            ),
                            if (largeText) ...[
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: actions,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                  if (ratio != null)
                    LinearProgressIndicator(
                      value: ratio,
                      minHeight: 3,
                      color: tokens.accent,
                      backgroundColor: tokens.surface2,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return TvFocusFrame(radius: 16, child: tile);
  }

  Widget _actions(BuildContext context, {required bool wide}) {
    final tokens = KazumiThemeTokens.of(context);
    if (busy) {
      return const SizedBox(
        width: 44,
        height: 44,
        child: Center(child: LoadingIndicator(size: 22)),
      );
    }
    if (editing) {
      return IconButton(
        tooltip: '删除记录',
        style: IconButton.styleFrom(
          minimumSize: const Size(42, 42),
          backgroundColor: tokens.danger.withValues(alpha: 0.15),
          foregroundColor: tokens.danger,
        ),
        onPressed: onDelete,
        icon: const Icon(Icons.delete_outline_rounded, size: 20),
      );
    }

    final playAction = wide
        ? FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              backgroundColor: tokens.accentSoft,
              foregroundColor: tokens.accent,
              side: BorderSide(color: tokens.accent.withValues(alpha: 0.42)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            onPressed: onPlay,
            icon: const Icon(Icons.play_arrow_rounded, size: 18),
            label: const Text('续播'),
          )
        : IconButton(
            tooltip: '继续播放',
            style: IconButton.styleFrom(
              minimumSize: const Size(40, 40),
              backgroundColor: tokens.accentSoft,
              foregroundColor: tokens.accent,
            ),
            onPressed: onPlay,
            icon: const Icon(Icons.play_arrow_rounded, size: 20),
          );

    final moreMenu = KazumiMenuButton(
      menuChildren: [
        KazumiMenuItem(onPressed: onDetails, label: '番剧详情'),
        SubmenuButton(
          menuChildren: [
            for (final type in CollectType.values)
              KazumiMenuItem(
                selected: collectType == type,
                onPressed: onChangeCollect == null
                    ? null
                    : () => onChangeCollect!(type),
                label: type.label,
              ),
          ],
          child: Text(collectType.label),
        ),
        const Divider(),
        KazumiMenuItem(destructive: true, onPressed: onDelete, label: '删除记录'),
      ],
      builder: (context, toggle) => IconButton(
        tooltip: '更多操作',
        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        onPressed: toggle,
        icon: Icon(Icons.more_horiz_rounded, color: tokens.textSecondary),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        playAction,
        const SizedBox(width: 2),
        moreMenu,
      ],
    );
  }
}
