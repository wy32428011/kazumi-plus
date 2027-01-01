import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 视频海报卡片 - 现代圆角柔和流媒体布局（适配 Animeko 风格令牌）
class BangumiCardV extends StatefulWidget {
  const BangumiCardV({
    super.key,
    required this.bangumiItem,
    this.canTap = true,
    this.enableHero = true,
  });

  final BangumiItem bangumiItem;
  final bool canTap;
  final bool enableHero;

  @override
  State<BangumiCardV> createState() => _BangumiCardVState();
}

class _BangumiCardVState extends State<BangumiCardV> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final item = widget.bangumiItem;
    final displayTitle = item.nameCn.isEmpty ? item.name : item.nameCn;
    final hasScore = item.ratingScore > 0;
    final hasRank = item.rank > 0 && item.rank <= 500;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isDark = tokens.isDark;

    return TvAction(
      key: ValueKey('anime-${item.id}'),
      label: displayTitle,
      radius: 18,
      onPressed: widget.canTap
          ? () => context.pushNamed('/info/', arguments: item)
          : null,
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
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: _hovered
                  ? tokens.accentBorder
                  : tokens.hairline.withValues(alpha: isDark ? 0.16 : 0.30),
              width: _hovered ? 1.0 : 0.8,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              canRequestFocus: !PlatformEnvironmentService.isTelevision,
              onTap: () {
                if (!widget.canTap) {
                  KazumiDialog.showToast(message: '编辑模式');
                  return;
                }
                context.pushNamed('/info/', arguments: item);
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(
                    aspectRatio: 0.68,
                    child: LayoutBuilder(
                      builder: (context, boxConstraints) {
                        final double maxWidth = boxConstraints.maxWidth;
                        final double maxHeight = boxConstraints.maxHeight;
                        final poster = NetworkImgLayer(
                          src: item.images['large'] ?? '',
                          width: maxWidth,
                          height: maxHeight,
                          borderRadius: BorderRadius.zero,
                        );
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            widget.enableHero
                                ? Hero(
                                    transitionOnUserGestures: true,
                                    flightShuttleBuilder:
                                        NetworkImgLayer.heroFlightShuttleBuilder,
                                    tag: item.id,
                                    child: poster,
                                  )
                                : poster,
                            IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: tokens.posterScrimGradient,
                                ),
                              ),
                            ),
                            if (hasScore)
                              Positioned(
                                top: 8,
                                right: 8,
                                child: IgnorePointer(
                                  child: ExcludeSemantics(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7.5,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xC7101218),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: tokens.accent.withValues(
                                            alpha: 0.45,
                                          ),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.star_rounded,
                                            size: 11.5,
                                            color: tokens.accent,
                                          ),
                                          const SizedBox(width: 2.5),
                                          Text(
                                            item.ratingScore.toStringAsFixed(1),
                                            style: const TextStyle(
                                              color: Color(0xFFF6F7F9),
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              height: 1.1,
                                              fontFeatures: [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (hasRank)
                              Positioned(
                                left: 8,
                                bottom: 7,
                                child: IgnorePointer(
                                  child: ExcludeSemantics(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6.5,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xBF101218),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: const Color(0x2EFFFFFF),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        'TOP ${item.rank}',
                                        style: TextStyle(
                                          color: tokens.accent,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.3,
                                          height: 1.1,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  BangumiContent(bangumiItem: item),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BangumiContent extends StatelessWidget {
  const BangumiContent({super.key, required this.bangumiItem});

  final BangumiItem bangumiItem;

  @override
  Widget build(BuildContext context) {
    final ts = MediaQuery.textScalerOf(context);
    final tokens = KazumiThemeTokens.of(context);
    final title = bangumiItem.nameCn.isNotEmpty
        ? bangumiItem.nameCn
        : bangumiItem.name;

    return Expanded(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tight = constraints.maxHeight < 30;
          final verticalPad = tight ? 3.0 : 6.0;
          final innerHeight = (constraints.maxHeight - verticalPad * 2).clamp(
            1.0,
            double.infinity,
          );
          final style = DefaultTextStyle.of(context).style.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.15,
            height: 1.25,
          );
          final textScaler = ts.clamp(maxScaleFactor: 1.1);
          final painter = TextPainter(
            text: TextSpan(text: title, style: style),
            textDirection: Directionality.of(context),
            textScaler: textScaler,
          );
          final lines = (innerHeight / painter.preferredLineHeight)
              .floor()
              .clamp(1, 2);
          painter.dispose();
          return Padding(
            padding: EdgeInsets.fromLTRB(9, verticalPad, 9, verticalPad),
            child: Text(
              title,
              textAlign: TextAlign.start,
              style: style,
              textScaler: textScaler,
              maxLines: lines,
              overflow: TextOverflow.ellipsis,
            ),
          );
        },
      ),
    );
  }
}
