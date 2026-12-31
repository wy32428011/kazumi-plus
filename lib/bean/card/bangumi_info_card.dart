import 'package:flutter/material.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:kazumi/bean/widget/collect_button.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/constants.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:skeletonizer/skeletonizer.dart';

/// 视频详情概览卡片 - 现代圆角柔和布局（适配 Animeko 风格令牌）
class BangumiInfoCardV extends StatefulWidget {
  const BangumiInfoCardV({
    super.key,
    required this.bangumiItem,
    required this.isLoading,
    required this.showRating,
  });

  final BangumiItem bangumiItem;
  final bool isLoading;
  final bool showRating;

  @override
  State<BangumiInfoCardV> createState() => _BangumiInfoCardVState();
}

class _BangumiInfoCardVState extends State<BangumiInfoCardV> {
  int touchedIndex = -1;

  Widget _buildVoteBarChart(KazumiThemeTokens tokens) {
    final isDark = tokens.isDark;
    return Flexible(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: tokens.hairline.withValues(alpha: isDark ? 0.38 : 0.65),
            width: 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '评分透视',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: AspectRatio(
                aspectRatio: 2,
                child: BarChart(
                  duration: const Duration(milliseconds: 100),
                  BarChartData(
                    borderData: FlBorderData(show: false),
                    gridData: const FlGridData(show: false),
                    barTouchData: BarTouchData(
                      touchCallback: (FlTouchEvent event, barTouchResponse) {
                        setState(() {
                          if (!event.isInterestedForInteractions ||
                              barTouchResponse == null ||
                              barTouchResponse.spot == null) {
                            touchedIndex = -1;
                            return;
                          }
                          touchedIndex =
                              barTouchResponse.spot!.touchedBarGroupIndex;
                        });
                      },
                      touchTooltipData: BarTouchTooltipData(
                        getTooltipColor: (_) => tokens.surface3,
                        tooltipBorder: BorderSide(
                          color: tokens.hairlineStrong.withValues(alpha: 0.6),
                          width: 0.8,
                        ),
                        getTooltipItem: (group, groupIndex, rod, rodIndex) {
                          final totalVotes = widget.bangumiItem.votes;
                          final percentage = totalVotes > 0
                              ? widget.bangumiItem.votesCount[groupIndex] /
                                    totalVotes *
                                    100
                              : 0.0;
                          return BarTooltipItem(
                            '${percentage.toStringAsFixed(2)}% (${widget.bangumiItem.votesCount[groupIndex]}人)',
                            TextStyle(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          );
                        },
                      ),
                    ),
                    barGroups: List<BarChartGroupData>.generate(
                      10,
                      (i) => BarChartGroupData(
                        x: i + 1,
                        barRods: [
                          BarChartRodData(
                            toY: i < widget.bangumiItem.votesCount.length
                                ? widget.bangumiItem.votesCount[i].toDouble()
                                : 0,
                            color: touchedIndex == i
                                ? tokens.accent
                                : tokens.accent.withValues(
                                    alpha: isDark ? 0.28 : 0.22,
                                  ),
                            width: 16,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(8),
                            ),
                          ),
                        ],
                      ),
                    ),
                    titlesData: FlTitlesData(
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 26,
                          getTitlesWidget: (value, meta) => SideTitleWidget(
                            meta: meta,
                            space: 8,
                            child: Text(
                              value.toInt().toString(),
                              style: TextStyle(
                                fontSize: 11,
                                color: tokens.textMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      topTitles: const AxisTitles(),
                      leftTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isDark = tokens.isDark;
    final labelStyle = TextStyle(
      fontSize: 12.5,
      color: tokens.textSecondary,
      fontWeight: FontWeight.w500,
    );
    final accentValueStyle = TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w800,
      color: tokens.accent,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Container(
      height: 300,
      constraints: const BoxConstraints(maxWidth: 950),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.bangumiItem.nameCn == ''
                ? widget.bangumiItem.name
                : widget.bangumiItem.nameCn,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.1,
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: 0.65,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: tokens.hairline.withValues(
                            alpha: isDark ? 0.38 : 0.65,
                          ),
                          width: 0.8,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: LayoutBuilder(
                        builder: (context, boxConstraints) {
                          final double maxWidth = boxConstraints.maxWidth;
                          final double maxHeight = boxConstraints.maxHeight;
                          return Hero(
                            transitionOnUserGestures: true,
                            flightShuttleBuilder:
                                NetworkImgLayer.heroFlightShuttleBuilder,
                            tag: widget.bangumiItem.id,
                            child: NetworkImgLayer(
                              src: widget.bangumiItem.images['large'] ?? '',
                              width: maxWidth,
                              height: maxHeight,
                              borderRadius: BorderRadius.zero,
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Flexible(
                  child: Skeletonizer(
                    enabled: widget.isLoading,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.topLeft,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('放送开始', style: labelStyle),
                                  const SizedBox(height: 2),
                                  Text(
                                    widget.bangumiItem.airDate == ''
                                        ? '2000-11-11'
                                        : widget.bangumiItem.airDate,
                                    style: accentValueStyle,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    widget.showRating
                                        ? '${widget.bangumiItem.votes} 人评分'
                                        : '*** 人评分',
                                    style: labelStyle,
                                  ),
                                  const SizedBox(height: 2),
                                  if (widget.isLoading)
                                    Text(
                                      '10.0 ********',
                                      style: accentValueStyle,
                                    ),
                                  if (!widget.isLoading)
                                    Row(
                                      children: [
                                        Text(
                                          widget.showRating
                                              ? '${widget.bangumiItem.ratingScore}'
                                              : '***',
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w800,
                                            color: tokens.accent,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        RatingBarIndicator(
                                          itemCount: 5,
                                          unratedColor: tokens.surface3,
                                          rating: widget.showRating
                                              ? widget.bangumiItem.ratingScore
                                                        .toDouble() /
                                                    2
                                              : 0,
                                          itemBuilder: (context, index) => Icon(
                                            Icons.star_rounded,
                                            color: tokens.accent,
                                          ),
                                          itemSize: 20.0,
                                        ),
                                      ],
                                    ),
                                  const SizedBox(height: 10),
                                  Text('Bangumi Ranked', style: labelStyle),
                                  const SizedBox(height: 2),
                                  Text(
                                    widget.showRating
                                        ? '#${widget.bangumiItem.rank}'
                                        : '***',
                                    style: accentValueStyle,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 128,
                          height: 40,
                          child: CollectButton.extend(
                            bangumiItem: widget.bangumiItem,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.showRating &&
                    MediaQuery.sizeOf(context).width >=
                        LayoutBreakpoint.compact['width']! &&
                    !widget.isLoading) ...[
                  const SizedBox(width: 12),
                  _buildVoteBarChart(tokens),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
