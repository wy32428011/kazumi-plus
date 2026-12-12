import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 视频海报卡片 - 垂直电影级流媒体布局（支持桌面悬停、TV 锐利焦点环与右上角评分胶囊）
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

    return TvAction(
      key: ValueKey('anime-${item.id}'),
      label: displayTitle,
      radius: 14,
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
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered ? tokens.accentBorder : tokens.hairline,
              width: 1,
            ),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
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
                    aspectRatio: 0.65,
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
                                top: 7,
                                right: 7,
                                child: IgnorePointer(
                                  child: ExcludeSemantics(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xD90A0D14),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: const Color(0x66E5B45B),
                                          width: 1,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.star_rounded,
                                            size: 11,
                                            color: KazumiThemeTokens.tungstenGold,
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
                                left: 7,
                                bottom: 6,
                                child: IgnorePointer(
                                  child: ExcludeSemantics(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xBF0A0D14),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: const Color(0x3DFFFFFF),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        'TOP ${item.rank}',
                                        style: const TextStyle(
                                          color: Color(0xFFE5B45B),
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
          final verticalPad = tight ? 2.0 : 5.0;
          final innerHeight = (constraints.maxHeight - verticalPad * 2).clamp(
            1.0,
            double.infinity,
          );
          final style = DefaultTextStyle.of(context).style.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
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
            padding: EdgeInsets.fromLTRB(7, verticalPad, 7, verticalPad),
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
