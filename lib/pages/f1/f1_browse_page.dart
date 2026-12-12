import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/f1/f1_schedule_service.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum _F1SubSection {
  live('赛事直播', Icons.live_tv_rounded),
  replay('赛事回放', Icons.replay_circle_filled_rounded),
  calendar('赛季赛历', Icons.calendar_month_rounded);

  const _F1SubSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// F1 独立频道大厅：赛车精密遥测仪表美学，整合赛事直播、全场回放与时间轴赛季赛历。
class F1BrowsePage extends StatefulWidget {
  const F1BrowsePage({
    super.key,
    this.liveService,
    this.replayService,
    this.scheduleService,
  });

  final F1LiveService? liveService;
  final F1ReplayService? replayService;
  final F1ScheduleService? scheduleService;

  @override
  State<F1BrowsePage> createState() => _F1BrowsePageState();
}

class _F1BrowsePageState extends State<F1BrowsePage> {
  late final F1LiveService _liveService =
      widget.liveService ?? inject<F1LiveService>();
  late final F1ReplayService _replayService =
      widget.replayService ?? inject<F1ReplayService>();
  late final F1ScheduleService _scheduleService =
      widget.scheduleService ?? inject<F1ScheduleService>();

  _F1SubSection _section = _F1SubSection.live;
  F1SessionType _sessionFilter = F1SessionType.all;
  int? _seasonFilter;
  F1ReplaySource? _sourceFilter;
  bool _favoritesOnly = false;
  String _gpFilter = '';
  late int _calendarSeason = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    unawaited(_liveService.ensureReady());
    unawaited(_replayService.ensureReady());
    unawaited(_scheduleService.ensureSeasonLoaded(_calendarSeason));
  }

  ({int? bestLatencyMs, int? bestThroughputKbps}) _telemetryForBroadcaster(
    F1LiveBroadcaster broadcaster,
  ) {
    int? bestMs;
    int? bestKbps;
    for (final line in broadcaster.channel.lines) {
      final ms = _liveService.repository.lineLatencyMs(line.url);
      if (ms != null && ms > 0 && (bestMs == null || ms < bestMs)) {
        bestMs = ms;
      }
      final kbps = _liveService.repository.lineThroughputKbps(line.url);
      if (kbps != null && kbps > 0 && (bestKbps == null || kbps > bestKbps)) {
        bestKbps = kbps;
      }
    }
    return (bestLatencyMs: bestMs, bestThroughputKbps: bestKbps);
  }

  void _openLive(F1LiveBroadcaster target) {
    final channels = _liveService.channels;
    context.pushNamed(
      '/f1/live',
      arguments: F1LivePlaybackArgs(
        channelId: target.channel.id,
        channels: channels,
      ),
    );
  }

  void _openReplay(
    F1ReplayItem item,
    List<F1ReplayItem> playlist, {
    bool startFromBeginning = false,
  }) {
    context.pushNamed(
      '/f1/replay',
      arguments: F1ReplayPlaybackArgs(
        item: item,
        playlist: playlist,
        startFromBeginning: startFromBeginning,
      ),
    );
  }

  void _jumpToGrandPrixReplays(F1RaceWeekend race) {
    setState(() {
      _section = _F1SubSection.replay;
      _gpFilter = race.searchKeyword;
      _seasonFilter = race.season;
      _sessionFilter = F1SessionType.all;
      _favoritesOnly = false;
    });
  }

  Future<void> _refreshCurrent() async {
    switch (_section) {
      case _F1SubSection.live:
        await _liveService.refreshAll(force: true);
      case _F1SubSection.replay:
        await _replayService.refreshCatalog(force: true);
      case _F1SubSection.calendar:
        await _scheduleService.ensureSeasonLoaded(_calendarSeason, force: true);
    }
  }

  bool get _isRefreshing => switch (_section) {
    _F1SubSection.live => _liveService.loading,
    _F1SubSection.replay => _replayService.loading,
    _F1SubSection.calendar => _scheduleService.isLoadingSeason(_calendarSeason),
  };

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final listenables = <Listenable>[
      _liveService,
      _liveService.repository,
      if (_liveService.epgService != null) _liveService.epgService!,
      _replayService,
      _scheduleService,
    ];
    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final featuredRace = _scheduleService.featuredWeekend(_calendarSeason);
        return ColoredBox(
          color: tokens.canvas,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(context, tokens),
              if (featuredRace != null && _section != _F1SubSection.calendar)
                _buildRaceWeekendHero(context, tokens, featuredRace),
              Expanded(
                child: switch (_section) {
                  _F1SubSection.live => _buildLiveBody(context, tokens),
                  _F1SubSection.replay => _buildReplayBody(context, tokens),
                  _F1SubSection.calendar => _buildCalendarBody(context, tokens),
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
                  for (final item in _F1SubSection.values)
                    _buildSubTab(context, tokens, item),
                ],
              ),
            ),
          );

          final actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _F1PillAction(
                tokens: tokens,
                label: '搜索 F1 内容',
                text: isCompact ? null : '搜索',
                icon: Icons.search_rounded,
                iconColor: tokens.textSecondary,
                onPressed: () => context.pushNamed('/f1/search'),
              ),
              const SizedBox(width: 6),
              _F1PillAction(
                tokens: tokens,
                label: '刷新 F1 内容',
                text: '刷新',
                icon: Icons.refresh_rounded,
                iconColor: tokens.accent,
                loading: _isRefreshing,
                onPressed: _isRefreshing
                    ? null
                    : () => unawaited(_refreshCurrent()),
              ),
              const SizedBox(width: 6),
              _F1PillAction(
                tokens: tokens,
                label: 'F1 源管理',
                text: 'F1 源管理',
                icon: Icons.tune_rounded,
                iconColor: tokens.textSecondary,
                onPressed: () => context.pushNamed('/f1/sources'),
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
    _F1SubSection item,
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

  Widget _buildRaceWeekendHero(
    BuildContext context,
    KazumiThemeTokens tokens,
    F1RaceWeekend race,
  ) {
    final now = DateTime.now();
    final isLiveWeekend = race.isLiveWeekend(now);
    final isCompleted = race.isCompleted(now);
    final statusLabel = isLiveWeekend
        ? '比赛周末进行中'
        : isCompleted
        ? '最近完赛'
        : '下一场分站';
    final localRace = race.raceStartUtc.toLocal();
    final timeStr =
        '${localRace.month}月${localRace.day}日 '
        '${localRace.hour.toString().padLeft(2, '0')}:${localRace.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tokens.surface2, tokens.surface1],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isLiveWeekend
                ? tokens.accent.withValues(alpha: 0.75)
                : tokens.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                color: isLiveWeekend ? tokens.accent : tokens.accentSoft,
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: isLiveWeekend
                                      ? tokens.accent
                                      : tokens.surface3,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  statusLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: isLiveWeekend
                                        ? tokens.onAccent
                                        : tokens.accent,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.accentSoft,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: tokens.accent.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Text(
                                  '${race.season} ROUND ${race.round.toString().padLeft(2, '0')}',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                    color: tokens.accent,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              Text(
                                race.raceNameZh,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w800,
                                    ),
                              ),
                              Text(
                                '· 正赛 $timeStr',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (_section != _F1SubSection.live &&
                                  _liveService.broadcasters.isNotEmpty)
                                _HeroQuickLink(
                                  tokens: tokens,
                                  icon: Icons.live_tv_rounded,
                                  label: '直接看直播',
                                  highlight: true,
                                  onTap: () => _openLive(
                                    _liveService.broadcasters.first,
                                  ),
                                ),
                              _HeroQuickLink(
                                tokens: tokens,
                                icon: Icons.history_rounded,
                                label: '看本站回放',
                                highlight: false,
                                onTap: () => _jumpToGrandPrixReplays(race),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (race.circuitName.isNotEmpty ||
                          race.sessions.isNotEmpty) ...[
                        const SizedBox(height: 7),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              if (race.circuitName.isNotEmpty) ...[
                                Icon(
                                  Icons.place_outlined,
                                  size: 13,
                                  color: tokens.textMuted,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '${race.circuitName}${race.locality.isNotEmpty ? ' (${race.locality})' : ''}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              for (final slot in race.sessions)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: _buildSessionSlotChip(tokens, slot),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // === Tab 1: F1 赛事直播 ===

  Widget _buildLiveBody(BuildContext context, KazumiThemeTokens tokens) {
    final broadcasters = _liveService.broadcasters;
    if (_liveService.loading && broadcasters.isEmpty) {
      return Center(child: CircularProgressIndicator(color: tokens.accent));
    }
    if (broadcasters.isEmpty) {
      final msg = _liveService.lastError != null
          ? 'F1 直播源加载失败：${_liveService.lastError}'
          : '暂无可用 F1 直播频道，请检查网络、点击刷新或在 F1 源管理中启用/添加直播源。';
      return _buildEmptyState(
        context,
        tokens,
        icon: Icons.sports_motorsports_outlined,
        message: msg,
        onRetry: () => unawaited(_liveService.refreshAll(force: true)),
      );
    }

    final isTv = PlatformEnvironmentService.isTelevision;
    final totalLines = broadcasters.fold<int>(
      0,
      (sum, item) => sum + item.channel.lines.length,
    );

    return RefreshIndicator(
      color: tokens.accent,
      onRefresh: () => _liveService.refreshAll(force: true),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.healthy.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: tokens.healthy.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      'PITWALL LIVE',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: tokens.healthy,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '聚合 ${broadcasters.length} 个转播台 · $totalLines 条线路 · 播前并发测速 + 防花屏换线',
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
          SliverPadding(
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
                    mainAxisExtent: isTv ? 130 : 116,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 10,
                  ),
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final item = broadcasters[index];
                    final prog = _liveService.epgService?.currentProgram(
                      item.channel,
                    );
                    final isFav = _liveService.repository.isLiveFavorite(
                      item.channel.id,
                    );
                    final telemetry = _telemetryForBroadcaster(item);
                    return _F1LiveBroadcasterCard(
                      broadcaster: item,
                      currentProgram: prog?.title,
                      bestLatencyMs: telemetry.bestLatencyMs,
                      bestThroughputKbps: telemetry.bestThroughputKbps,
                      isFavorite: isFav,
                      onTap: () => _openLive(item),
                      onToggleFavorite: () async {
                        await _liveService.repository.toggleLiveFavorite(
                          item.channel.id,
                        );
                        if (!context.mounted) return;
                        KazumiDialog.showToast(
                          message:
                              _liveService.repository.isLiveFavorite(
                                item.channel.id,
                              )
                              ? '已收藏 ${item.channel.name}'
                              : '已取消收藏 ${item.channel.name}',
                        );
                      },
                    );
                  }, childCount: broadcasters.length),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // === Tab 2: F1 赛事回放 ===

  Widget _buildReplayBody(BuildContext context, KazumiThemeTokens tokens) {
    final allFiltered = _replayService.filterReplays(
      sessionType: _sessionFilter,
      season: _seasonFilter,
      source: _sourceFilter,
      query: _gpFilter,
      favoritesOnly: _favoritesOnly,
    );
    final recentProgress = _replayService.repository.recentReplayProgress
        .where((p) => !p.isNearlyFinished && p.positionSeconds >= 8)
        .take(6)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildReplayFilterBar(context, tokens),
        Expanded(
          child: _replayService.loading && _replayService.items.isEmpty
              ? Center(child: CircularProgressIndicator(color: tokens.accent))
              : allFiltered.isEmpty
              ? _buildEmptyState(
                  context,
                  tokens,
                  icon: Icons.replay_circle_filled_outlined,
                  message: _gpFilter.isNotEmpty
                      ? '未在已拉取目录中找到「$_gpFilter」的对应回放，可清除筛选或点击顶部搜索栏在线检索历史场次。'
                      : _replayService.lastError != null
                      ? '加载 F1 回放失败：${_replayService.lastError}'
                      : '当前筛选条件下暂无 F1 赛事回放，请切换场次/赛季或刷新重试。',
                  onRetry: () {
                    if (_gpFilter.isNotEmpty ||
                        _favoritesOnly ||
                        _seasonFilter != null ||
                        _sourceFilter != null ||
                        _sessionFilter != F1SessionType.all) {
                      setState(() {
                        _gpFilter = '';
                        _favoritesOnly = false;
                        _seasonFilter = null;
                        _sourceFilter = null;
                        _sessionFilter = F1SessionType.all;
                      });
                    } else {
                      unawaited(_replayService.refreshCatalog(force: true));
                    }
                  },
                  retryLabel:
                      (_gpFilter.isNotEmpty ||
                          _favoritesOnly ||
                          _seasonFilter != null ||
                          _sourceFilter != null ||
                          _sessionFilter != F1SessionType.all)
                      ? '重置筛选'
                      : '重试拉取',
                )
              : RefreshIndicator(
                  color: tokens.accent,
                  onRefresh: () => _replayService.refreshCatalog(force: true),
                  child: CustomScrollView(
                    slivers: [
                      if (recentProgress.isNotEmpty &&
                          _gpFilter.isEmpty &&
                          !_favoritesOnly)
                        SliverToBoxAdapter(
                          child: _buildContinueWatchingStrip(
                            context,
                            tokens,
                            recentProgress,
                          ),
                        ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        sliver: SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.crossAxisExtent;
                            final crossAxisCount = width >= 1200
                                ? 4
                                : width >= 840
                                ? 3
                                : width >= 540
                                ? 2
                                : 1;
                            final cardWidth =
                                (width - (crossAxisCount - 1) * 12) /
                                crossAxisCount;
                            final imageHeight = cardWidth * 9 / 16;
                            final mainExtent = imageHeight + 96;
                            return SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: crossAxisCount,
                                    mainAxisExtent: mainExtent,
                                    crossAxisSpacing: 12,
                                    mainAxisSpacing: 12,
                                  ),
                              delegate: SliverChildBuilderDelegate((
                                context,
                                index,
                              ) {
                                final item = allFiltered[index];
                                final progress = _replayService.repository
                                    .progressForReplay(item.id);
                                final isFav = _replayService.repository
                                    .isReplayFavorite(item.id);
                                return _F1ReplayCard(
                                  item: item,
                                  progress: progress,
                                  isFavorite: isFav,
                                  onTap: () => _openReplay(item, allFiltered),
                                  onToggleFavorite: () async {
                                    await _replayService.repository
                                        .toggleReplayFavorite(item.id);
                                    if (!context.mounted) return;
                                    KazumiDialog.showToast(
                                      message:
                                          _replayService.repository
                                              .isReplayFavorite(item.id)
                                          ? '已收藏本场回放'
                                          : '已取消收藏',
                                    );
                                  },
                                );
                              }, childCount: allFiltered.length),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildReplayFilterBar(
    BuildContext context,
    KazumiThemeTokens tokens,
  ) {
    final seasons = _replayService.availableSeasons;
    const sessionTypes = [
      F1SessionType.all,
      F1SessionType.race,
      F1SessionType.qualifying,
      F1SessionType.sprint,
      F1SessionType.highlights,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
          child: Row(
            children: [
              for (final type in sessionTypes)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TvFocusFrame(
                    radius: 999,
                    child: ChoiceChip(
                      label: Text(type.label),
                      selected: !_favoritesOnly && _sessionFilter == type,
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      backgroundColor: tokens.surface1,
                      selectedColor: tokens.accentSoft,
                      side: BorderSide(
                        color: (!_favoritesOnly && _sessionFilter == type)
                            ? tokens.accent.withValues(alpha: 0.7)
                            : tokens.hairline,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12.5,
                        fontWeight: (!_favoritesOnly && _sessionFilter == type)
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: (!_favoritesOnly && _sessionFilter == type)
                            ? tokens.accent
                            : tokens.textSecondary,
                      ),
                      onSelected: (_) => setState(() {
                        _favoritesOnly = false;
                        _sessionFilter = type;
                      }),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: TvFocusFrame(
                  radius: 999,
                  child: ChoiceChip(
                    label: Text(
                      '收藏 (${_replayService.repository.favoriteReplayIds.length})',
                    ),
                    selected: _favoritesOnly,
                    showCheckmark: false,
                    shape: const StadiumBorder(),
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.accentSoft,
                    side: BorderSide(
                      color: _favoritesOnly
                          ? tokens.accent.withValues(alpha: 0.7)
                          : tokens.hairline,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _favoritesOnly
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _favoritesOnly
                          ? tokens.accent
                          : tokens.textSecondary,
                    ),
                    onSelected: (_) => setState(() {
                      _favoritesOnly = !_favoritesOnly;
                    }),
                  ),
                ),
              ),
              if (seasons.isNotEmpty) ...[
                Container(
                  width: 1,
                  height: 18,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  color: tokens.hairline,
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: const Text('全部赛季'),
                    selected: _seasonFilter == null,
                    showCheckmark: false,
                    shape: const StadiumBorder(),
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.surface2,
                    side: BorderSide(color: tokens.hairline),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: _seasonFilter == null
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _seasonFilter == null
                          ? tokens.textPrimary
                          : tokens.textSecondary,
                    ),
                    onSelected: (_) => setState(() => _seasonFilter = null),
                  ),
                ),
                for (final year in seasons.take(4))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('$year'),
                      selected: _seasonFilter == year,
                      showCheckmark: false,
                      shape: const StadiumBorder(),
                      backgroundColor: tokens.surface1,
                      selectedColor: tokens.accentSoft,
                      side: BorderSide(
                        color: _seasonFilter == year
                            ? tokens.accent.withValues(alpha: 0.65)
                            : tokens.hairline,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: _seasonFilter == year
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _seasonFilter == year
                            ? tokens.accent
                            : tokens.textSecondary,
                      ),
                      onSelected: (_) => setState(
                        () => _seasonFilter = _seasonFilter == year
                            ? null
                            : year,
                      ),
                    ),
                  ),
              ],
              Container(
                width: 1,
                height: 18,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                color: tokens.hairline,
              ),
              for (final src in F1ReplaySource.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(src.label),
                    selected: _sourceFilter == src,
                    showCheckmark: false,
                    shape: const StadiumBorder(),
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.accentSoft,
                    side: BorderSide(
                      color: _sourceFilter == src
                          ? tokens.accent.withValues(alpha: 0.65)
                          : tokens.hairline,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: _sourceFilter == src
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: _sourceFilter == src
                          ? tokens.accent
                          : tokens.textSecondary,
                    ),
                    onSelected: (_) => setState(
                      () => _sourceFilter = _sourceFilter == src ? null : src,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_gpFilter.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
            child: Row(
              children: [
                InputChip(
                  label: Text('分站筛选：$_gpFilter'),
                  onDeleted: () => setState(() => _gpFilter = ''),
                  shape: const StadiumBorder(),
                  backgroundColor: tokens.accentSoft,
                  side: BorderSide(color: tokens.accent.withValues(alpha: 0.5)),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    color: tokens.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildContinueWatchingStrip(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<F1ReplayProgress> entries,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 16, color: tokens.accent),
              const SizedBox(width: 6),
              Text(
                '继续观看 F1 回放',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 80,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final mins = entry.positionSeconds ~/ 60;
                final secs = entry.positionSeconds % 60;
                return SizedBox(
                  width: 274,
                  child: TvAction(
                    label: '继续观看 ${entry.item.title}',
                    radius: 14,
                    onPressed: () =>
                        _openReplay(entry.item, _replayService.items),
                    child: Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        canRequestFocus:
                            !PlatformEnvironmentService.isTelevision,
                        onTap: () =>
                            _openReplay(entry.item, _replayService.items),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 92,
                                  height: 58,
                                  child: entry.item.coverUrl.isNotEmpty
                                      ? NetworkImgLayer(
                                          src: entry.item.coverUrl,
                                          width: 92,
                                          height: 58,
                                          borderRadius: BorderRadius.zero,
                                        )
                                      : ColoredBox(
                                          color: tokens.surface2,
                                          child: Icon(
                                            Icons.play_arrow_rounded,
                                            color: tokens.accent,
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      entry.item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '上次看到 $mins:${secs.toString().padLeft(2, '0')}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: tokens.accent,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(2),
                                      child: LinearProgressIndicator(
                                        value: entry.ratio,
                                        minHeight: 3,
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
      ),
    );
  }

  // === Tab 3: F1 时间轴式赛季赛历 ===

  Widget _buildCalendarBody(BuildContext context, KazumiThemeTokens tokens) {
    final currentYear = DateTime.now().year;
    final seasons = [currentYear, currentYear - 1];
    final races = _scheduleService.racesForSeason(_calendarSeason);
    final loading = _scheduleService.isLoadingSeason(_calendarSeason);
    final now = DateTime.now();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final y in seasons)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text('$y 赛季赛历'),
                        selected: _calendarSeason == y,
                        showCheckmark: false,
                        shape: const StadiumBorder(),
                        backgroundColor: tokens.surface1,
                        selectedColor: tokens.accentSoft,
                        side: BorderSide(
                          color: _calendarSeason == y
                              ? tokens.accent.withValues(alpha: 0.7)
                              : tokens.hairline,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12.5,
                          color: _calendarSeason == y
                              ? tokens.accent
                              : tokens.textSecondary,
                          fontWeight: _calendarSeason == y
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                        onSelected: (_) {
                          setState(() => _calendarSeason = y);
                          unawaited(_scheduleService.ensureSeasonLoaded(y));
                        },
                      ),
                    ),
                ],
              ),
              Text(
                '显示为本机时区时间',
                style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
              ),
            ],
          ),
        ),
        Expanded(
          child: loading && races.isEmpty
              ? Center(child: CircularProgressIndicator(color: tokens.accent))
              : races.isEmpty
              ? _buildEmptyState(
                  context,
                  tokens,
                  icon: Icons.calendar_today_outlined,
                  message:
                      _scheduleService.lastError ??
                      '暂未获取到 $_calendarSeason 赛季 F1 赛历。',
                  onRetry: () => unawaited(
                    _scheduleService.ensureSeasonLoaded(
                      _calendarSeason,
                      force: true,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                  itemCount: races.length,
                  itemBuilder: (context, index) {
                    final race = races[index];
                    final isLive = race.isLiveWeekend(now);
                    final isDone = race.isCompleted(now);
                    final isFirst = index == 0;
                    final isLast = index == races.length - 1;
                    return _F1TimelineRaceRow(
                      tokens: tokens,
                      race: race,
                      isLive: isLive,
                      isDone: isDone,
                      isFirst: isFirst,
                      isLast: isLast,
                      sessionChipBuilder: (slot) =>
                          _buildSessionSlotChip(tokens, slot),
                      onWatchReplay: () => _jumpToGrandPrixReplays(race),
                      onGoLive: () =>
                          setState(() => _section = _F1SubSection.live),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildSessionSlotChip(KazumiThemeTokens tokens, F1SessionSlot slot) {
    final local = slot.startLocal;
    final label =
        '${slot.label} ${local.month}/${local.day} '
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    final isMain = slot.label == '正赛' || slot.label == '排位赛';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: isMain ? tokens.accentSoft : tokens.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isMain
              ? tokens.accent.withValues(alpha: 0.45)
              : tokens.hairline,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          color: isMain ? tokens.accent : tokens.textSecondary,
          fontWeight: isMain ? FontWeight.w700 : FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required IconData icon,
    required String message,
    required VoidCallback onRetry,
    String retryLabel = '重试拉取',
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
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
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 28, color: tokens.accent),
              ),
              const SizedBox(height: 14),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(retryLabel),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.pushNamed('/f1/sources'),
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: const Text('F1 源管理'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _F1PillAction extends StatelessWidget {
  const _F1PillAction({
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

class _HeroQuickLink extends StatelessWidget {
  const _HeroQuickLink({
    required this.tokens,
    required this.icon,
    required this.label,
    required this.highlight,
    required this.onTap,
  });

  final KazumiThemeTokens tokens;
  final IconData icon;
  final String label;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: highlight ? tokens.accent : tokens.surface2,
        shape: StadiumBorder(
          side: BorderSide(
            color: highlight ? tokens.accent : tokens.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13.5,
                  color: highlight ? tokens.onAccent : tokens.accent,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: highlight ? tokens.onAccent : tokens.textPrimary,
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

class _F1TimelineRaceRow extends StatelessWidget {
  const _F1TimelineRaceRow({
    required this.tokens,
    required this.race,
    required this.isLive,
    required this.isDone,
    required this.isFirst,
    required this.isLast,
    required this.sessionChipBuilder,
    required this.onWatchReplay,
    required this.onGoLive,
  });

  final KazumiThemeTokens tokens;
  final F1RaceWeekend race;
  final bool isLive;
  final bool isDone;
  final bool isFirst;
  final bool isLast;
  final Widget Function(F1SessionSlot slot) sessionChipBuilder;
  final VoidCallback onWatchReplay;
  final VoidCallback onGoLive;

  @override
  Widget build(BuildContext context) {
    final nodeColor = isLive
        ? tokens.accent
        : isDone
        ? tokens.healthy
        : tokens.textMuted;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 30,
            child: Column(
              children: [
                Container(
                  width: 2,
                  height: 18,
                  color: isFirst ? Colors.transparent : tokens.hairline,
                ),
                Container(
                  width: isLive ? 14 : 10,
                  height: isLive ? 14 : 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isLive || isDone ? nodeColor : tokens.surface1,
                    border: Border.all(
                      color: nodeColor,
                      width: isLive ? 3 : 2,
                    ),
                  ),
                ),
                Expanded(
                  child: Container(
                    width: 2,
                    color: isLast ? Colors.transparent : tokens.hairline,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Material(
                color: tokens.surface1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: isLive
                        ? tokens.accent.withValues(alpha: 0.78)
                        : tokens.hairline,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: isLive
                                      ? tokens.accent
                                      : tokens.surface2,
                                  borderRadius: BorderRadius.circular(6),
                                  border: isLive
                                      ? null
                                      : Border.all(color: tokens.hairline),
                                ),
                                child: Text(
                                  'R${race.round.toString().padLeft(2, '0')}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: isLive
                                        ? tokens.onAccent
                                        : tokens.accent,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  race.raceNameZh,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        color: tokens.textPrimary,
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                              ),
                            ],
                          ),
                          if (isDone)
                            FilledButton.tonalIcon(
                              onPressed: onWatchReplay,
                              icon: const Icon(
                                Icons.play_circle_outline_rounded,
                                size: 16,
                              ),
                              label: const Text('看回放'),
                            )
                          else
                            OutlinedButton.icon(
                              onPressed: onGoLive,
                              icon: const Icon(Icons.live_tv_rounded, size: 16),
                              label: Text(isLive ? '立即看直播' : '直播频道'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${race.circuitName} · ${race.locality}, ${race.country}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                      if (race.sessions.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final slot in race.sessions)
                              sessionChipBuilder(slot),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _F1LiveBroadcasterCard extends StatefulWidget {
  const _F1LiveBroadcasterCard({
    required this.broadcaster,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.currentProgram,
    this.bestLatencyMs,
    this.bestThroughputKbps,
  });

  final F1LiveBroadcaster broadcaster;
  final String? currentProgram;
  final int? bestLatencyMs;
  final int? bestThroughputKbps;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  State<_F1LiveBroadcasterCard> createState() => _F1LiveBroadcasterCardState();
}

class _F1LiveBroadcasterCardState extends State<_F1LiveBroadcasterCard> {
  bool _hovered = false;

  static String _formatThroughput(int kbps) {
    if (kbps >= 1024) {
      return '${(kbps / 1024).toStringAsFixed(1)} MB/s';
    }
    return '$kbps KB/s';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final broadcaster = widget.broadcaster;
    final channel = broadcaster.channel;
    final subtitle =
        (widget.currentProgram != null && widget.currentProgram!.isNotEmpty)
        ? '正在播出：${widget.currentProgram}'
        : broadcaster.roleTag;
    final latency = widget.bestLatencyMs;
    final kbps = widget.bestThroughputKbps;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvAction(
        key: ValueKey('f1-live-${channel.id}'),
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
                  ? tokens.accent.withValues(alpha: 0.55)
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
                  horizontal: 13,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 60,
                      height: 46,
                      decoration: BoxDecoration(
                        color: tokens.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: tokens.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      alignment: Alignment.center,
                      child: channel.logoUrl.isNotEmpty
                          ? Padding(
                              padding: const EdgeInsets.all(4),
                              child: NetworkImgLayer(
                                src: channel.logoUrl,
                                width: 52,
                                height: 38,
                                fit: BoxFit.contain,
                                borderRadius: BorderRadius.zero,
                              ),
                            )
                          : Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'F1',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.4,
                                    color: tokens.accent,
                                  ),
                                ),
                                Text(
                                  'LIVE',
                                  style: TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    color: tokens.healthy,
                                  ),
                                ),
                              ],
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
                                  horizontal: 7,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  broadcaster.regionLabel,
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
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: tokens.textSecondary,
                                  fontSize: 12,
                                ),
                          ),
                          const SizedBox(height: 6),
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
                                      fontWeight: FontWeight.w600,
                                      color: tokens.textSecondary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                flex: 3,
                                child: kbps != null
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: tokens.healthy.withValues(
                                            alpha: 0.14,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          _formatThroughput(kbps),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: tokens.healthy,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      )
                                    : latency != null
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: tokens.healthy.withValues(
                                            alpha: 0.14,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          '${latency}ms',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: tokens.healthy,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      )
                                    : Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: tokens.surface2,
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          '50fps 遥测优选',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: tokens.accent,
                                          ),
                                        ),
                                      ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                flex: 2,
                                child: Text(
                                  broadcaster.roleTag,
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
                          tooltip: widget.isFavorite ? '取消收藏' : '收藏频道',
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

class _F1ReplayCard extends StatefulWidget {
  const _F1ReplayCard({
    required this.item,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.progress,
  });

  final F1ReplayItem item;
  final F1ReplayProgress? progress;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  State<_F1ReplayCard> createState() => _F1ReplayCardState();
}

class _F1ReplayCardState extends State<_F1ReplayCard> {
  bool _hovered = false;

  static (Color bg, Color fg) _sessionColors(
    KazumiThemeTokens tokens,
    F1SessionType type,
  ) => switch (type) {
    F1SessionType.race => (tokens.accent, tokens.onAccent),
    F1SessionType.sprint => (
      tokens.warning.withValues(alpha: 0.92),
      Colors.black,
    ),
    F1SessionType.qualifying => (
      const Color(0xD9171B24),
      const Color(0xFFF3F4F6),
    ),
    F1SessionType.highlights => (
      tokens.healthy.withValues(alpha: 0.88),
      Colors.black,
    ),
    _ => (const Color(0xCC121316), Colors.white),
  };

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final item = widget.item;
    final hasProgress =
        widget.progress != null && widget.progress!.positionSeconds >= 8;
    final (badgeBg, badgeFg) = _sessionColors(tokens, item.sessionType);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvAction(
        key: ValueKey('f1-replay-${item.id}'),
        label: item.title,
        radius: 14,
        onPressed: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? tokens.accent.withValues(alpha: 0.55)
                  : tokens.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              canRequestFocus: !PlatformEnvironmentService.isTelevision,
              onTap: widget.onTap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (item.coverUrl.isNotEmpty)
                          NetworkImgLayer(
                            src: item.coverUrl,
                            width: 400,
                            height: 225,
                            borderRadius: BorderRadius.zero,
                          )
                        else
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [tokens.surface3, tokens.surface2],
                              ),
                            ),
                            child: Icon(
                              Icons.sports_motorsports_rounded,
                              size: 36,
                              color: tokens.accent.withValues(alpha: 0.78),
                            ),
                          ),
                        const Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.55, 1.0],
                                colors: [Color(0x00000000), Color(0xB8000000)],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 8,
                          top: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: badgeBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              item.sessionType.label,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: badgeFg,
                              ),
                            ),
                          ),
                        ),
                        if (item.formattedDuration.isNotEmpty)
                          Positioned(
                            right: 8,
                            bottom: hasProgress ? 8 : 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.76),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                item.formattedDuration,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        if (hasProgress)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: LinearProgressIndicator(
                              value: widget.progress!.ratio,
                              minHeight: 3.5,
                              backgroundColor: Colors.black.withValues(
                                alpha: 0.5,
                              ),
                              color: tokens.accent,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(11, 8, 6, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: tokens.textPrimary,
                                          fontWeight: FontWeight.w700,
                                          height: 1.25,
                                        ),
                                  ),
                                ),
                                if (!PlatformEnvironmentService.isTelevision)
                                  SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: IconButton(
                                      padding: EdgeInsets.zero,
                                      tooltip: widget.isFavorite
                                          ? '取消收藏'
                                          : '收藏回放',
                                      onPressed: widget.onToggleFavorite,
                                      icon: Icon(
                                        widget.isFavorite
                                            ? Icons.bookmark_rounded
                                            : Icons.bookmark_border_rounded,
                                        size: 18,
                                        color: widget.isFavorite
                                            ? tokens.accent
                                            : tokens.textMuted,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: item.source == F1ReplaySource.cctv
                                      ? tokens.accentSoft
                                      : tokens.surface2,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: item.source == F1ReplaySource.cctv
                                        ? tokens.accent.withValues(alpha: 0.4)
                                        : tokens.hairline,
                                  ),
                                ),
                                child: Text(
                                  item.source.label,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: item.source == F1ReplaySource.cctv
                                        ? tokens.accent
                                        : tokens.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  item.publishedDateLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: tokens.textMuted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
