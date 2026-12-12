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
    final items = _catalogService.itemsFor(_board);
    final loading = _catalogService.isLoading(_board);
    final loadingMore = _catalogService.isLoadingMore(_board);
    final hasMore = _catalogService.hasMore(_board);
    final error = _catalogService.errorFor(_board);

    if (loading && items.isEmpty) {
      return Center(child: CircularProgressIndicator(color: tokens.accent));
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
        color: tokens.accent,
        onRefresh: () => _catalogService.refreshBoard(_board),
        child: CustomScrollView(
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
                        '红果官方实时同步 · 点击自动从公开全集源匹配正片',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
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
      return Center(child: CircularProgressIndicator(color: tokens.accent));
    }
    if (items.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.ondemand_video_rounded,
        message:
            _sourceService.latestError ?? '当前分类暂未获取到短剧更新，请重试或在源管理中检查启用的短剧源。',
        onRetry: () => unawaited(_sourceService.loadLatestFeed(_category)),
      );
    }

    return RefreshIndicator(
      color: tokens.accent,
      onRefresh: () => _sourceService.loadLatestFeed(_category),
      child: CustomScrollView(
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
                      '公开短剧全集流 · 共 ${items.length} 部最新更新',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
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
              child: Row(
                children: [
                  Icon(
                    Icons.play_circle_fill_rounded,
                    size: 17,
                    color: tokens.accent,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '继续追剧 (${recents.length})',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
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
                  Text(
                    '我的追剧 (${favs.length})',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
          _buildPosterGridSliver(favs),
        ],
      ],
    );
  }

  SliverPadding _buildPosterGridSliver(List<ShortDramaItem> items) {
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

class _ShortDramaPosterCard extends StatefulWidget {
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
                        if (!PlatformEnvironmentService.isTelevision)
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
