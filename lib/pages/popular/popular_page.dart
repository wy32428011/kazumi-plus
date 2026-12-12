import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:kazumi/bean/card/bangumi_card.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/pages/popular/popular_controller.dart';
import 'package:kazumi/pages/popular/popular_filter_sheet.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/constants.dart';

class PopularPage extends StatefulWidget {
  const PopularPage({super.key, required this.controller});

  final PopularController controller;

  @override
  State<PopularPage> createState() => _PopularPageState();
}

class _PopularPageState extends State<PopularPage> {
  late final ScrollController scrollController;
  PopularController get popularController => widget.controller;

  @override
  void initState() {
    super.initState();
    scrollController = ScrollController(
      initialScrollOffset: popularController.scrollOffset,
    );
    scrollController.addListener(scrollListener);
    if (popularController.trendList.isEmpty) {
      popularController.queryBangumiByTrend();
    }
  }

  @override
  void dispose() {
    scrollController.removeListener(scrollListener);
    scrollController.dispose();
    super.dispose();
  }

  void scrollListener() {
    popularController.scrollOffset = scrollController.offset;
    if (scrollController.position.pixels >=
            scrollController.position.maxScrollExtent - 200 &&
        !popularController.isLoadingMore) {
      KazumiLogger().i(
        'PopularPageController: Fetching next recommendation batch',
      );
      if (popularController.isFiltered) {
        popularController.queryFilteredBangumi();
      } else {
        popularController.queryBangumiByTrend();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;
    final horizontalPad = isTv ? 24.0 : 12.0;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: CustomScrollView(
        scrollCacheExtent: isTv ? const ScrollCacheExtent.pixels(700) : null,
        controller: scrollController,
        slivers: [
          buildSliverAppBar(tokens),
          SliverToBoxAdapter(child: _buildFilterBar(tokens)),
          SliverToBoxAdapter(
            child: Observer(
              builder: (_) => AnimatedOpacity(
                opacity: popularController.isLoadingMore ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 260),
                child: popularController.isLoadingMore
                    ? LinearProgressIndicator(
                        minHeight: 2,
                        backgroundColor: Colors.transparent,
                        color: tokens.accent,
                      )
                    : const SizedBox(height: 2),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(horizontalPad, 6, horizontalPad, 28),
            sliver: Observer(
              builder: (_) {
                if (popularController.isTimeOut) {
                  return SliverToBoxAdapter(
                    child: SizedBox(
                      height: 400,
                      child: BangumiMirrorErrorWidget(
                        onRetry: () {
                          if (!popularController.isFiltered) {
                            popularController.queryBangumiByTrend();
                          } else {
                            popularController.queryFilteredBangumi();
                          }
                        },
                        onSettingsReturned: () {
                          if (mounted) {
                            setState(() {});
                          }
                        },
                      ),
                    ),
                  );
                }
                return contentGrid(
                  tokens,
                  popularController.isFiltered
                      ? popularController.bangumiList
                      : popularController.trendList,
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: isTv
          ? null
          : FloatingActionButton.small(
              tooltip: '回到顶部',
              backgroundColor: tokens.surface2,
              foregroundColor: tokens.accent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: tokens.hairline),
              ),
              onPressed: () => scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut,
              ),
              child: const Icon(Icons.arrow_upward_rounded),
            ),
    );
  }

  Widget contentGrid(
    KazumiThemeTokens tokens,
    List<BangumiItem> bangumiList,
  ) {
    if (bangumiList.isEmpty &&
        popularController.isFiltered &&
        !popularController.isLoadingMore) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: GeneralEmptyState(
            icon: Icons.movie_filter_outlined,
            title: '没有找到符合条件的动漫',
            actions: [
              TextButton(
                onPressed: _resetFilters,
                child: const Text('重置筛选条件'),
              ),
            ],
          ),
        ),
      );
    }

    final isTv = PlatformEnvironmentService.isTelevision;
    final textScale = MediaQuery.textScalerOf(context);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final int crossCount;
        if (isTv) {
          crossCount = (width / 176).floor().clamp(3, 6);
        } else if (width < 340 || textScale.scale(14) > 22) {
          crossCount = 2;
        } else if (width <= LayoutBreakpoint.compact['width']!) {
          crossCount = 3;
        } else if (width <= LayoutBreakpoint.medium['width']!) {
          crossCount = (width / 160).floor().clamp(4, 5);
        } else {
          crossCount = (width / 172).floor().clamp(5, 7);
        }

        final spacing = isTv ? 18.0 : StyleString.cardSpace;
        final cardWidth = (width - (crossCount - 1) * spacing) / crossCount;
        final mainExtent =
            cardWidth / 0.65 + textScale.scale(isTv ? 40.0 : 34.0);
        final showSkeleton = bangumiList.isEmpty;
        final count = showSkeleton ? crossCount * 3 : bangumiList.length;

        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            mainAxisSpacing: isTv ? 20 : StyleString.cardSpace + 2,
            crossAxisSpacing: spacing,
            crossAxisCount: crossCount,
            mainAxisExtent: mainExtent,
          ),
          delegate: SliverChildBuilderDelegate(
            (BuildContext context, int index) {
              if (showSkeleton) {
                return _PopularPosterSkeleton(tokens: tokens);
              }
              return BangumiCardV(bangumiItem: bangumiList[index]);
            },
            childCount: count,
          ),
        );
      },
    );
  }

  Widget buildSliverAppBar(KazumiThemeTokens tokens) {
    final theme = Theme.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;
    return SliverAppBar(
      pinned: true,
      stretch: true,
      expandedHeight: isTv ? 86 : 96,
      toolbarHeight: kToolbarHeight,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 0,
      centerTitle: false,
      backgroundColor: tokens.canvas,
      actions: buildActions(tokens),
      title: null,
      flexibleSpace: SafeArea(
        child: dtb.DragToMoveArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxExtent =
                  (isTv ? 86.0 : 96.0) - MediaQuery.of(context).padding.top;
              final denom = (maxExtent - kToolbarHeight).clamp(1.0, 200.0);
              final t =
                  (1 -
                  ((constraints.maxHeight - kToolbarHeight) / denom).clamp(
                    0.0,
                    1.0,
                  ));
              final fontSize = lerpDouble(24, 19, t)!;
              return Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: isTv ? 24 : 16,
                    top: 6,
                    bottom: 6,
                    right: 132,
                  ),
                  child: SizedBox(
                    height: 44,
                    child: Observer(
                      builder: (_) {
                        final String title = _appBarTitle;
                        if (isTv) {
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 4,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: tokens.accent,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          );
                        }
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: _showFilterSheet,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 4,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 3.5,
                                  height: fontSize * 0.85,
                                  decoration: BoxDecoration(
                                    color: tokens.accent,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Flexible(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          color: tokens.textPrimary,
                                          fontWeight: FontWeight.w800,
                                          fontSize: fontSize,
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: popularController.isFiltered
                                        ? tokens.accentSoft
                                        : tokens.surface2,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.expand_more_rounded,
                                    size: 16,
                                    color: popularController.isFiltered
                                        ? tokens.accent
                                        : tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  String get _appBarTitle {
    if (!popularController.isFiltered) return '热门番组';
    final parts = <String>[];
    if (popularController.currentTag.isNotEmpty) {
      parts.add(popularController.currentTag);
    }
    if (popularController.currentYear.isNotEmpty) {
      parts.add(popularController.currentYear);
    }
    if (popularController.currentSort != 'heat') {
      parts.add(animeSortOptions[popularController.currentSort] ?? '');
    }
    return parts.isEmpty ? '热门番组' : parts.join(' · ');
  }

  Widget _buildFilterBar(KazumiThemeTokens tokens) {
    final isTv = PlatformEnvironmentService.isTelevision;
    return Container(
      decoration: BoxDecoration(
        color: tokens.canvas,
        border: Border(bottom: BorderSide(color: tokens.hairline)),
      ),
      padding: EdgeInsets.fromLTRB(isTv ? 24 : 16, 2, isTv ? 24 : 16, 12),
      child: Observer(
        builder: (_) {
          if (isTv) {
            return Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TvSelect<String>(
                  label: '题材',
                  value: popularController.currentTag,
                  options: [
                    ('', '全部题材'),
                    for (final tag in defaultAnimeTags) (tag, tag),
                  ],
                  onChanged: _selectTag,
                ),
                TvSelect<String>(
                  label: '年份',
                  value: popularController.currentYear,
                  options: [
                    ('', '全部年份'),
                    for (final year in animeYearOptions) (year, year),
                  ],
                  onChanged: _selectYear,
                ),
                TvSelect<String>(
                  label: '排序',
                  value: popularController.currentSort,
                  options: [
                    for (final entry in animeSortOptions.entries)
                      (entry.key, entry.value),
                  ],
                  onChanged: _selectSort,
                ),
                if (popularController.isFiltered)
                  TvFocusFrame(
                    radius: 20,
                    child: OutlinedButton.icon(
                      onPressed: _resetFilters,
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      label: const Text('重置筛选'),
                    ),
                  ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 第一行：分段排序胶囊 + 年份胶囊下拉 + 重置入口
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: tokens.surface1,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: tokens.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final entry in animeSortOptions.entries)
                            _buildSortSegment(
                              tokens,
                              keyName: entry.key,
                              label: entry.value,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    PopupMenuButton<String>(
                      tooltip: '选择年份',
                      initialValue: popularController.currentYear,
                      onSelected: _selectYear,
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: '',
                          child: Row(
                            children: [
                              const Expanded(child: Text('全部年份')),
                              if (popularController.currentYear.isEmpty)
                                Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: tokens.accent,
                                ),
                            ],
                          ),
                        ),
                        for (final year in animeYearOptions)
                          PopupMenuItem(
                            value: year,
                            child: Row(
                              children: [
                                Expanded(child: Text(year)),
                                if (popularController.currentYear == year)
                                  Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: tokens.accent,
                                  ),
                              ],
                            ),
                          ),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: ShapeDecoration(
                          color: popularController.currentYear.isNotEmpty
                              ? tokens.accentSoft
                              : tokens.surface1,
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: popularController.currentYear.isNotEmpty
                                  ? tokens.accent.withValues(alpha: 0.65)
                                  : tokens.hairline,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.calendar_today_rounded,
                              size: 13.5,
                              color: popularController.currentYear.isNotEmpty
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              popularController.currentYear.isEmpty
                                  ? '全部年份'
                                  : popularController.currentYear,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: popularController.currentYear.isNotEmpty
                                    ? tokens.accent
                                    : tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.expand_more_rounded,
                              size: 15,
                              color: tokens.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (popularController.isFiltered) ...[
                      const SizedBox(width: 8),
                      Material(
                        color: tokens.surface2,
                        shape: StadiumBorder(
                          side: BorderSide(color: tokens.hairline),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _resetFilters,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.restart_alt_rounded,
                                  size: 14,
                                  color: tokens.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '重置',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 9),
              // 第二行：高频动漫题材胶囊流
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildTagPill(tokens, tag: '', label: '全部题材'),
                    for (final tag in defaultAnimeTags)
                      _buildTagPill(tokens, tag: tag, label: tag),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSortSegment(
    KazumiThemeTokens tokens, {
    required String keyName,
    required String label,
  }) {
    final active = popularController.currentSort == keyName;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => _selectSort(keyName),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
          decoration: BoxDecoration(
            color: active ? tokens.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: active
                  ? tokens.accent.withValues(alpha: 0.55)
                  : Colors.transparent,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? tokens.accent : tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTagPill(
    KazumiThemeTokens tokens, {
    required String tag,
    required String label,
  }) {
    final active = popularController.currentTag == tag;
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: ChoiceChip(
        label: Text(label),
        selected: active,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        shape: const StadiumBorder(),
        backgroundColor: tokens.surface1,
        selectedColor: tokens.accentSoft,
        side: BorderSide(
          color: active
              ? tokens.accent.withValues(alpha: 0.65)
              : tokens.hairline,
        ),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
          color: active ? tokens.accent : tokens.textSecondary,
        ),
        onSelected: (_) => _selectTag(tag),
      ),
    );
  }

  List<Widget> buildActions(KazumiThemeTokens tokens) {
    return <Widget>[
      Observer(
        builder: (_) => IconButton(
          tooltip: '筛选动漫',
          onPressed: _showFilterSheet,
          icon: Badge(
            backgroundColor: tokens.accent,
            isLabelVisible: popularController.isFiltered,
            child: Icon(
              Icons.tune_rounded,
              color: popularController.isFiltered
                  ? tokens.accent
                  : tokens.textPrimary,
            ),
          ),
        ),
      ),
      if (PlatformEnvironmentService.isTelevision ||
          MediaQuery.of(context).orientation == Orientation.portrait)
        IconButton(
          tooltip: '搜索',
          onPressed: () => context.pushNamed('/search/'),
          icon: Icon(Icons.search_rounded, color: tokens.textPrimary),
        ),
      IconButton(
        tooltip: '历史记录',
        onPressed: () => context.pushNamed('/settings/history/'),
        icon: Icon(Icons.history_rounded, color: tokens.textPrimary),
      ),
      const SizedBox(width: 6),
    ];
  }

  Future<void> _showFilterSheet() async {
    final result = await showAdaptiveBottomSheet<AnimeFilterResult>(
      context: context,
      maxHeightFactor: 0.85,
      builder: (_) => AnimeFilterSheet(
        initialTag: popularController.currentTag,
        initialYear: popularController.currentYear,
        initialSort: popularController.currentSort,
      ),
    );
    if (!mounted || result == null) return;
    popularController.setCurrentTag(result.tag);
    popularController.setCurrentYear(result.year);
    popularController.setCurrentSort(result.sort);
    await _applyCurrentFilters();
  }

  Future<void> _selectTag(String selected) async {
    if (!mounted || selected == popularController.currentTag) return;
    popularController.setCurrentTag(selected);
    await _applyCurrentFilters();
  }

  Future<void> _selectYear(String selected) async {
    if (!mounted || selected == popularController.currentYear) return;
    popularController.setCurrentYear(selected);
    await _applyCurrentFilters();
  }

  Future<void> _selectSort(String selected) async {
    if (!mounted || selected == popularController.currentSort) return;
    popularController.setCurrentSort(selected);
    await _applyCurrentFilters();
  }

  Future<void> _resetFilters() async {
    if (!mounted) return;
    popularController.resetFilters();
    if (scrollController.hasClients) {
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _applyCurrentFilters() async {
    if (scrollController.hasClients) {
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    if (!popularController.isFiltered) {
      popularController.clearBangumiList();
      if (popularController.trendList.isEmpty) {
        await popularController.queryBangumiByTrend();
      }
    } else {
      await popularController.queryFilteredBangumi(type: 'init');
    }
  }
}

class _PopularPosterSkeleton extends StatelessWidget {
  const _PopularPosterSkeleton({required this.tokens});

  final KazumiThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tokens.surface2, tokens.surface1],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: tokens.hairline),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 12,
          decoration: BoxDecoration(
            color: tokens.surface2,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
        const SizedBox(height: 5),
        FractionallySizedBox(
          widthFactor: 0.58,
          alignment: Alignment.centerLeft,
          child: Container(
            height: 10,
            decoration: BoxDecoration(
              color: tokens.surface2.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ),
      ],
    );
  }
}
