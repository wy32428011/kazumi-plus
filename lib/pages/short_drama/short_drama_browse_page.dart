import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum _ShortDramaSection {
  hongguoRank('红果热榜', Icons.local_fire_department_rounded),
  latest('最新全集', Icons.new_releases_rounded),
  library('追剧与历史', Icons.bookmarks_rounded);

  const _ShortDramaSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// 红果短剧频道大厅：对接红果实时榜单、公开短剧分钟级最新全集流与本机追剧续播库。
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

class _ShortDramaBrowsePageState extends State<ShortDramaBrowsePage> {
  late final HongguoCatalogService _catalogService =
      widget.catalogService ?? inject<HongguoCatalogService>();
  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();

  _ShortDramaSection _section = _ShortDramaSection.hongguoRank;
  HongguoBoard _board = HongguoBoard.hotPlay;
  ShortDramaCategory _category = ShortDramaCategory.all;

  @override
  void initState() {
    super.initState();
    unawaited(_catalogService.ensureBoardLoaded(_board));
    unawaited(_sourceService.ensureLatestLoaded(_category));
  }

  void _openDetail(ShortDramaItem item) {
    context.pushNamed('/short-drama/detail', arguments: item);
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
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: tokens.surface2,
              borderRadius: BorderRadius.circular(10),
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
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_section != _ShortDramaSection.library) ...[
                TvAction(
                  label: '刷新短剧内容',
                  radius: 8,
                  onPressed: _isRefreshing
                      ? null
                      : () => unawaited(_refreshCurrent()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isRefreshing)
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: tokens.accent,
                            ),
                          )
                        else
                          Icon(
                            Icons.refresh_rounded,
                            size: 16,
                            color: tokens.accent,
                          ),
                        const SizedBox(width: 5),
                        Text(
                          '刷新',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              TvAction(
                label: '短剧源管理',
                radius: 8,
                onPressed: () => context.pushNamed('/short-drama/sources'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        size: 16,
                        color: tokens.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '短剧源管理',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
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
      radius: 7,
      child: Material(
        color: active ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            setState(() => _section = item);
            if (item == _ShortDramaSection.latest) {
              unawaited(_sourceService.ensureLatestLoaded(_category));
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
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
                    fontSize: 13,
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
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final b in HongguoBoard.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 8,
                child: ChoiceChip(
                  label: Text(b.label),
                  selected: _board == b,
                  showCheckmark: false,
                  backgroundColor: tokens.surface1,
                  selectedColor: tokens.accentSoft,
                  side: BorderSide(
                    color: _board == b
                        ? tokens.accent.withValues(alpha: 0.65)
                        : tokens.hairline,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: _board == b
                        ? FontWeight.w700
                        : FontWeight.w500,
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
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final cat in ShortDramaCategory.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 8,
                child: ChoiceChip(
                  label: Text(cat.label),
                  selected: _category == cat,
                  showCheckmark: false,
                  backgroundColor: tokens.surface1,
                  selectedColor: tokens.accentSoft,
                  side: BorderSide(
                    color: _category == cat
                        ? tokens.accent.withValues(alpha: 0.65)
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
    final items = _catalogService.itemsFor(_board);
    final loading = _catalogService.isLoading(_board);
    final loadingMore = _catalogService.isLoadingMore(_board);
    final hasMore = _catalogService.hasMore(_board);
    final error = _catalogService.errorFor(_board);

    if (loading && items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty) {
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
        onRefresh: () => _catalogService.refreshBoard(_board),
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '红果官方实时更新 · ${_board.label}（点击进入自动从公开全集源匹配可播正片）',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ),
            _buildPosterGridSliver(items),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                child: Center(
                  child: loadingMore
                      ? const CircularProgressIndicator()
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

  Widget _buildLatestBody(BuildContext context, KazumiThemeTokens tokens) {
    final items = _sourceService.latestItemsFor(_category);
    final loading = _sourceService.isLoadingCategory(_category);

    if (loading && items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.ondemand_video_rounded,
        message: _sourceService.latestError ?? '当前分类暂未获取到短剧更新，请重试或在源管理中检查启用的短剧源。',
        onRetry: () => unawaited(_sourceService.loadLatestFeed(_category)),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _sourceService.loadLatestFeed(_category),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                '公开无加密短剧全集流 · ${_category.label}（共 ${items.length} 部最新更新）',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ),
          _buildPosterGridSliver(items),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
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
              child: Text(
                '继续追剧 (${recents.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            sliver: SliverList.separated(
              itemCount: recents.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, idx) {
                final prog = recents[idx];
                return Material(
                  color: tokens.surface1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: tokens.hairline),
                  ),
                  child: ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 44,
                        height: 60,
                        child: prog.item.coverUrl.isNotEmpty
                            ? NetworkImgLayer(
                                src: prog.item.coverUrl,
                                width: 44,
                                height: 60,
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
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      '看到 ${prog.episodeTitle} · ${_formatSec(prog.positionSeconds)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textSecondary,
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
                );
              },
            ),
          ),
        ],
        if (favs.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Text(
                '我的追剧 (${favs.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          _buildPosterGridSliver(favs),
        ],
      ],
    );
  }

  SliverPadding _buildPosterGridSliver(List<ShortDramaItem> items) {
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final cols = (width / 154).floor().clamp(2, 6);
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              childAspectRatio: 0.56,
              crossAxisSpacing: 12,
              mainAxisSpacing: 14,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = items[index];
              final isFav = _sourceService.repository.isFavorite(item.id);
              return _ShortDramaPosterCard(
                item: item,
                isFavorite: isFav,
                onTap: () => _openDetail(item),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: tokens.textMuted),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(retryLabel),
            ),
          ],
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

class _ShortDramaPosterCard extends StatelessWidget {
  const _ShortDramaPosterCard({
    required this.item,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final ShortDramaItem item;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final meta = item.heatText.isNotEmpty
        ? item.heatText
        : item.episodeCount != null && item.episodeCount! > 0
        ? '全 ${item.episodeCount} 集'
        : item.tags.isNotEmpty
        ? item.tags.first
        : item.originLabel;

    return TvAction(
      label: item.title,
      radius: 10,
      onPressed: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          canRequestFocus: !PlatformEnvironmentService.isTelevision,
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: tokens.surface1,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: tokens.hairline),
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
                        Center(
                          child: Icon(
                            Icons.ondemand_video_rounded,
                            size: 32,
                            color: tokens.accent,
                          ),
                        ),
                      if (item.rank != null)
                        Positioned(
                          top: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: item.rank! <= 3
                                  ? tokens.accent
                                  : Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'TOP ${item.rank}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: item.rank! <= 3
                                    ? Colors.black
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.55),
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: onToggleFavorite,
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: Icon(
                                isFavorite
                                    ? Icons.bookmark_rounded
                                    : Icons.bookmark_border_rounded,
                                size: 15,
                                color: isFavorite ? tokens.accent : Colors.white,
                              ),
                            ),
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
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
