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

/// 体育赛事直播频道大厅：专业体育转播中心质感，聚合实时比分记分牌、全球单场信号流与全品类体育台。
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

  static IconData _iconForSport(SportCategory cat) => switch (cat) {
    SportCategory.all => Icons.widgets_rounded,
    SportCategory.football => Icons.sports_soccer_rounded,
    SportCategory.basketball => Icons.sports_basketball_rounded,
    SportCategory.motorsport => Icons.sports_motorsports_rounded,
    SportCategory.tennis => Icons.sports_tennis_rounded,
    SportCategory.combat => Icons.sports_mma_rounded,
    SportCategory.cueGolf => Icons.golf_course_rounded,
    SportCategory.otherSports => Icons.emoji_events_rounded,
  };

  int? _bestLatencyForEntry(SportsLiveChannelEntry entry) {
    int? best;
    for (final line in entry.channel.lines) {
      final ms = _sourceService.repository.lineLatencyMs(line.url);
      if (ms != null && ms > 0 && (best == null || ms < best)) {
        best = ms;
      }
    }
    return best;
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
      backgroundColor: KazumiThemeTokens.of(context).surface1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final tokens = KazumiThemeTokens.of(sheetCtx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: tokens.hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: tokens.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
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
                              match.leagueName,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: tokens.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '已匹配 ${candidates.length} 路转播信号',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        match.displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(sheetCtx).textTheme.titleMedium
                            ?.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 330),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (_, idx) {
                      final entry = candidates[idx];
                      return Material(
                        color: tokens.surface2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: tokens.hairline),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          leading: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: entry.isEventStream
                                  ? tokens.accentSoft
                                  : tokens.surface1,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              entry.isEventStream
                                  ? Icons.bolt_rounded
                                  : Icons.live_tv_rounded,
                              color: tokens.accent,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            entry.channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            '${entry.region.label} · ${entry.roleTag} · ${entry.channel.lines.length} 条线路',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.textSecondary,
                            ),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '直连',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: tokens.onAccent,
                              ),
                            ),
                          ),
                          onTap: () {
                            Navigator.of(sheetCtx).pop();
                            _openChannel(
                              entry,
                              candidates,
                              matchContext: match,
                            );
                          },
                        ),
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
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 620;
          final segmentedTabs = SingleChildScrollView(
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
                  for (final item in _SportsLiveSection.values)
                    _buildSubTab(context, tokens, item),
                ],
              ),
            ),
          );

          final actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SportsToolbarAction(
                tokens: tokens,
                label: '搜索赛事与频道',
                text: isCompact ? null : '搜索',
                icon: Icons.search_rounded,
                iconColor: tokens.textSecondary,
                onPressed: () => context.pushNamed('/sports-live/search'),
              ),
              const SizedBox(width: 6),
              _SportsToolbarAction(
                tokens: tokens,
                label: '刷新赛事直播',
                text: '刷新',
                icon: Icons.refresh_rounded,
                iconColor: tokens.accent,
                loading: _isRefreshing,
                onPressed: _isRefreshing
                    ? null
                    : () => unawaited(_refreshCurrent()),
              ),
              const SizedBox(width: 6),
              _SportsToolbarAction(
                tokens: tokens,
                label: '赛事源管理',
                text: '赛事源管理',
                icon: Icons.tune_rounded,
                iconColor: tokens.textSecondary,
                onPressed: () => context.pushNamed('/sports-live/sources'),
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                segmentedTabs,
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
                  child: segmentedTabs,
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
    _SportsLiveSection item,
  ) {
    final active = _section == item;
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: active ? tokens.accentSoft : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: active
                ? tokens.accent.withValues(alpha: 0.55)
                : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _section = item),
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

  Widget _buildCategoryBar(BuildContext context, KazumiThemeTokens tokens) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final cat in SportCategory.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 999,
                child: ChoiceChip(
                  avatar: Icon(
                    _iconForSport(cat),
                    size: 14,
                    color: _category == cat ? tokens.accent : tokens.textMuted,
                  ),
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
    final liveCount = matches
        .where((m) => m.status == SportsMatchStatus.live)
        .length;

    if (_sourceService.loading &&
        _scheduleService.loading &&
        matches.isEmpty &&
        channels.isEmpty) {
      return Center(child: CircularProgressIndicator(color: tokens.accent));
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

    final isTv = PlatformEnvironmentService.isTelevision;

    return RefreshIndicator(
      color: tokens.accent,
      onRefresh: _refreshCurrent,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [tokens.surface2, tokens.surface1],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: tokens.hairline),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (liveCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.healthy.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: tokens.healthy.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Text(
                              '$liveCount 场激战中',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: tokens.healthy,
                              ),
                            ),
                          ),
                        Text(
                          '赛程 ${matches.length} 场 · 单场流 ${eventStreams.length} 路 · 频道 ${channels.length} 个',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: tokens.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                      ],
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final st in <SportsMatchStatus?>[
                            null,
                            SportsMatchStatus.live,
                            SportsMatchStatus.upcoming,
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(st?.label ?? '全部赛程'),
                                selected: _matchStatusFilter == st,
                                showCheckmark: false,
                                shape: const StadiumBorder(),
                                visualDensity: VisualDensity.compact,
                                backgroundColor: tokens.surface1,
                                selectedColor: tokens.accentSoft,
                                side: BorderSide(
                                  color: _matchStatusFilter == st
                                      ? tokens.accent.withValues(alpha: 0.65)
                                      : tokens.hairline,
                                ),
                                labelStyle: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: _matchStatusFilter == st
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _matchStatusFilter == st
                                      ? tokens.accent
                                      : tokens.textSecondary,
                                ),
                                onSelected: (_) =>
                                    setState(() => _matchStatusFilter = st),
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
          if (matches.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _SectionHeader(
                tokens: tokens,
                icon: Icons.scoreboard_rounded,
                title: '焦点赛程与实时记分牌',
                subtitle: '点击自动匹配信号直连',
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.crossAxisExtent;
                  final cols = w >= 1120
                      ? 3
                      : w >= 680
                      ? 2
                      : 1;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisExtent: isTv ? 138 : 126,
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
              child: _SectionHeader(
                tokens: tokens,
                icon: Icons.bolt_rounded,
                title: '全球单场实时直播信号 (${eventStreams.length})',
              ),
            ),
            _buildChannelGridSliver(context, tokens, eventStreams),
          ] else if (channels.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _SectionHeader(
                tokens: tokens,
                icon: Icons.live_tv_rounded,
                title: '常用体育转播频道 (${channels.length})',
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
                    child: TvFocusFrame(
                      radius: 999,
                      child: ChoiceChip(
                        label: Text(r?.label ?? '全部地区'),
                        selected: _regionFilter == r,
                        showCheckmark: false,
                        shape: const StadiumBorder(),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: tokens.surface1,
                        selectedColor: tokens.accentSoft,
                        side: BorderSide(
                          color: _regionFilter == r
                              ? tokens.accent.withValues(alpha: 0.7)
                              : tokens.hairline,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: _regionFilter == r
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: _regionFilter == r
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                        onSelected: (_) => setState(() => _regionFilter = r),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: _sourceService.loading && filtered.isEmpty
              ? Center(child: CircularProgressIndicator(color: tokens.accent))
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
                  color: tokens.accent,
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
            child: _SectionHeader(
              tokens: tokens,
              icon: Icons.star_rounded,
              title: '已收藏体育频道 (${favs.length})',
            ),
          ),
          _buildChannelGridSliver(context, tokens, favs),
        ],
        if (recents.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: _SectionHeader(
              tokens: tokens,
              icon: Icons.history_rounded,
              title: '最近观看 (${recents.length})',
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
              mainAxisExtent: isTv ? 122 : 108,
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
                bestLatencyMs: _bestLatencyForEntry(item),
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
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.tokens,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final KazumiThemeTokens tokens;
  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          Icon(icon, size: 17, color: tokens.accent),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
        ],
      ),
    );
  }
}

class _SportsToolbarAction extends StatelessWidget {
  const _SportsToolbarAction({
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

class _MatchScoreCard extends StatefulWidget {
  const _MatchScoreCard({required this.match, required this.onTap});

  final SportsMatchItem match;
  final VoidCallback onTap;

  @override
  State<_MatchScoreCard> createState() => _MatchScoreCardState();
}

class _MatchScoreCardState extends State<_MatchScoreCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final match = widget.match;
    final isLive = match.status == SportsMatchStatus.live;
    final localStart = match.startTime?.toLocal();
    final timeStr = localStart != null
        ? '${localStart.month}/${localStart.day} ${localStart.hour.toString().padLeft(2, '0')}:${localStart.minute.toString().padLeft(2, '0')}'
        : '';
    final hasScore =
        !match.isSingleHeadline &&
        match.homeScore.isNotEmpty &&
        match.awayScore.isNotEmpty &&
        match.status != SportsMatchStatus.upcoming;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvAction(
        label: '${match.leagueName} ${match.displayTitle}',
        radius: 14,
        onPressed: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isLive
                  ? [
                      tokens.surface2,
                      tokens.surface1,
                    ]
                  : _hovered
                  ? [tokens.surface2, tokens.surface1]
                  : [tokens.surface1, tokens.surface1],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isLive
                  ? tokens.accent.withValues(alpha: 0.72)
                  : _hovered
                  ? tokens.accent.withValues(alpha: 0.45)
                  : tokens.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              canRequestFocus: !PlatformEnvironmentService.isTelevision,
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isLive ? tokens.accent : tokens.surface2,
                            borderRadius: BorderRadius.circular(999),
                            border: isLive
                                ? null
                                : Border.all(color: tokens.hairline),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isLive) ...[
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: tokens.onAccent,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                match.status.label,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: isLive
                                      ? tokens.onAccent
                                      : tokens.textSecondary,
                                ),
                              ),
                            ],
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
                              fontWeight: isLive
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isLive ? tokens.accent : tokens.textMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface2.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: tokens.hairline.withValues(alpha: 0.75),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: hasScore
                          ? Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: match.awayTeam,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  const TextSpan(text: ' '),
                                  TextSpan(
                                    text:
                                        '${match.awayScore} : ${match.homeScore}',
                                    style: TextStyle(
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w900,
                                      color: isLive
                                          ? tokens.accent
                                          : tokens.textPrimary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const TextSpan(text: ' '),
                                  TextSpan(
                                    text: match.homeTeam,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                            )
                          : Text(
                              match.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                    ),
                    Row(
                      children: [
                        Text(
                          match.sourceTag == 'cntv' ? '央视节目单' : 'ESPN 实时赛况',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: tokens.textMuted,
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          Icons.bolt_rounded,
                          size: 13,
                          color: tokens.accent,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          '信号直连',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: tokens.accent,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: tokens.accent,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SportsChannelCard extends StatefulWidget {
  const _SportsChannelCard({
    required this.entry,
    required this.currentProgram,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.bestLatencyMs,
  });

  final SportsLiveChannelEntry entry;
  final String? currentProgram;
  final int? bestLatencyMs;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  State<_SportsChannelCard> createState() => _SportsChannelCardState();
}

class _SportsChannelCardState extends State<_SportsChannelCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final entry = widget.entry;
    final channel = entry.channel;
    final subLine =
        (widget.currentProgram != null && widget.currentProgram!.isNotEmpty)
        ? '正在播出：${widget.currentProgram}'
        : entry.roleTag;
    final latency = widget.bestLatencyMs;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvAction(
        label: channel.name,
        radius: 14,
        onPressed: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: _hovered
                  ? [tokens.surface2, tokens.surface1]
                  : [tokens.surface1, tokens.surface1],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? tokens.accent.withValues(alpha: 0.5)
                  : tokens.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              canRequestFocus: !PlatformEnvironmentService.isTelevision,
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 54,
                      height: 40,
                      decoration: BoxDecoration(
                        color: entry.isEventStream
                            ? tokens.accentSoft
                            : tokens.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: entry.isEventStream
                              ? tokens.accent.withValues(alpha: 0.45)
                              : tokens.hairline,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      alignment: Alignment.center,
                      child: channel.logoUrl.isNotEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(3),
                              child: NetworkImgLayer(
                                src: channel.logoUrl,
                                width: 48,
                                height: 34,
                                fit: BoxFit.contain,
                                borderRadius: BorderRadius.zero,
                              ),
                            )
                          : Icon(
                              entry.isEventStream
                                  ? Icons.bolt_rounded
                                  : Icons.sports_rounded,
                              color: tokens.accent,
                              size: 21,
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  channel.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        color: tokens.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  entry.region.label,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: tokens.textSecondary,
                                  fontSize: 12,
                                ),
                          ),
                          const SizedBox(height: 5),
                          Row(
                            children: [
                              Flexible(
                                flex: 2,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.surface2,
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(color: tokens.hairline),
                                  ),
                                  child: Text(
                                    '${channel.lines.length} 条线路',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: tokens.textSecondary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              if (latency != null) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '${latency}ms',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: tokens.healthy,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  entry.category.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (!PlatformEnvironmentService.isTelevision) ...[
                      const SizedBox(width: 4),
                      SizedBox(
                        width: 34,
                        height: 34,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: widget.isFavorite ? '取消收藏' : '收藏',
                          onPressed: widget.onToggleFavorite,
                          icon: Icon(
                            widget.isFavorite
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            color: widget.isFavorite
                                ? tokens.accent
                                : tokens.textMuted,
                            size: 20,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
