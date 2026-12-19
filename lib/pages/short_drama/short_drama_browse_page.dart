import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/short_drama/short_drama_ui_components.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

enum _ShortDramaSection {
  hongguoRank('红果热榜', Icons.local_fire_department_rounded),
  latest('最新全集', Icons.new_releases_rounded),
  library('追剧与历史', Icons.bookmarks_rounded);

  const _ShortDramaSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// 红果短剧频道大厅：精品竖屏剧场视觉，对接红果实时榜单、公开短剧全集流与本机追剧续播库。
class ShortDramaBrowsePage extends StatefulWidget {
  const ShortDramaBrowsePage({
    super.key,
    this.catalogService,
    this.sourceService,
  });

  final HongguoCatalogService? catalogService;
  final ShortDramaSourceService? sourceService;

  @override
  State<ShortDramaBrowsePage> createState() => _ShortDramaBrowsePageState();
}

class _ShortDramaBrowsePageState extends State<ShortDramaBrowsePage>
    with WidgetsBindingObserver {
  late final HongguoCatalogService _catalogService =
      widget.catalogService ?? inject<HongguoCatalogService>();
  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();

  _ShortDramaSection _section = _ShortDramaSection.hongguoRank;
  HongguoBoard _board = HongguoBoard.hotPlay;
  ShortDramaCategory _category = ShortDramaCategory.all;
  Timer? _foregroundRefreshTimer;
  bool _favSelectionMode = false;
  final Set<String> _selectedFavIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_catalogService.ensureBoardLoaded(_board));
    unawaited(_sourceService.ensureLatestLoaded(_category));
    _foregroundRefreshTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _maybeSilentRefresh(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _foregroundRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _maybeSilentRefresh();
    }
  }

  void _maybeSilentRefresh() {
    if (!mounted) return;
    switch (_section) {
      case _ShortDramaSection.hongguoRank:
        unawaited(_catalogService.refreshIfStale(_board));
      case _ShortDramaSection.latest:
        unawaited(_sourceService.refreshLatestIfStale(_category));
      case _ShortDramaSection.library:
        break;
    }
  }

  void _openDetail(ShortDramaItem item) {
    context.pushNamed('/short-drama/detail', arguments: item);
  }

  Future<void> _showCardMenu(ShortDramaItem item) async {
    final repo = _sourceService.repository;
    final isFav = repo.isFavorite(item.id);
    final hongguoUrl = item.hongguoWebUrl;
    final candidateTags = [
      for (final tag in item.tags)
        if (tag.trim().isNotEmpty && !tag.toLowerCase().contains('xpath'))
          tag.trim(),
    ].take(4).toList();

    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  sheetCtx,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            ListTile(
              leading: Icon(
                isFav
                    ? Icons.bookmark_remove_rounded
                    : Icons.bookmark_add_rounded,
              ),
              title: Text(isFav ? '取消追剧' : '加入追剧'),
              onTap: () => Navigator.of(sheetCtx).pop('toggle_fav'),
            ),
            if (hongguoUrl != null)
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('在浏览器打开红果官网'),
                onTap: () => Navigator.of(sheetCtx).pop('open_web'),
              ),
            if (candidateTags.isNotEmpty) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Text(
                  '不想看这类标签？点击屏蔽（仅作用于短剧频道）：',
                  style: Theme.of(sheetCtx).textTheme.bodySmall,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in candidateTags)
                      ActionChip(
                        avatar: Icon(
                          repo.isTagBlocked(tag)
                              ? Icons.restore_rounded
                              : Icons.visibility_off_outlined,
                          size: 15,
                        ),
                        label: Text(
                          repo.isTagBlocked(tag) ? '恢复「$tag」' : '屏蔽「$tag」',
                        ),
                        onPressed: () =>
                            Navigator.of(sheetCtx).pop('tag:$tag'),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'toggle_fav') {
      await repo.toggleFavorite(item);
      if (mounted) {
        KazumiDialog.showToast(
          message: repo.isFavorite(item.id) ? '已加入追剧：${item.title}' : '已取消追剧',
        );
      }
    } else if (choice == 'open_web' && hongguoUrl != null) {
      final uri = Uri.tryParse(hongguoUrl);
      if (uri != null) {
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {
          if (mounted) {
            KazumiDialog.showToast(message: '无法打开外部浏览器');
          }
        }
      }
    } else if (choice.startsWith('tag:')) {
      final tag = choice.substring(4);
      if (repo.isTagBlocked(tag)) {
        await repo.unblockTag(tag);
        if (mounted) KazumiDialog.showToast(message: '已恢复标签「$tag」');
      } else {
        await repo.blockTag(tag);
        if (mounted) KazumiDialog.showToast(message: '已屏蔽标签「$tag」');
      }
    }
  }

  Future<void> _showBlockedTagsSheet() async {
    final repo = _sourceService.repository;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => ListenableBuilder(
        listenable: repo,
        builder: (context, _) {
          final tags = repo.blockedTags;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '短剧标签屏蔽偏好 (${tags.length})',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (tags.isNotEmpty)
                        TextButton(
                          onPressed: () => unawaited(repo.clearBlockedTags()),
                          child: const Text('清空全部'),
                        ),
                    ],
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('暂停屏蔽过滤'),
                    subtitle: const Text('临时显示全部题材，不清空已屏蔽标签'),
                    value: repo.tagFilterPaused,
                    onChanged: (v) => unawaited(repo.setTagFilterPaused(v)),
                  ),
                  if (tags.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        '长按任意短剧海报即可快速屏蔽不感兴趣的标签。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final tag in tags)
                          InputChip(
                            label: Text(tag),
                            onDeleted: () => unawaited(repo.unblockTag(tag)),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('清空观看记录'),
        content: const Text('确定清空全部短剧续播与观看历史吗？此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _sourceService.repository.clearAllProgress();
      if (mounted) KazumiDialog.showToast(message: '已清空短剧观看记录');
    }
  }

  Future<void> _removeSelectedFavorites() async {
    if (_selectedFavIds.isEmpty) return;
    final count = _selectedFavIds.length;
    final ids = _selectedFavIds.toList(growable: false);
    await _sourceService.repository.removeFavorites(ids);
    if (!mounted) return;
    setState(() {
      _selectedFavIds.clear();
      _favSelectionMode = false;
    });
    KazumiDialog.showToast(message: '已移除 $count 部追剧');
  }

  Future<void> _refreshCurrent() async {
    switch (_section) {
      case _ShortDramaSection.hongguoRank:
        await _catalogService.refreshBoard(_board);
      case _ShortDramaSection.latest:
        await _sourceService.loadLatestFeed(_category);
      case _ShortDramaSection.library:
        break;
    }
  }

  bool get _isRefreshing => switch (_section) {
    _ShortDramaSection.hongguoRank => _catalogService.isLoading(_board),
    _ShortDramaSection.latest => _sourceService.isLoadingCategory(_category),
    _ShortDramaSection.library => false,
  };

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _catalogService,
        _sourceService,
        _sourceService.repository,
      ]),
      builder: (context, _) {
        return ColoredBox(
          color: tokens.canvas,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(context, tokens),
              if (_section == _ShortDramaSection.hongguoRank)
                _buildBoardBar(context, tokens)
              else if (_section == _ShortDramaSection.latest)
                _buildCategoryBar(context, tokens),
              Expanded(
                child: switch (_section) {
                  _ShortDramaSection.hongguoRank => _buildHongguoBody(
                    context,
                    tokens,
                  ),
                  _ShortDramaSection.latest => _buildLatestBody(
                    context,
                    tokens,
                  ),
                  _ShortDramaSection.library => _buildLibraryBody(
                    context,
                    tokens,
                  ),
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildToolbar(BuildContext context, KazumiThemeTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 620;
          final segmented = SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Container(
              padding: const EdgeInsets.all(3.5),
              decoration: BoxDecoration(
                color: tokens.surface1,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: tokens.hairline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final item in _ShortDramaSection.values)
                    _buildSubTab(context, tokens, item),
                ],
              ),
            ),
          );

          final actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _DramaToolbarPill(
                tokens: tokens,
                label: '搜索短剧',
                text: isCompact ? null : '搜索',
                icon: Icons.search_rounded,
                iconColor: tokens.textSecondary,
                onPressed: () => context.pushNamed('/short-drama/search'),
              ),
              if (_section != _ShortDramaSection.library) ...[
                const SizedBox(width: 6),
                _DramaToolbarPill(
                  tokens: tokens,
                  label: '刷新短剧内容',
                  text: '刷新',
                  icon: Icons.refresh_rounded,
                  iconColor: tokens.accent,
                  loading: _isRefreshing,
                  onPressed: _isRefreshing
                      ? null
                      : () => unawaited(_refreshCurrent()),
                ),
              ],
              const SizedBox(width: 6),
              _DramaToolbarPill(
                tokens: tokens,
                label: '短剧源管理',
                text: '短剧源管理',
                icon: Icons.tune_rounded,
                iconColor: tokens.textSecondary,
                onPressed: () => context.pushNamed('/short-drama/sources'),
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                segmented,
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: actions,
                  ),
                ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: segmented,
                ),
              ),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildSubTab(
    BuildContext context,
    KazumiThemeTokens tokens,
    _ShortDramaSection item,
  ) {
    final active = _section == item;
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: active ? tokens.accentSoft : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: active
                ? tokens.accent.withValues(alpha: 0.6)
                : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            setState(() => _section = item);
            if (item == _ShortDramaSection.latest) {
              unawaited(_sourceService.ensureLatestLoaded(_category));
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  item.icon,
                  size: 15,
                  color: active ? tokens.accent : tokens.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? tokens.accent : tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBoardBar(BuildContext context, KazumiThemeTokens tokens) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final b in HongguoBoard.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 999,
                child: ChoiceChip(
                  avatar: Icon(
                    b.name.startsWith('comic')
                        ? Icons.auto_awesome_rounded
                        : Icons.local_fire_department_rounded,
                    size: 14,
                    color: _board == b ? tokens.accent : tokens.textMuted,
                  ),
                  label: Text(b.label),
                  selected: _board == b,
                  showCheckmark: false,
                  shape: const StadiumBorder(),
                  backgroundColor: tokens.surface1,
                  selectedColor: tokens.accentSoft,
                  side: BorderSide(
                    color: _board == b
                        ? tokens.accent.withValues(alpha: 0.7)
                        : tokens.hairline,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: _board == b ? FontWeight.w700 : FontWeight.w500,
                    color: _board == b ? tokens.accent : tokens.textSecondary,
                  ),
                  onSelected: (_) {
                    setState(() => _board = b);
                    unawaited(_catalogService.ensureBoardLoaded(b));
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCategoryBar(BuildContext context, KazumiThemeTokens tokens) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final cat in ShortDramaCategory.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 999,
                child: ChoiceChip(
                  label: Text(cat.label),
                  selected: _category == cat,
                  showCheckmark: false,
                  shape: const StadiumBorder(),
                  backgroundColor: tokens.surface1,
                  selectedColor: tokens.accentSoft,
                  side: BorderSide(
                    color: _category == cat
                        ? tokens.accent.withValues(alpha: 0.7)
                        : tokens.hairline,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: _category == cat
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: _category == cat
                        ? tokens.accent
                        : tokens.textSecondary,
                  ),
                  onSelected: (_) {
                    setState(() => _category = cat);
                    unawaited(_sourceService.ensureLatestLoaded(cat));
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHongguoBody(BuildContext context, KazumiThemeTokens tokens) {
    final rawItems = _catalogService.itemsFor(_board);
    final repo = _sourceService.repository;
    final items = repo.isTagFilteringActive
        ? [
            for (final item in rawItems)
              if (repo.blockedTagReason(item.tags) == null) item,
          ]
        : rawItems;
    final hiddenCount = rawItems.length - items.length;
    final loading = _catalogService.isLoading(_board);
    final loadingMore = _catalogService.isLoadingMore(_board);
    final hasMore = _catalogService.hasMore(_board);
    final error = _catalogService.errorFor(_board);
    final fetchedLabel = formatShortDramaRelativeTime(
      _catalogService.fetchedAtFor(_board),
    );
    final recents = repo.recentProgress.take(8).toList(growable: false);
    final showPodium =
        items.length >= 3 &&
        items[0].rank == 1 &&
        items[1].rank == 2 &&
        items[2].rank == 3 &&
        hiddenCount == 0;
    final gridItems = showPodium ? items.sublist(3) : items;

    if (loading && rawItems.isEmpty) {
      return Center(child: CircularProgressIndicator(color: tokens.accent));
    }
    if (rawItems.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.local_fire_department_outlined,
        message: error ?? '红果实时榜单暂无数据，请重试或切换至「最新全集」查看公开短剧源更新。',
        onRetry: () => unawaited(_catalogService.refreshBoard(_board)),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.pixels >=
                notification.metrics.maxScrollExtent - 320 &&
            hasMore &&
            !loadingMore &&
            !loading) {
          unawaited(_catalogService.loadMore(_board));
        }
        return false;
      },
      child: RefreshIndicator(
        color: tokens.accent,
        onRefresh: () => _catalogService.refreshBoard(_board),
        child: CustomScrollView(
          key: PageStorageKey('short_drama_board_${_board.name}'),
          slivers: [
            if (recents.isNotEmpty)
              SliverToBoxAdapter(
                child: _buildRecentContinueStrip(context, tokens, recents),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _board.label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: tokens.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        [
                          '红果官方同步',
                          if (fetchedLabel.isNotEmpty) fetchedLabel,
                          if (hiddenCount > 0) '已过滤 $hiddenCount 部',
                          if (fetchedLabel.isEmpty) '长按海报可快捷屏蔽标签',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    if (repo.blockedTags.isNotEmpty)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => unawaited(_showBlockedTagsSheet()),
                        icon: Icon(
                          repo.tagFilterPaused
                              ? Icons.filter_alt_off_outlined
                              : Icons.filter_alt_outlined,
                          size: 14,
                        ),
                        label: Text(
                          repo.tagFilterPaused
                              ? '已暂停(${repo.blockedTags.length})'
                              : '过滤(${repo.blockedTags.length})',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (items.isEmpty && hiddenCount > 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: OutlinedButton.icon(
                      onPressed: () => unawaited(_showBlockedTagsSheet()),
                      icon: const Icon(Icons.filter_alt_off_outlined),
                      label: Text('当前榜单 $hiddenCount 部均命中屏蔽标签，点击管理'),
                    ),
                  ),
                ),
              )
            else ...[
              if (showPodium)
                SliverToBoxAdapter(
                  child: _buildTop3Podium(context, tokens, items.take(3).toList()),
                ),
              _buildPosterGridSliver(gridItems),
            ],
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                child: Center(
                  child: loadingMore
                      ? CircularProgressIndicator(color: tokens.accent)
                      : hasMore
                      ? OutlinedButton.icon(
                          onPressed: () =>
                              unawaited(_catalogService.loadMore(_board)),
                          icon: const Icon(Icons.expand_more_rounded),
                          label: const Text('加载更多红果热剧'),
                        )
                      : Text(
                          '已展示全部 ${_board.label} 剧目',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textMuted,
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

  Widget _buildRecentContinueStrip(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<ShortDramaWatchProgress> recents,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          child: Row(
            children: [
              Icon(
                Icons.play_circle_fill_rounded,
                size: 16,
                color: tokens.accent,
              ),
              const SizedBox(width: 6),
              Text(
                '继续追剧',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () =>
                    setState(() => _section = _ShortDramaSection.library),
                child: const Text('全部', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 82,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            itemCount: recents.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, idx) {
              final prog = recents[idx];
              return SizedBox(
                width: 220,
                child: TvFocusFrame(
                  radius: 14,
                  child: Material(
                    color: tokens.surface1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: tokens.hairline),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _openDetail(prog.item),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 42,
                                height: 56,
                                child: prog.item.coverUrl.isNotEmpty
                                    ? NetworkImgLayer(
                                        src: prog.item.coverUrl,
                                        width: 42,
                                        height: 56,
                                        borderRadius: BorderRadius.zero,
                                      )
                                    : ColoredBox(
                                        color: tokens.surface2,
                                        child: Icon(
                                          Icons.ondemand_video_rounded,
                                          size: 18,
                                          color: tokens.accent,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    prog.item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${prog.episodeTitle} · ${_formatSec(prog.positionSeconds)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: tokens.textSecondary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(999),
                                    child: LinearProgressIndicator(
                                      minHeight: 3,
                                      value: prog.durationMs > 0
                                          ? prog.ratio
                                          : null,
                                      backgroundColor: tokens.surface3,
                                      color: tokens.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTop3Podium(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<ShortDramaItem> top3,
  ) {
    final ordered = [top3[1], top3[0], top3[2]];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tokens.accentSoft.withValues(alpha: 0.45),
              tokens.surface1,
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: tokens.hairline),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final item in ordered)
              Expanded(
                flex: item.rank == 1 ? 12 : 10,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: item.rank == 1 ? 6 : 3,
                  ),
                  child: _PodiumCard(
                    item: item,
                    isChampion: item.rank == 1,
                    onTap: () => _openDetail(item),
                    onLongPress: () => unawaited(_showCardMenu(item)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildLatestBody(BuildContext context, KazumiThemeTokens tokens) {
    final rawItems = _sourceService.latestItemsFor(_category);
    final repo = _sourceService.repository;
    final items = repo.isTagFilteringActive
        ? [
            for (final item in rawItems)
              if (repo.blockedTagReason(item.tags) == null) item,
          ]
        : rawItems;
    final hiddenCount = rawItems.length - items.length;
    final loading = _sourceService.isLoadingCategory(_category);
    final loadingMore = _sourceService.isLoadingMoreLatest(_category);
    final hasMore = _sourceService.latestHasMore(_category);
    final fetchedLabel = formatShortDramaRelativeTime(
      _sourceService.latestFetchedAt(_category),
    );

    if (loading && rawItems.isEmpty) {
      return Center(child: CircularProgressIndicator(color: tokens.accent));
    }
    if (rawItems.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.ondemand_video_rounded,
        message:
            _sourceService.latestError ?? '当前分类暂未获取到短剧更新，请重试或在源管理中检查启用的短剧源。',
        onRetry: () => unawaited(_sourceService.loadLatestFeed(_category)),
      );
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.pixels >=
                notification.metrics.maxScrollExtent - 320 &&
            hasMore &&
            !loadingMore &&
            !loading) {
          unawaited(_sourceService.loadMoreLatest(_category));
        }
        return false;
      },
      child: RefreshIndicator(
        color: tokens.accent,
        onRefresh: () => _sourceService.loadLatestFeed(_category),
        child: CustomScrollView(
          key: PageStorageKey('short_drama_latest_${_category.name}'),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.healthy.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _category.label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: tokens.healthy,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        [
                          '共 ${items.length} 部',
                          if (fetchedLabel.isNotEmpty) fetchedLabel,
                          if (hiddenCount > 0) '已过滤 $hiddenCount 部',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    if (items.length > 2)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _sourceService.shuffleLatest(_category),
                        icon: const Icon(Icons.shuffle_rounded, size: 14),
                        label: const Text('换一批', style: TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ),
            ),
            _buildPosterGridSliver(items),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                child: Center(
                  child: loadingMore
                      ? CircularProgressIndicator(color: tokens.accent)
                      : hasMore
                      ? OutlinedButton.icon(
                          onPressed: () =>
                              unawaited(_sourceService.loadMoreLatest(_category)),
                          icon: const Icon(Icons.expand_more_rounded),
                          label: const Text('加载更多更新'),
                        )
                      : Text(
                          '已展示当前全部最新短剧',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textMuted,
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

  Widget _buildLibraryBody(BuildContext context, KazumiThemeTokens tokens) {
    final repo = _sourceService.repository;
    final favs = repo.favoriteItems;
    final recents = repo.recentProgress;

    if (favs.isEmpty && recents.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.bookmarks_outlined,
        message: '还没有追剧或观看记录，快去红果热榜挑一部短剧开追吧！',
        onRetry: () => setState(() => _section = _ShortDramaSection.hongguoRank),
        retryLabel: '去逛红果热榜',
      );
    }

    return CustomScrollView(
      slivers: [
        if (recents.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.play_circle_fill_rounded,
                    size: 17,
                    color: tokens.accent,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '继续追剧 (${recents.length})',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 30),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => unawaited(_confirmClearHistory()),
                    icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                    label: const Text('清空历史', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            sliver: SliverList.separated(
              itemCount: recents.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final prog = recents[idx];
                return TvFocusFrame(
                  radius: 14,
                  child: Material(
                    color: tokens.surface1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: tokens.hairline),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 48,
                          height: 64,
                          child: prog.item.coverUrl.isNotEmpty
                              ? NetworkImgLayer(
                                  src: prog.item.coverUrl,
                                  width: 48,
                                  height: 64,
                                  borderRadius: BorderRadius.zero,
                                )
                              : ColoredBox(
                                  color: tokens.surface2,
                                  child: Icon(
                                    Icons.ondemand_video_rounded,
                                    color: tokens.accent,
                                  ),
                                ),
                        ),
                      ),
                      title: Text(
                        prog.item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.accentSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                prog.episodeTitle,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.accent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '观看至 ${_formatSec(prog.positionSeconds)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      trailing: IconButton(
                        tooltip: '移除记录',
                        onPressed: () =>
                            unawaited(repo.removeProgress(prog.dramaId)),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                      onTap: () => _openDetail(prog.item),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (favs.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.bookmark_rounded,
                    size: 17,
                    color: tokens.accent,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _favSelectionMode
                          ? '已选 ${_selectedFavIds.length} / ${favs.length}'
                          : '我的追剧 (${favs.length})',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (_favSelectionMode) ...[
                    TextButton(
                      onPressed: () => setState(() {
                        if (_selectedFavIds.length == favs.length) {
                          _selectedFavIds.clear();
                        } else {
                          _selectedFavIds
                            ..clear()
                            ..addAll([for (final f in favs) f.id]);
                        }
                      }),
                      child: Text(
                        _selectedFavIds.length == favs.length ? '全不选' : '全选',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: _selectedFavIds.isEmpty
                          ? null
                          : () => unawaited(_removeSelectedFavorites()),
                      child: const Text('移除', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        _selectedFavIds.clear();
                        _favSelectionMode = false;
                      }),
                      child: const Text('取消', style: TextStyle(fontSize: 12)),
                    ),
                  ] else
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => setState(() {
                        _favSelectionMode = true;
                        _selectedFavIds.clear();
                      }),
                      icon: const Icon(Icons.checklist_rounded, size: 16),
                      label: const Text('管理', style: TextStyle(fontSize: 12)),
                    ),
                ],
              ),
            ),
          ),
          _buildPosterGridSliver(
            favs,
            selectionMode: _favSelectionMode,
          ),
        ],
      ],
    );
  }

  SliverPadding _buildPosterGridSliver(
    List<ShortDramaItem> items, {
    bool selectionMode = false,
  }) {
    final isTv = PlatformEnvironmentService.isTelevision;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final cols = (width / 156).floor().clamp(2, 6);
          const crossSpacing = 12.0;
          final cardWidth = (width - (cols - 1) * crossSpacing) / cols;
          // 严格 3:4 竖版电影感海报 + 底部标题与副标题固定安全区
          final posterHeight = cardWidth * 4 / 3;
          final mainExtent = posterHeight + (isTv ? 56.0 : 50.0);

          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisExtent: mainExtent,
              crossAxisSpacing: crossSpacing,
              mainAxisSpacing: 14,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = items[index];
              final isFav = _sourceService.repository.isFavorite(item.id);
              final isSelected = _selectedFavIds.contains(item.id);
              return _ShortDramaPosterCard(
                item: item,
                isFavorite: isFav,
                selectionMode: selectionMode,
                selected: isSelected,
                onTap: () {
                  if (selectionMode) {
                    setState(() {
                      if (!_selectedFavIds.add(item.id)) {
                        _selectedFavIds.remove(item.id);
                      }
                    });
                  } else {
                    _openDetail(item);
                  }
                },
                onLongPress: selectionMode
                    ? null
                    : () => unawaited(_showCardMenu(item)),
                onToggleFavorite: () async {
                  await _sourceService.repository.toggleFavorite(item);
                  if (!context.mounted) return;
                  KazumiDialog.showToast(
                    message: _sourceService.repository.isFavorite(item.id)
                        ? '已加入追剧：${item.title}'
                        : '已取消追剧',
                  );
                },
              );
            }, childCount: items.length),
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required IconData icon,
    required String message,
    required VoidCallback onRetry,
    String retryLabel = '重试',
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.hairline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 26, color: tokens.accent),
              ),
              const SizedBox(height: 12),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(retryLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _formatSec(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _DramaToolbarPill extends StatelessWidget {
  const _DramaToolbarPill({
    required this.tokens,
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.onPressed,
    this.text,
    this.loading = false,
  });

  final KazumiThemeTokens tokens;
  final String label;
  final String? text;
  final IconData icon;
  final Color iconColor;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return TvAction(
      label: label,
      radius: 999,
      onPressed: onPressed,
      child: Material(
        color: tokens.surface1,
        shape: StadiumBorder(side: BorderSide(color: tokens.hairline)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          canRequestFocus: !PlatformEnvironmentService.isTelevision,
          onTap: onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: text == null ? 9 : 11,
              vertical: 6.5,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                    ),
                  )
                else
                  Icon(icon, size: 15, color: iconColor),
                if (text != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    text!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PodiumCard extends StatelessWidget {
  const _PodiumCard({
    required this.item,
    required this.isChampion,
    required this.onTap,
    required this.onLongPress,
  });

  final ShortDramaItem item;
  final bool isChampion;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final rank = item.rank ?? 1;
    final medalColors = switch (rank) {
      1 => const [Color(0xFFF6D377), Color(0xFFD89B3C)],
      2 => const [Color(0xFFE5E7EB), Color(0xFF9CA3AF)],
      _ => const [Color(0xFFE3A873), Color(0xFFB46934)],
    };
    return TvAction(
      label: 'TOP $rank ${item.title}',
      radius: 14,
      onPressed: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: Container(
                decoration: BoxDecoration(
                  color: tokens.surface2,
                  borderRadius: BorderRadius.circular(isChampion ? 14 : 12),
                  border: Border.all(
                    color: medalColors.first.withValues(
                      alpha: isChampion ? 0.9 : 0.65,
                    ),
                    width: isChampion ? 1.8 : 1.1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (item.coverUrl.isNotEmpty)
                      LayoutBuilder(
                        builder: (context, constraints) => NetworkImgLayer(
                          src: item.coverUrl,
                          width: constraints.maxWidth,
                          height: constraints.maxHeight,
                          borderRadius: BorderRadius.zero,
                        ),
                      )
                    else
                      Icon(Icons.theaters_rounded, color: tokens.accent),
                    const Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.5, 1.0],
                            colors: [Color(0x00000000), Color(0xD9080A0F)],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: medalColors),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          'TOP $rank',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF110E08),
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    if (item.heatText.isNotEmpty)
                      Positioned(
                        left: 6,
                        right: 6,
                        bottom: 5,
                        child: Text(
                          item.heatText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: isChampion ? 12.5 : 11.5,
                fontWeight: FontWeight.w800,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortDramaPosterCard extends StatefulWidget {
  const _ShortDramaPosterCard({
    required this.item,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.onLongPress,
    this.selectionMode = false,
    this.selected = false,
  });

  final ShortDramaItem item;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;
  final VoidCallback? onLongPress;
  final bool selectionMode;
  final bool selected;

  @override
  State<_ShortDramaPosterCard> createState() => _ShortDramaPosterCardState();
}

class _ShortDramaPosterCardState extends State<_ShortDramaPosterCard> {
  bool _hovered = false;

  static BoxDecoration _rankBadgeDecoration(
    KazumiThemeTokens tokens,
    int rank,
  ) {
    if (rank == 1) {
      return BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFF6D377), Color(0xFFD89B3C)],
        ),
        borderRadius: BorderRadius.circular(7),
      );
    }
    if (rank == 2) {
      return BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE5E7EB), Color(0xFF9CA3AF)],
        ),
        borderRadius: BorderRadius.circular(7),
      );
    }
    if (rank == 3) {
      return BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE3A873), Color(0xFFB46934)],
        ),
        borderRadius: BorderRadius.circular(7),
      );
    }
    return BoxDecoration(
      color: const Color(0xCC0D1017),
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: tokens.hairline),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final item = widget.item;
    final episodeBadge = item.episodeCount != null && item.episodeCount! > 0
        ? '全 ${item.episodeCount} 集'
        : '';
    final bottomOverlayText = item.heatText.isNotEmpty
        ? item.heatText
        : episodeBadge;
    final subMeta = item.tags.isNotEmpty
        ? item.tags.take(2).join(' · ')
        : (episodeBadge.isNotEmpty && item.heatText.isNotEmpty
              ? episodeBadge
              : item.originLabel);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvAction(
        label: item.title,
        radius: 14,
        onPressed: widget.onTap,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            canRequestFocus: !PlatformEnvironmentService.isTelevision,
            borderRadius: BorderRadius.circular(14),
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    decoration: BoxDecoration(
                      color: tokens.surface1,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _hovered
                            ? tokens.accent.withValues(alpha: 0.65)
                            : tokens.hairline,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (item.coverUrl.isNotEmpty)
                          LayoutBuilder(
                            builder: (context, constraints) => NetworkImgLayer(
                              src: item.coverUrl,
                              width: constraints.maxWidth,
                              height: constraints.maxHeight,
                              borderRadius: BorderRadius.zero,
                            ),
                          )
                        else
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [tokens.surface3, tokens.surface1],
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                Icons.theaters_rounded,
                                size: 34,
                                color: tokens.accent.withValues(alpha: 0.78),
                              ),
                            ),
                          ),
                        const Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.52, 1.0],
                                colors: [Color(0x00000000), Color(0xD4080A0F)],
                              ),
                            ),
                          ),
                        ),
                        if (item.rank != null)
                          Positioned(
                            top: 7,
                            left: 7,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: _rankBadgeDecoration(
                                tokens,
                                item.rank!,
                              ),
                              child: Text(
                                'TOP ${item.rank}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.3,
                                  color: item.rank! <= 3
                                      ? const Color(0xFF110E08)
                                      : Colors.white,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (widget.selectionMode)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: widget.selected
                                    ? tokens.accent
                                    : const Color(0x9E080A0F),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 1.5,
                                ),
                              ),
                              child: widget.selected
                                  ? const Icon(
                                      Icons.check_rounded,
                                      size: 15,
                                      color: Colors.white,
                                    )
                                  : null,
                            ),
                          )
                        else if (!PlatformEnvironmentService.isTelevision)
                          Positioned(
                            top: 5,
                            right: 5,
                            child: Material(
                              color: const Color(0x9E080A0F),
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: widget.onToggleFavorite,
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Icon(
                                    widget.isFavorite
                                        ? Icons.bookmark_rounded
                                        : Icons.bookmark_border_rounded,
                                    size: 15,
                                    color: widget.isFavorite
                                        ? tokens.accent
                                        : Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (bottomOverlayText.isNotEmpty)
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: 7,
                            child: Row(
                              children: [
                                if (item.heatText.isNotEmpty) ...[
                                  Icon(
                                    Icons.local_fire_department_rounded,
                                    size: 12.5,
                                    color: tokens.accent,
                                  ),
                                  const SizedBox(width: 3),
                                ],
                                Expanded(
                                  child: Text(
                                    bottomOverlayText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subMeta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
