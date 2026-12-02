import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum _SportsLiveSection {
  events('赛事大厅', Icons.scoreboard_rounded),
  channels('体育频道', Icons.live_tv_rounded),
  favorites('我的收藏', Icons.star_rounded);

  const _SportsLiveSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// 体育赛事直播频道大厅：聚合实时比分赛程、全球单场信号流与全品类体育台。
class SportsLiveBrowsePage extends StatefulWidget {
  const SportsLiveBrowsePage({
    super.key,
    this.sourceService,
    this.scheduleService,
  });

  final SportsLiveSourceService? sourceService;
  final SportsLiveScheduleService? scheduleService;

  @override
  State<SportsLiveBrowsePage> createState() => _SportsLiveBrowsePageState();
}

class _SportsLiveBrowsePageState extends State<SportsLiveBrowsePage> {
  late final SportsLiveSourceService _sourceService =
      widget.sourceService ?? inject<SportsLiveSourceService>();
  late final SportsLiveScheduleService _scheduleService =
      widget.scheduleService ?? inject<SportsLiveScheduleService>();

  _SportsLiveSection _section = _SportsLiveSection.events;
  SportCategory _category = SportCategory.all;
  SportsRegionTag? _regionFilter;
  SportsMatchStatus? _matchStatusFilter;

  @override
  void initState() {
    super.initState();
    unawaited(_sourceService.ensureReady());
    unawaited(_scheduleService.ensureLoaded());
  }

  void _openChannel(
    SportsLiveChannelEntry entry,
    List<SportsLiveChannelEntry> list, {
    SportsMatchItem? matchContext,
  }) {
    final channels = [for (final item in list) item.channel];
    if (!channels.any((c) => c.id == entry.channel.id)) {
      channels.insert(0, entry.channel);
    }
    context.pushNamed(
      '/sports-live/play',
      arguments: SportsLivePlaybackArgs(
        channelId: entry.channel.id,
        channels: channels,
        matchContext: matchContext,
      ),
    );
  }

  void _openMatch(SportsMatchItem match) {
    final candidates = _sourceService.matchChannelsForEvent(match);
    if (candidates.isEmpty) {
      KazumiDialog.showToast(message: '当前暂无可用体育直播信号，请先刷新源池或在源管理开启订阅');
      return;
    }
    if (candidates.length == 1) {
      _openChannel(candidates.first, candidates, matchContext: match);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) {
        final tokens = KazumiThemeTokens.of(sheetCtx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${match.leagueName} · ${match.displayTitle}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '已为您匹配 ${candidates.length} 个关联信号（按单场流与常用转播台排序）',
                  style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final entry = candidates[idx];
                      return ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: tokens.hairline),
                        ),
                        tileColor: tokens.surface1,
                        leading: Icon(
                          entry.isEventStream
                              ? Icons.bolt_rounded
                              : Icons.live_tv_rounded,
                          color: tokens.accent,
                        ),
                        title: Text(
                          entry.channel.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${entry.region.label} · ${entry.roleTag} · ${entry.channel.lines.length} 条线路',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.play_arrow_rounded),
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          _openChannel(
                            entry,
                            candidates,
                            matchContext: match,
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _refreshCurrent() async {
    await Future.wait([
      _sourceService.refreshAll(force: true),
      _scheduleService.refreshAll(),
    ]);
  }

  bool get _isRefreshing =>
      _sourceService.loading || _scheduleService.loading;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final listenables = <Listenable>[
      _sourceService,
      _sourceService.repository,
      if (_sourceService.epgService != null) _sourceService.epgService!,
      _scheduleService,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        return ColoredBox(
          color: tokens.canvas,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(context, tokens),
              _buildCategoryBar(context, tokens),
              Expanded(
                child: switch (_section) {
                  _SportsLiveSection.events => _buildEventsBody(
                    context,
                    tokens,
                  ),
                  _SportsLiveSection.channels => _buildChannelsBody(
                    context,
                    tokens,
                  ),
                  _SportsLiveSection.favorites => _buildFavoritesBody(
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
                for (final item in _SportsLiveSection.values)
                  _buildSubTab(context, tokens, item),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvAction(
                label: '刷新赛事直播',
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
              TvAction(
                label: '赛事源管理',
                radius: 8,
                onPressed: () => context.pushNamed('/sports-live/sources'),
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
                        '赛事源管理',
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
    _SportsLiveSection item,
  ) {
    final active = _section == item;
    return TvFocusFrame(
      radius: 7,
      child: Material(
        color: active ? tokens.accentSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(7),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _section = item),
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

  Widget _buildCategoryBar(BuildContext context, KazumiThemeTokens tokens) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final cat in SportCategory.values)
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
                  onSelected: (_) => setState(() => _category = cat),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEventsBody(BuildContext context, KazumiThemeTokens tokens) {
    final matches = _scheduleService.filterMatches(
      category: _category,
      status: _matchStatusFilter,
    );
    final eventStreams = _sourceService.filterEntries(
      category: _category,
      onlyEventStreams: true,
    );
    final channels = _sourceService.filterEntries(category: _category);

    if (_sourceService.loading &&
        _scheduleService.loading &&
        matches.isEmpty &&
        channels.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (matches.isEmpty && eventStreams.isEmpty && channels.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.sports_soccer_outlined,
        message: _sourceService.lastError != null
            ? '赛事源加载失败：${_sourceService.lastError}'
            : '当前分类暂无体育赛程或直播源，请点击刷新或在赛事源管理中检查订阅。',
        onRetry: () => unawaited(_refreshCurrent()),
      );
    }

    return RefreshIndicator(
      onRefresh: _refreshCurrent,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Text(
                    '实时赛程 ${matches.length} 场 · 单场信号 ${eventStreams.length} 路 · 体育频道 ${channels.length} 个',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final st in <SportsMatchStatus?>[
                        null,
                        SportsMatchStatus.live,
                        SportsMatchStatus.upcoming,
                      ])
                        ChoiceChip(
                          label: Text(st?.label ?? '全部赛程'),
                          selected: _matchStatusFilter == st,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) =>
                              setState(() => _matchStatusFilter = st),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (matches.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '焦点赛程与实时比分（点击自动匹配信号开播）',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.crossAxisExtent;
                  final cols = w >= 1120 ? 3 : w >= 680 ? 2 : 1;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisExtent: 108,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 10,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) => _MatchScoreCard(
                        match: matches[idx],
                        onTap: () => _openMatch(matches[idx]),
                      ),
                      childCount: matches.length,
                    ),
                  );
                },
              ),
            ),
          ],
          if (eventStreams.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '全球单场实时直播信号 (${eventStreams.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            _buildChannelGridSliver(context, tokens, eventStreams),
          ] else if (channels.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  '常用体育转播频道 (${channels.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            _buildChannelGridSliver(context, tokens, channels),
          ],
        ],
      ),
    );
  }

  Widget _buildChannelsBody(BuildContext context, KazumiThemeTokens tokens) {
    final filtered = _sourceService.filterEntries(
      category: _category,
      region: _regionFilter,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final r in <SportsRegionTag?>[
                  null,
                  SportsRegionTag.domestic,
                  SportsRegionTag.hkTw,
                  SportsRegionTag.international,
                  SportsRegionTag.liveEvent,
                  SportsRegionTag.custom,
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(r?.label ?? '全部地区'),
                      selected: _regionFilter == r,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _regionFilter = r),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _sourceService.loading && filtered.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : filtered.isEmpty
              ? _buildEmptyState(
                  context,
                  tokens,
                  icon: Icons.live_tv_outlined,
                  message: '当前筛选下暂无体育直播频道，请切换地区/项目或刷新源池。',
                  onRetry: () {
                    if (_regionFilter != null ||
                        _category != SportCategory.all) {
                      setState(() {
                        _regionFilter = null;
                        _category = SportCategory.all;
                      });
                    } else {
                      unawaited(_sourceService.refreshAll(force: true));
                    }
                  },
                )
              : RefreshIndicator(
                  onRefresh: () => _sourceService.refreshAll(force: true),
                  child: CustomScrollView(
                    slivers: [
                      _buildChannelGridSliver(context, tokens, filtered),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildFavoritesBody(BuildContext context, KazumiThemeTokens tokens) {
    final favs = _sourceService.filterEntries(
      category: _category,
      favoritesOnly: true,
    );
    final recents = [
      for (final id in _sourceService.repository.recentChannelIds)
        if (_sourceService.entryById(id) != null &&
            (_category == SportCategory.all ||
                _sourceService.entryById(id)!.category == _category))
          _sourceService.entryById(id)!,
    ];

    if (favs.isEmpty && recents.isEmpty) {
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.star_outline_rounded,
        message: '还没有收藏的体育频道或观看记录。点击频道右上角星标即可收藏。',
        onRetry: () => setState(() => _section = _SportsLiveSection.channels),
        retryLabel: '去逛体育频道',
      );
    }

    return CustomScrollView(
      slivers: [
        if (favs.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Text(
                '已收藏体育频道 (${favs.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          _buildChannelGridSliver(context, tokens, favs),
        ],
        if (recents.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Text(
                '最近观看 (${recents.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          _buildChannelGridSliver(context, tokens, recents),
        ],
      ],
    );
  }

  SliverPadding _buildChannelGridSliver(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<SportsLiveChannelEntry> list,
  ) {
    final isTv = PlatformEnvironmentService.isTelevision;
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final crossAxisCount = width >= 1120
              ? 3
              : width >= 680
              ? 2
              : 1;
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisExtent: isTv ? 116 : 102,
              crossAxisSpacing: 12,
              mainAxisSpacing: 10,
            ),
            delegate: SliverChildBuilderDelegate((context, index) {
              final item = list[index];
              final prog = _sourceService.epgService?.currentProgram(
                item.channel,
              );
              final isFav = _sourceService.repository.isFavorite(
                item.channel.id,
              );
              return _SportsChannelCard(
                entry: item,
                currentProgram: prog?.title,
                isFavorite: isFav,
                onTap: () => _openChannel(item, list),
                onToggleFavorite: () async {
                  await _sourceService.repository.toggleFavorite(
                    item.channel.id,
                  );
                  if (!context.mounted) return;
                  KazumiDialog.showToast(
                    message:
                        _sourceService.repository.isFavorite(item.channel.id)
                        ? '已收藏 ${item.channel.name}'
                        : '已取消收藏 ${item.channel.name}',
                  );
                },
              );
            }, childCount: list.length),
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
}

class _MatchScoreCard extends StatelessWidget {
  const _MatchScoreCard({required this.match, required this.onTap});

  final SportsMatchItem match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isLive = match.status == SportsMatchStatus.live;
    final timeStr = match.startTime != null
        ? '${match.startTime!.month}/${match.startTime!.day} ${match.startTime!.hour.toString().padLeft(2, '0')}:${match.startTime!.minute.toString().padLeft(2, '0')}'
        : '';

    return TvAction(
      label: '${match.leagueName} ${match.displayTitle}',
      radius: 10,
      onPressed: onTap,
      child: Material(
        color: tokens.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: isLive
                ? tokens.accent.withValues(alpha: 0.7)
                : tokens.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          canRequestFocus: !PlatformEnvironmentService.isTelevision,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isLive ? tokens.accent : tokens.surface2,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        match.status.label,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: isLive ? Colors.black : tokens.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${match.sport.label} · ${match.leagueName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: tokens.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (match.statusDetail.isNotEmpty || timeStr.isNotEmpty)
                      Text(
                        match.statusDetail.isNotEmpty
                            ? match.statusDetail
                            : timeStr,
                        style: TextStyle(
                          fontSize: 11,
                          color: isLive ? tokens.accent : tokens.textMuted,
                        ),
                      ),
                  ],
                ),
                Text(
                  match.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Row(
                  children: [
                    Icon(
                      Icons.play_circle_outline_rounded,
                      size: 14,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '点击匹配可用直播信号',
                      style: TextStyle(fontSize: 11, color: tokens.accent),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SportsChannelCard extends StatelessWidget {
  const _SportsChannelCard({
    required this.entry,
    required this.currentProgram,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  final SportsLiveChannelEntry entry;
  final String? currentProgram;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final channel = entry.channel;
    final subLine = (currentProgram != null && currentProgram!.isNotEmpty)
        ? '正在播出：$currentProgram'
        : entry.roleTag;

    return TvAction(
      label: channel.name,
      radius: 10,
      onPressed: onTap,
      child: Material(
        color: tokens.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          canRequestFocus: !PlatformEnvironmentService.isTelevision,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 38,
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: tokens.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  child: channel.logoUrl.isNotEmpty
                      ? NetworkImgLayer(
                          src: channel.logoUrl,
                          width: 52,
                          height: 38,
                          fit: BoxFit.contain,
                          borderRadius: BorderRadius.zero,
                        )
                      : Icon(
                          entry.isEventStream
                              ? Icons.bolt_rounded
                              : Icons.sports_rounded,
                          color: tokens.accent,
                          size: 20,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${entry.category.label} · ${entry.region.label} · ${channel.lines.length} 条线路',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: isFavorite ? '取消收藏' : '收藏',
                  onPressed: onToggleFavorite,
                  icon: Icon(
                    isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: isFavorite ? tokens.accent : tokens.textMuted,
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
