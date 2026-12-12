import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/card/user_comments_card.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/error_widget.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/modules/bangumi/episode_item.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class EpisodeCommentsView extends StatelessWidget {
  const EpisodeCommentsView({
    super.key,
    required this.episode,
    required this.episodeInfo,
    required this.comments,
    required this.isLoading,
    required this.hasError,
    required this.isAscending,
    required this.onToggleSort,
    required this.onSelectEpisode,
    required this.onRefresh,
  });

  final int episode;
  final EpisodeInfo? episodeInfo;
  final List<EpisodeCommentItem> comments;
  final bool isLoading;
  final bool hasError;
  final bool isAscending;
  final VoidCallback onToggleSort;
  final VoidCallback onSelectEpisode;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ColoredBox(
      color: tokens.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final gutter = constraints.maxWidth > 760
              ? (constraints.maxWidth - 728) / 2
              : 14.0;
          return CustomScrollView(
            key: ValueKey(episode),
            scrollBehavior: const ScrollBehavior().copyWith(
              scrollbars: false,
              dragDevices: {
                PointerDeviceKind.mouse,
                PointerDeviceKind.touch,
                PointerDeviceKind.trackpad,
              },
            ),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
                sliver: SliverToBoxAdapter(
                  child: _EpisodeHeader(
                    episode: episode,
                    info: episodeInfo,
                    onSelectEpisode: onSelectEpisode,
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter + 2, 14, gutter, 10),
                sliver: SliverToBoxAdapter(child: _buildToolbar(context)),
              ),
              if (!isLoading && hasError && comments.isEmpty)
                SliverToBoxAdapter(
                  child: GeneralErrorWidget(
                    icon: Icons.cloud_off_rounded,
                    title: '评论暂时未能加载',
                    errMsg: '请检查网络后重试，或切换分集查看讨论。',
                    onRetry: onRefresh,
                    retryText: '重新加载',
                  ),
                )
              else if (!isLoading && comments.isEmpty)
                const SliverToBoxAdapter(
                  child: GeneralEmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: '本集还没有讨论',
                  ),
                )
              else if (comments.isNotEmpty) ...[
                if (hasError)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                    sliver: SliverToBoxAdapter(
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                        decoration: BoxDecoration(
                          color: tokens.danger.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: tokens.danger.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '刷新失败，已保留现有讨论',
                                style: TextStyle(
                                  color: tokens.danger,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: onRefresh,
                              style: TextButton.styleFrom(
                                foregroundColor: tokens.danger,
                              ),
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => KeepAlive(
                        // Retain BBCode image geometry and expanded discussions.
                        key: ObjectKey(comments[index]),
                        keepAlive: true,
                        child: IndexedSemantics(
                          index: index,
                          child: UserCommentsCard.episode(comments[index]),
                        ),
                      ),
                      childCount: comments.length,
                      findChildIndexCallback: (key) {
                        final index = comments.indexOf(
                          (key as ObjectKey).value as EpisodeCommentItem,
                        );
                        return index < 0 ? null : index;
                      },
                      addAutomaticKeepAlives: false,
                      addRepaintBoundaries: false,
                      addSemanticIndexes: false,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                    child: Text(
                      '已显示全部 ${comments.length} 条讨论 · 来自 Bangumi',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildToolbar(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final type = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final title = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '讨论',
              style: type.titleMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            if ((!isLoading && !hasError) || comments.isNotEmpty) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  '${comments.length}',
                  style: TextStyle(
                    color: tokens.accent,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        );
        final actions = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton.icon(
              onPressed: comments.length > 1 ? onToggleSort : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                foregroundColor: tokens.textPrimary,
                backgroundColor: tokens.surface2,
                side: BorderSide(color: tokens.hairline),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              icon: Icon(
                isAscending
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                size: 16,
                color: tokens.accent,
              ),
              label: Text(
                isAscending ? '最早优先' : '最新优先',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox.square(
              dimension: 38,
              child: IconButton(
                tooltip: isLoading ? '正在加载评论' : '刷新评论',
                onPressed: isLoading ? null : onRefresh,
                style: IconButton.styleFrom(
                  backgroundColor: tokens.surface2,
                  disabledBackgroundColor: tokens.surface2,
                  foregroundColor: tokens.accent,
                  side: BorderSide(color: tokens.hairline),
                ),
                icon: isLoading
                    ? LoadingIndicator(
                        size: 18,
                        color: tokens.accent,
                        semanticsLabel: '正在加载评论',
                      )
                    : const Icon(Icons.refresh_rounded, size: 19),
              ),
            ),
          ],
        );
        if (constraints.maxWidth < 310 ||
            MediaQuery.textScalerOf(context).scale(14) > 19) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: 6),
              Align(alignment: Alignment.centerRight, child: actions),
            ],
          );
        }
        return Row(children: [title, const Spacer(), actions]);
      },
    );
  }
}

class _EpisodeHeader extends StatelessWidget {
  const _EpisodeHeader({
    required this.episode,
    required this.info,
    required this.onSelectEpisode,
  });

  final int episode;
  final EpisodeInfo? info;
  final VoidCallback onSelectEpisode;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final type = Theme.of(context).textTheme;
    final number = info?.episode ?? episode;
    final translatedTitle = info?.nameCn ?? '';
    final originalTitle = info?.name ?? '';
    final title = translatedTitle.isNotEmpty
        ? translatedTitle
        : originalTitle.isNotEmpty
        ? originalTitle
        : '第 $number 集';
    final subtitle = originalTitle.isNotEmpty && originalTitle != title
        ? originalTitle
        : '';
    final episodeType = info?.readType().toUpperCase() ?? 'EP';

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.hairline),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$episodeType $number'.trim(),
                    style: type.labelLarge?.copyWith(
                      color: tokens.onAccent,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: onSelectEpisode,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    backgroundColor: tokens.surface2,
                    foregroundColor: tokens.accent,
                    side: BorderSide(
                      color: tokens.accent.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 6,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  icon: const Icon(Icons.video_library_outlined, size: 16),
                  label: const Text(
                    '切换分集',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            header: true,
            child: Text(
              title,
              style: type.titleMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
            ),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Tooltip(
              message: subtitle,
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
