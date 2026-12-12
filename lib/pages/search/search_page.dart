import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/pages/search/search_controller.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/constants.dart';
import 'package:kazumi/utils/date_time.dart';
import 'package:kazumi/utils/search_parser.dart';

part 'search_filter_sheet.dart';
part 'search_widgets.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.controller, this.inputTag = ''});

  final SearchPageController controller;
  final String inputTag;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  // Preserve the input subtree when the header moves in or out of the scroll view.
  final _searchHeaderKey = GlobalKey();
  String? _submittedQuery;
  bool _managingHistory = false;

  SearchPageController get _controller => widget.controller;
  bool get _hasSearched => _submittedQuery != null;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadMoreOnScroll);
    _controller.loadSearchHistories();
    if (widget.inputTag.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _applyFilters(
          SearchFilterState(tags: [Uri.decodeComponent(widget.inputTag)]),
        );
      });
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _writeInput(String value) {
    _input.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  Future<void> _submit(String value) async {
    final filters = SearchParser(value).toFilterState();
    final query = SearchParser.fromFilterState(filters);
    _inputFocus.unfocus();
    _writeInput(query);
    setState(() => _submittedQuery = query);
    final request = _controller.searchBangumi(query, type: 'init');
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await request;
  }

  Future<void> _applyFilters(SearchFilterState filters) =>
      _submit(SearchParser.fromFilterState(filters));

  void _loadMoreOnScroll() {
    if (!_scroll.hasClients || _scroll.position.extentAfter > 360) return;
    _loadMore();
  }

  void _loadMore() {
    final query = _submittedQuery;
    if (query != null) _controller.searchBangumi(query);
  }

  Future<void> _showFilters() async {
    _inputFocus.unfocus();
    final result = await showAdaptiveBottomSheet<_SearchFilterResult>(
      context: context,
      maxHeightFactor: 0.9,
      builder: (_) => _SearchFilterSheet(
        initialState: SearchParser(_input.text).toFilterState(),
        initialNotShowWatched: _controller.notShowWatchedBangumis,
        initialNotShowAbandoned: _controller.notShowAbandonedBangumis,
      ),
    );
    if (!mounted || result == null) return;
    await _controller.setNotShowWatchedBangumis(result.notShowWatched);
    await _controller.setNotShowAbandonedBangumis(result.notShowAbandoned);
    if (!mounted) return;
    await _applyFilters(result.filterState);
  }

  Future<void> _imageSearch() async {
    _inputFocus.unfocus();
    final result = await context.pushNamed('/search/image');
    if (!mounted || result is! String || result.isEmpty) return;
    await _submit(result);
  }

  void _clearSearch() {
    _inputFocus.unfocus();
    _writeInput('');
    setState(() {
      _submittedQuery = null;
      _managingHistory = false;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _searchField() {
    if (PlatformEnvironmentService.isTelevision) {
      return TvSearchBox(
        controller: _input,
        hint: '搜索动漫名称',
        autofocus: true,
        onSubmitted: _submit,
      );
    }
    final tokens = KazumiThemeTokens.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _input,
      builder: (context, value, child) => SearchBar(
        controller: _input,
        focusNode: _inputFocus,
        hintText: '搜索番剧名称、标签或季度…',
        textInputAction: TextInputAction.search,
        constraints: const BoxConstraints(minHeight: 56),
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(tokens.surface1),
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.focused)
                ? tokens.accent.withValues(alpha: 0.72)
                : tokens.hairline,
            width: states.contains(WidgetState.focused) ? 1.4 : 1.0,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10),
        ),
        leading: IconButton(
          tooltip: '搜索',
          onPressed: () => _submit(_input.text),
          icon: Icon(Icons.search_rounded, color: tokens.accent),
        ),
        trailing: [
          if (value.text.isNotEmpty || _hasSearched)
            IconButton(
              tooltip: '清空搜索',
              onPressed: _clearSearch,
              icon: Icon(Icons.close_rounded, color: tokens.textSecondary),
            ),
          IconButton(
            tooltip: '以图搜番',
            onPressed: _imageSearch,
            icon: Icon(Icons.image_search_rounded, color: tokens.accent),
          ),
        ],
        onSubmitted: _submit,
      ),
    );
  }

  Widget _header() => Padding(
    key: _searchHeaderKey,
    padding: EdgeInsets.only(top: _hasSearched ? 8 : 18, bottom: 16),
    child: _searchField(),
  );

  Widget _discovery() {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final twoCols = constraints.maxWidth >= 520;
            final filterCard = _buildDiscoveryActionCard(
              tokens,
              icon: Icons.tune_rounded,
              title: '按条件筛选',
              subtitle: '组合题材、放送季度与评分',
              onTap: _showFilters,
            );
            final imageCard = _buildDiscoveryActionCard(
              tokens,
              icon: Icons.image_search_rounded,
              title: '以图搜番',
              subtitle: '用动画正片截图定位番名与集数',
              onTap: _imageSearch,
            );
            if (twoCols) {
              return Row(
                children: [
                  Expanded(child: filterCard),
                  const SizedBox(width: 12),
                  Expanded(child: imageCard),
                ],
              );
            }
            return Column(
              children: [
                filterCard,
                const SizedBox(height: 10),
                imageCard,
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        // 热门题材胶囊流
        Row(
          children: [
            Container(
              width: 3,
              height: 15,
              decoration: BoxDecoration(
                color: tokens.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '热门题材探索',
              style: theme.textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in defaultAnimeTags.take(10))
              TvFocusFrame(
                radius: 20,
                child: ActionChip(
                  shape: const StadiumBorder(),
                  backgroundColor: tokens.surface1,
                  side: BorderSide(color: tokens.hairline),
                  label: Text(
                    tag,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onPressed: () => _applyFilters(
                    SearchFilterState(tags: [tag]),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 26),
        Observer(
          builder: (_) {
            final histories = _controller.searchHistories.toList();
            if (histories.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 3,
                      height: 15,
                      decoration: BoxDecoration(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '最近搜索',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (_managingHistory)
                      TextButton(
                        onPressed: () async {
                          await _controller.clearSearchHistory();
                          if (mounted) {
                            setState(() => _managingHistory = false);
                          }
                        },
                        child: const Text('清空'),
                      ),
                    TextButton(
                      onPressed: () => setState(
                        () => _managingHistory = !_managingHistory,
                      ),
                      child: Text(_managingHistory ? '完成' : '管理'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final history in histories.take(12))
                      _managingHistory
                          ? InputChip(
                              shape: const StadiumBorder(),
                              backgroundColor: tokens.surface2,
                              side: BorderSide(color: tokens.hairline),
                              label: Text(
                                _readableQuery(history.keyword),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 12.5,
                                ),
                              ),
                              deleteIconColor: tokens.danger,
                              deleteButtonTooltipMessage: '删除这条搜索记录',
                              onDeleted: () =>
                                  _controller.deleteSearchHistory(history),
                              onPressed: () => _submit(history.keyword),
                            )
                          : TvFocusFrame(
                              radius: 20,
                              child: ActionChip(
                                shape: const StadiumBorder(),
                                backgroundColor: tokens.surface1,
                                side: BorderSide(color: tokens.hairline),
                                avatar: Icon(
                                  Icons.history_rounded,
                                  size: 15,
                                  color: tokens.textMuted,
                                ),
                                label: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 220,
                                  ),
                                  child: Text(
                                    _readableQuery(history.keyword),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: tokens.textSecondary,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ),
                                onPressed: () => _submit(history.keyword),
                              ),
                            ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildDiscoveryActionCard(
    KazumiThemeTokens tokens, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return TvFocusFrame(
      radius: 16,
      child: Material(
        color: tokens.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 20, color: tokens.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _resultSlivers(double width) {
    final allItems = _controller.bangumiList.toList();
    final watched = _controller.notShowWatchedBangumis
        ? _controller.loadWatchedBangumiIds()
        : <int>{};
    final abandoned = _controller.notShowAbandonedBangumis
        ? _controller.loadAbandonedBangumiIds()
        : <int>{};
    final items = allItems
        .where(
          (item) => !watched.contains(item.id) && !abandoned.contains(item.id),
        )
        .toList();
    final busy = _controller.isLoading;
    final failed = _controller.isTimeOut;
    final submitted = SearchParser(_submittedQuery!).toFilterState();
    final summary = _filterSummary(submitted);

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '搜索结果',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!submitted.isIdSearch)
                    _SearchSortMenu(
                      value: submitted.sort,
                      onChanged: (sort) =>
                          _applyFilters(submitted.copyWith(sort: sort)),
                    ),
                  IconButton(
                    tooltip: '筛选番剧',
                    onPressed: _showFilters,
                    icon: Badge(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      isLabelVisible:
                          submitted.hasAdvancedFilters ||
                          _controller.notShowWatchedBangumis ||
                          _controller.notShowAbandonedBangumis,
                      smallSize: 6,
                      child: const Icon(Icons.tune_rounded),
                    ),
                  ),
                ],
              ),
              Text(
                busy
                    ? '正在搜索…'
                    : '${items.length} 部番剧${items.length < allItems.length ? ' · 隐藏 ${allItems.length - items.length} 部' : ''}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (summary.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      if (busy && allItems.isEmpty)
        const SliverToBoxAdapter(child: _SearchLoadingState())
      else if (allItems.isEmpty)
        const SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: Icons.search_off_rounded,
            title: '没有找到番剧',
          ),
        )
      else if (items.isEmpty)
        SliverToBoxAdapter(
          child: GeneralEmptyState(
            icon: Icons.filter_alt_off_rounded,
            title: '这些番剧被筛选隐藏了',
            actions: [
              StateActionButton.tonal(
                onPressed: () async {
                  await _controller.setNotShowWatchedBangumis(false);
                  await _controller.setNotShowAbandonedBangumis(false);
                },
                icon: Icons.visibility_outlined,
                text: '显示全部',
              ),
            ],
          ),
        )
      else
        _SearchResultGrid(
          items: items,
          width: width,
          showRating: GStorage.getSetting(SettingsKeys.showRating),
        ),
      if (allItems.isNotEmpty || !failed)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: busy
                  ? (allItems.isEmpty
                        ? const SizedBox.shrink()
                        : const LoadingIndicator(size: 32))
                  : _controller.hasMoreSearchResults
                  ? TextButton.icon(
                      onPressed: _loadMore,
                      icon: const Icon(Icons.expand_more_rounded),
                      label: const Text('加载更多'),
                    )
                  : Text(
                      '已经看到全部结果',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: const SysAppBar(
        backgroundColor: Colors.transparent,
        title: Text('番剧搜索'),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontal = constraints.maxWidth >= 700 ? 32.0 : 20.0;
            final width = math.min(
              _hasSearched ? 1120.0 : 760.0,
              constraints.maxWidth - horizontal * 2,
            );
            final inset = (constraints.maxWidth - width) / 2;
            final pinSearch =
                _hasSearched &&
                constraints.maxHeight >= 420 &&
                MediaQuery.textScalerOf(context).scale(16) <= 24;
            Widget scrollView(List<Widget> slivers) => CustomScrollView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, 24),
                  sliver: SliverMainAxisGroup(slivers: slivers),
                ),
              ],
            );
            return Column(
              children: [
                if (pinSearch)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: _header(),
                  ),
                Expanded(
                  child: _hasSearched
                      ? Observer(
                          builder: (_) => scrollView([
                            if (!pinSearch)
                              SliverToBoxAdapter(child: _header()),
                            ..._resultSlivers(width),
                          ]),
                        )
                      : scrollView([
                          SliverToBoxAdapter(child: _header()),
                          SliverToBoxAdapter(child: _discovery()),
                        ]),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
