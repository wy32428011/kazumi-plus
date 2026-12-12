import 'package:flutter/material.dart';
import 'package:kazumi/bean/widget/bangumi_avatar.dart';
import 'package:kazumi/modules/comments/comment_item.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:kazumi/utils/date_time.dart';

class CommentsCard extends StatelessWidget {
  const CommentsCard({
    super.key,
    required CommentItem this.commentItem,
  }) : _isOwn = false;

  const CommentsCard.bone({super.key}) : commentItem = null, _isOwn = false;

  const CommentsCard.own({
    super.key,
    required CommentItem this.commentItem,
  }) : _isOwn = true;

  final CommentItem? commentItem;
  final bool _isOwn;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final item = commentItem;
    if (item == null) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.hairline),
        ),
        child: const Skeletonizer.zone(
          enabled: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Bone.circle(size: 36),
                  SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Bone.text(width: 84),
                      SizedBox(height: 6),
                      Bone.text(width: 64),
                    ],
                  ),
                ],
              ),
              SizedBox(height: 10),
              Bone.multiText(lines: 2),
            ],
          ),
        ),
      );
    }

    return SelectionArea(
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: tokens.cardSheenGradient,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _isOwn ? tokens.accentBorder : tokens.hairline,
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                BangumiAvatar(imageUrl: item.user.avatar.large),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.user.nickname,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          if (_isOwn)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.accentSoft,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: tokens.accentBorder,
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                '我的吐槽',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.accent,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        dateFormat(item.comment.updatedAt),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                RatingBarIndicator(
                  itemCount: 5,
                  unratedColor: tokens.surface3,
                  rating: item.comment.rate.toDouble() / 2,
                  itemBuilder: (context, index) => Icon(
                    Icons.star_rounded,
                    color: tokens.accent,
                  ),
                  itemSize: 18.0,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.comment.comment,
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 13.5,
                height: 1.55,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
