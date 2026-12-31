import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class BangumiTimelineCard extends StatefulWidget {
  const BangumiTimelineCard({
    super.key,
    required this.bangumiItem,
    required this.showRating,
    required this.onTap,
    this.isWatching = false,
    this.compact = false,
  });

  final BangumiItem bangumiItem;
  final bool showRating;
  final bool isWatching;
  final bool compact;
  final VoidCallback onTap;

  static final _episodePattern = RegExp(
    r'^\s*([1-9]\d*)\s*[话話集](?=\s*(?:[/／]|$))',
  );

  static const _contentPadding = 12.0;
  static const _cornerRadius = 18.0;
  static const _coverRadius = 13.0;
  static const _titleFontSize = 15.5;
  static const _titleLineHeight = 1.45;
  static const _labelFontSize = 12.0;
  static const _labelLineHeight = 4 / 3;
  static const _metadataGap = 7.0;
  static const _footerGap = 10.0;
  static const _ratingIconSize = 15.0;
  static const _ratingPadding = EdgeInsets.symmetric(
    horizontal: 10,
    vertical: 5,
  );

  // Shared by the grid and card to keep their text-scaled heights in sync.
  static double heightFor(TextScaler scaler, {bool compact = false}) {
    final titleHeight = scaler.scale(_titleFontSize) * _titleLineHeight * 2;
    final labelHeight = scaler.scale(_labelFontSize) * _labelLineHeight;
    final footerHeight =
        math.max(_ratingIconSize, labelHeight) + _ratingPadding.vertical;
    final contentHeight = math.max(
      compact ? 120.0 : 136.0,
      titleHeight + _metadataGap + labelHeight + _footerGap + footerHeight,
    );
    return _contentPadding * 2 + contentHeight;
  }

  @override
  State<BangumiTimelineCard> createState() => _BangumiTimelineCardState();
}

class _BangumiTimelineCardState extends State<BangumiTimelineCard> {
  bool _hovered = false;

  String _supportingText(String title) {
    final bangumiItem = widget.bangumiItem;
    // Calendar entries expose episode counts through info.
    final episodes = BangumiTimelineCard._episodePattern.firstMatch(
      bangumiItem.info,
    );
    final tags = bangumiItem.metaTags.isNotEmpty
        ? bangumiItem.metaTags
        : bangumiItem.tags.map((tag) => tag.name);
    final metadata = <String>[
      if (episodes != null) '${episodes.group(1)} 话',
      ...tags
          .map((name) => name.trim())
          .where((name) => name.isNotEmpty)
          .toSet(),
    ];
    if (metadata.isNotEmpty) return metadata.take(3).join(' · ');
    final originalName = bangumiItem.name.trim();
    return originalName != title ? originalName : '';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final highlightBorder = _hovered || widget.isWatching;
    final isDark = tokens.isDark;

    return TvFocusFrame(
      radius: BangumiTimelineCard._cornerRadius,
      child: Semantics(
        button: true,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AnimatedContainer(
            duration: disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              gradient: _hovered
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [tokens.surface2, tokens.surface1],
                    )
                  : tokens.cardSheenGradient,
              borderRadius: const BorderRadius.all(
                Radius.circular(BangumiTimelineCard._cornerRadius),
              ),
              border: Border.all(
                color: highlightBorder
                    ? tokens.accentBorder
                    : tokens.hairline.withValues(alpha: isDark ? 0.38 : 0.65),
                width: highlightBorder ? 1.0 : 0.8,
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: const BorderRadius.all(
                  Radius.circular(BangumiTimelineCard._cornerRadius),
                ),
                onTap: widget.onTap,
                child: SizedBox(
                  height: BangumiTimelineCard.heightFor(
                    MediaQuery.textScalerOf(context),
                    compact: widget.compact,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(
                      BangumiTimelineCard._contentPadding,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildCover(context, tokens),
                        SizedBox(width: widget.compact ? 12 : 15),
                        Expanded(child: _buildDetails(context, tokens)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetails(BuildContext context, KazumiThemeTokens tokens) {
    final theme = Theme.of(context);
    final translatedName = widget.bangumiItem.nameCn.trim();
    final title = translatedName.isNotEmpty
        ? translatedName
        : widget.bangumiItem.name.trim();
    final supportingText = _supportingText(title);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            color: tokens.textPrimary,
            fontSize: BangumiTimelineCard._titleFontSize,
            fontWeight: FontWeight.w700,
            height: BangumiTimelineCard._titleLineHeight,
          ),
        ),
        if (supportingText.isNotEmpty) ...[
          const SizedBox(height: BangumiTimelineCard._metadataGap),
          Text(
            supportingText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
              fontSize: BangumiTimelineCard._labelFontSize,
              height: BangumiTimelineCard._labelLineHeight,
            ),
          ),
        ],
        if (widget.showRating || widget.isWatching) ...[
          const Spacer(),
          const SizedBox(height: BangumiTimelineCard._footerGap),
          Row(
            children: [
              if (widget.showRating)
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _buildRating(context, tokens),
                  ),
                )
              else
                const Spacer(),
              if (widget.isWatching) ...[
                if (widget.showRating) const SizedBox(width: 8),
                Tooltip(
                  message: '正在追',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4.5,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: tokens.accentBorder.withValues(alpha: 0.7),
                        width: 0.8,
                      ),
                    ),
                    child: Icon(
                      Icons.bookmark_rounded,
                      size: 14.5,
                      color: tokens.accent,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCover(BuildContext context, KazumiThemeTokens tokens) {
    final imageUrl = widget.bangumiItem.images['large'] ?? '';
    final isDark = tokens.isDark;
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.compact ? 80 : 88,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(
              Radius.circular(BangumiTimelineCard._coverRadius),
            ),
            border: Border.all(
              color: tokens.hairline.withValues(alpha: isDark ? 0.35 : 0.55),
              width: 0.8,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) => Hero(
              tag: widget.bangumiItem.id,
              transitionOnUserGestures: true,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  imageUrl.isEmpty
                      ? ColoredBox(
                          color: tokens.surface2,
                          child: Center(
                            child: Icon(
                              Icons.movie_outlined,
                              color: tokens.textMuted,
                            ),
                          ),
                        )
                      : NetworkImgLayer(
                          src: imageUrl,
                          width: constraints.maxWidth,
                          height: constraints.maxHeight,
                          borderRadius: BorderRadius.zero,
                        ),
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: tokens.posterScrimGradient,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRating(BuildContext context, KazumiThemeTokens tokens) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelMedium?.copyWith(
      fontSize: BangumiTimelineCard._labelFontSize,
      height: BangumiTimelineCard._labelLineHeight,
    );
    if (widget.bangumiItem.ratingScore <= 0) {
      return Text(
        '暂无评分',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle?.copyWith(color: tokens.textMuted),
      );
    }
    final score = widget.bangumiItem.ratingScore.toStringAsFixed(1);
    return Semantics(
      label: '评分 $score',
      excludeSemantics: true,
      child: Container(
        padding: BangumiTimelineCard._ratingPadding,
        decoration: BoxDecoration(
          color: tokens.accentSoft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: tokens.accentBorder.withValues(alpha: 0.7),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.star_rounded,
              size: BangumiTimelineCard._ratingIconSize,
              color: tokens.accent,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                score,
                maxLines: 1,
                style: labelStyle?.copyWith(
                  color: tokens.accent,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
