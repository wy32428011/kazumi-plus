import 'package:flutter/material.dart';
import 'package:kazumi/bean/card/comments_card.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/error_widget.dart';
import 'package:kazumi/modules/bangumi/bangumi_interest.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class InfoCommentsView extends StatelessWidget {
  const InfoCommentsView({
    super.key,
    required this.interest,
    required this.comments,
    required this.isLoading,
    required this.hasLoaded,
    required this.hasError,
    required this.onReviewTap,
    required this.onRetry,
    required this.onLoadMore,
  });

  static const _writeReviewLabel = '下面我简单喵两句';
  static const _maxWidth = 950.0;

  final BangumiInterest? interest;
  final List<CommentItem> comments;
  final bool isLoading;
  final bool hasLoaded;
  final bool hasError;
  final VoidCallback onReviewTap;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;

  CommentItem? get _ownComment {
    final review = interest;
    final user = review?.user;
    if (review == null || !review.hasReviewContent || user == null) return null;
    return CommentItem(
      user: user,
      comment: Comment(
        rate: review.rate,
        comment: review.comment,
        updatedAt: review.updatedAt,
      ),
    );
  }

  bool _onScrollEnd(ScrollEndNotification notification) {
    // Nested error views must not trigger pagination.
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical &&
        !isLoading &&
        comments.isNotEmpty &&
        notification.metrics.extentAfter < 200) {
      onLoadMore();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final ownComment = _ownComment;
    final hasReview = interest?.hasReviewContent ?? false;
    final showEmpty =
        hasLoaded && !isLoading && !hasError && comments.isEmpty && !hasReview;
    return SafeArea(
      top: false,
      bottom: false,
      child: LayoutBuilder(builder: (context, constraints) {
        final gutter = ((constraints.maxWidth - _maxWidth) / 2)
            .clamp(16.0, double.infinity);
        return NotificationListener<ScrollEndNotification>(
          onNotification: _onScrollEnd,
          child: CustomScrollView(
            key: const PageStorageKey<String>('吐槽'),
            scrollBehavior: const ScrollBehavior().copyWith(scrollbars: false),
            slivers: [
              SliverOverlapInjector(
                handle:
                    NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              ),
              if (ownComment == null && !showEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 8),
                  sliver: SliverToBoxAdapter(
                    child: _reviewEntry(context, editing: hasReview),
                  ),
                ),
              if (ownComment != null || comments.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverList.separated(
                    addAutomaticKeepAlives: false,
                    itemCount: comments.length + (ownComment == null ? 0 : 1),
                    itemBuilder: (context, index) {
                      if (ownComment != null && index == 0) {
                        return _ownReview(context, ownComment);
                      }
                      return CommentsCard(
                        commentItem:
                            comments[index - (ownComment == null ? 0 : 1)],
                      );
                    },
                    separatorBuilder: (context, _) => Divider(
                      thickness: 1,
                      color: KazumiThemeTokens.of(context).hairline,
                      indent: 10,
                      endIndent: 10,
                    ),
                  ),
                )
              else if (hasError)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: GeneralErrorWidget(
                    title: '评论加载失败',
                    errMsg: '请检查网络连接后重试。',
                    onRetry: onRetry,
                  ),
                )
              else if (showEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: GeneralEmptyState(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: '暂无吐槽',
                    actions: [
                      TextButton(
                        onPressed: onReviewTap,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        child: const Text(_writeReviewLabel),
                      ),
                    ],
                  ),
                )
              else if (isLoading || !hasLoaded)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  sliver: SliverList.builder(
                    itemCount: 4,
                    itemBuilder: (_, _) => const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: CommentsCard.bone(),
                    ),
                  ),
                ),
              if (ownComment != null || comments.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 96 + MediaQuery.paddingOf(context).bottom,
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }

  Widget _reviewEntry(BuildContext context, {required bool editing}) {
    final tokens = KazumiThemeTokens.of(context);
    return Material(
      color: tokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tokens.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onReviewTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.rate_review_outlined,
                  size: 16,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  editing ? '编辑' : _writeReviewLabel,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: tokens.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ownReview(BuildContext context, CommentItem comment) {
    final tokens = KazumiThemeTokens.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.accent.withValues(alpha: 0.38)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CommentsCard.own(commentItem: comment),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onReviewTap,
                style: TextButton.styleFrom(minimumSize: const Size(48, 42)),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('编辑'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
