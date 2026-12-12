import 'package:flutter/material.dart';
import 'package:kazumi/bbcode/bbcode_widget.dart';
import 'package:kazumi/bean/widget/bangumi_avatar.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/date_time.dart';
import 'package:skeletonizer/skeletonizer.dart';

class UserCommentsCard extends StatefulWidget {
  UserCommentsCard.episode(EpisodeCommentItem item, {super.key})
    : _source = item,
      _comment = _fromEpisode(item.comment),
      _replies = item.replies.map(_fromEpisode).toList();

  UserCommentsCard.character(CharacterCommentItem item, {super.key})
    : _source = item,
      _comment = _fromCharacter(item.comment),
      _replies = item.replies.map(_fromCharacter).toList();

  final Object _source;
  final _CommentData _comment;
  final List<_CommentData> _replies;

  @override
  State<UserCommentsCard> createState() => _UserCommentsCardState();
}

class _UserCommentsCardState extends State<UserCommentsCard> {
  static const _previewCount = 2;
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant UserCommentsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget._source != widget._source) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final type = Theme.of(context).textTheme;
    final replies = widget._replies;
    final visibleCount = _expanded || replies.length <= _previewCount
        ? replies.length
        : _previewCount;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return _CommentSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CommentAuthor(comment: widget._comment),
          const SizedBox(height: 14),
          _CommentBody(content: widget._comment.content),
          if (replies.isNotEmpty) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 8),
              child: Row(
                children: [
                  Icon(Icons.forum_outlined, size: 15, color: tokens.accent),
                  const SizedBox(width: 6),
                  Text(
                    '${replies.length} 条回复',
                    style: type.labelLarge?.copyWith(
                      color: tokens.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              curve: Curves.easeInOutCubicEmphasized,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var index = 0; index < visibleCount; index++)
                    Padding(
                      padding: EdgeInsets.only(top: index == 0 ? 0 : 6),
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.surface2,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: tokens.hairline),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(width: 2.5, color: tokens.accentBorder),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _CommentAuthor(
                                        comment: replies[index],
                                        compact: true,
                                      ),
                                      const SizedBox(height: 8),
                                      _CommentBody(
                                        content: replies[index].content,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (replies.length > _previewCount) ...[
              const SizedBox(height: 8),
              Semantics(
                expanded: _expanded,
                child: SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 42),
                      backgroundColor: tokens.accentSoft,
                      foregroundColor: tokens.accent,
                      side: BorderSide(color: tokens.accentBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: AnimatedRotation(
                      turns: _expanded ? .5 : 0,
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      child: const Icon(Icons.expand_more_rounded, size: 20),
                    ),
                    label: Text(
                      _expanded
                          ? '收起回复'
                          : '展开其余 ${replies.length - _previewCount} 条回复',
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _CommentAuthor extends StatelessWidget {
  const _CommentAuthor({required this.comment, this.compact = false});

  final _CommentData comment;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Row(
      children: [
        ExcludeSemantics(
          child: BangumiAvatar(
            radius: compact ? 15 : 20,
            imageUrl: comment.user.avatar.large,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                comment.user.nickname.isNotEmpty
                    ? comment.user.nickname
                    : comment.user.username,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                dateFormat(comment.createdAt),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommentBody extends StatelessWidget {
  const _CommentBody({required this.content});

  final String content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return DefaultTextStyle.merge(
      style: theme.textTheme.bodyMedium?.copyWith(
        color: tokens.textPrimary,
        height: 1.62,
      ),
      child: content.isEmpty
          ? Text('该评论已被删除', style: TextStyle(color: tokens.textMuted))
          : BBCodeWidget(
              bbcode: content,
              textScaler: MediaQuery.textScalerOf(context),
            ),
    );
  }
}

class UserCommentsCardBone extends StatelessWidget {
  const UserCommentsCardBone({super.key});

  @override
  Widget build(BuildContext context) {
    return const _CommentSurface(
      child: Skeletonizer.zone(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Bone.circle(size: 40),
                SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Bone.text(width: 96),
                    SizedBox(height: 3),
                    Bone.text(width: 64, fontSize: 11),
                  ],
                ),
              ],
            ),
            SizedBox(height: 14),
            Bone.multiText(lines: 2),
          ],
        ),
      ),
    );
  }
}

class _CommentSurface extends StatelessWidget {
  const _CommentSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: tokens.cardSheenGradient,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: tokens.hairline, width: 1),
        ),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }
}

typedef _CommentData = ({User user, String content, int createdAt});

_CommentData _fromEpisode(EpisodeComment comment) => (
  user: comment.user,
  content: comment.comment,
  createdAt: comment.createdAt,
);

_CommentData _fromCharacter(CharacterComment comment) => (
  user: comment.user,
  content: comment.comment,
  createdAt: comment.createdAt,
);
