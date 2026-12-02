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

/// F1 独立频道大厅：整合 F1 赛事直播、全场回放（正赛/排位/冲刺/集锦）与赛季赛历。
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
                _buildRaceWeekendBanner(context, tokens, featuredRace),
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
                for (final item in _F1SubSection.values)
                  _buildSubTab(context, tokens, item),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvAction(
                label: '刷新 F1 内容',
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
                label: 'F1 源管理',
                radius: 8,
                onPressed: () => context.pushNamed('/f1/sources'),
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
                        'F1 源管理',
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
    _F1SubSection item,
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

  Widget _buildRaceWeekendBanner(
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
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isLiveWeekend
                ? tokens.accent.withValues(alpha: 0.7)
                : tokens.hairline,
          ),
        ),
        child: Wrap(
          spacing: 12,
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
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isLiveWeekend ? tokens.accent : tokens.surface2,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isLiveWeekend
                          ? Colors.black
                          : tokens.accent,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    '${race.season} R${race.round} · ${race.raceNameZh} · 正赛 $timeStr',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_section != _F1SubSection.live &&
                    _liveService.broadcasters.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _openLive(_liveService.broadcasters.first),
                    icon: const Icon(Icons.live_tv_rounded, size: 15),
                    label: const Text('直接看直播'),
                  ),
                TextButton.icon(
                  onPressed: () => _jumpToGrandPrixReplays(race),
                  icon: const Icon(Icons.history_rounded, size: 15),
                  label: const Text('看本站回放'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // === Tab 1: F1 赛事直播 ===

  Widget _buildLiveBody(BuildContext context, KazumiThemeTokens tokens) {
    final broadcasters = _liveService.broadcasters;
    if (_liveService.loading && broadcasters.isEmpty) {
      return const Center(child: CircularProgressIndicator());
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
      onRefresh: () => _liveService.refreshAll(force: true),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                '已聚合 ${broadcasters.length} 个 F1 转播频道 · 共 $totalLines 条线路 · 播前并发测速优选 + 播中卡顿自动换线',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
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
                    mainAxisExtent: isTv ? 116 : 102,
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
                    return _F1LiveBroadcasterCard(
                      broadcaster: item,
                      currentProgram: prog?.title,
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
              ? const Center(child: CircularProgressIndicator())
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
                            final mainExtent = imageHeight + 92;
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
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(
            children: [
              for (final type in sessionTypes)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TvFocusFrame(
                    radius: 8,
                    child: ChoiceChip(
                      label: Text(type.label),
                      selected: !_favoritesOnly && _sessionFilter == type,
                      showCheckmark: false,
                      backgroundColor: tokens.surface1,
                      selectedColor: tokens.accentSoft,
                      side: BorderSide(
                        color: (!_favoritesOnly && _sessionFilter == type)
                            ? tokens.accent.withValues(alpha: 0.65)
                            : tokens.hairline,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12.5,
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
                  radius: 8,
                  child: ChoiceChip(
                    label: Text(
                      '收藏 (${_replayService.repository.favoriteReplayIds.length})',
                    ),
                    selected: _favoritesOnly,
                    showCheckmark: false,
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.accentSoft,
                    side: BorderSide(
                      color: _favoritesOnly
                          ? tokens.accent.withValues(alpha: 0.65)
                          : tokens.hairline,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12.5,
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
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.surface2,
                    labelStyle: TextStyle(
                      fontSize: 12,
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
                      backgroundColor: tokens.surface1,
                      selectedColor: tokens.surface2,
                      labelStyle: TextStyle(
                        fontSize: 12,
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
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.surface2,
                    labelStyle: TextStyle(
                      fontSize: 12,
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
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              children: [
                InputChip(
                  label: Text('分站筛选：$_gpFilter'),
                  onDeleted: () => setState(() => _gpFilter = ''),
                  backgroundColor: tokens.accentSoft,
                  labelStyle: TextStyle(
                    fontSize: 12,
                    color: tokens.accent,
                    fontWeight: FontWeight.w600,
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
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '继续观看 F1 回放',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: tokens.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final mins = entry.positionSeconds ~/ 60;
                final secs = entry.positionSeconds % 60;
                return SizedBox(
                  width: 260,
                  child: TvAction(
                    label: '继续观看 ${entry.item.title}',
                    radius: 10,
                    onPressed: () =>
                        _openReplay(entry.item, _replayService.items),
                    child: Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        canRequestFocus: !PlatformEnvironmentService.isTelevision,
                        onTap: () =>
                            _openReplay(entry.item, _replayService.items),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 84,
                                  height: 54,
                                  child: entry.item.coverUrl.isNotEmpty
                                      ? NetworkImgLayer(
                                          src: entry.item.coverUrl,
                                          width: 84,
                                          height: 54,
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
                                        fontWeight: FontWeight.w600,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '上次看到 $mins:${secs.toString().padLeft(2, '0')}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: tokens.accent,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    LinearProgressIndicator(
                                      value: entry.ratio,
                                      minHeight: 3,
                                      backgroundColor: tokens.surface2,
                                      color: tokens.accent,
                                      borderRadius: BorderRadius.circular(2),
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

  // === Tab 3: F1 赛季赛历 ===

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
          child: Row(
            children: [
              for (final y in seasons)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text('$y 赛季赛历'),
                    selected: _calendarSeason == y,
                    showCheckmark: false,
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.accentSoft,
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      color: _calendarSeason == y
                          ? tokens.accent
                          : tokens.textSecondary,
                      fontWeight: _calendarSeason == y
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                    onSelected: (_) {
                      setState(() => _calendarSeason = y);
                      unawaited(_scheduleService.ensureSeasonLoaded(y));
                    },
                  ),
                ),
              const Spacer(),
              Text(
                '显示为本机时间',
                style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
              ),
            ],
          ),
        ),
        Expanded(
          child: loading && races.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : races.isEmpty
              ? _buildEmptyState(
                  context,
                  tokens,
                  icon: Icons.calendar_today_outlined,
                  message:
                      _scheduleService.lastError ?? '暂未获取到 $_calendarSeason 赛季 F1 赛历。',
                  onRetry: () => unawaited(
                    _scheduleService.ensureSeasonLoaded(
                      _calendarSeason,
                      force: true,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                  itemCount: races.length,
                  itemBuilder: (context, index) {
                    final race = races[index];
                    final isLive = race.isLiveWeekend(now);
                    final isDone = race.isCompleted(now);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Material(
                        color: tokens.surface1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: isLive
                                ? tokens.accent.withValues(alpha: 0.75)
                                : tokens.hairline,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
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
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      'R${race.round.toString().padLeft(2, '0')}',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: isLive
                                            ? Colors.black
                                            : tokens.accent,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          race.raceNameZh,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall
                                              ?.copyWith(
                                                color: tokens.textPrimary,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                        Text(
                                          '${race.circuitName} · ${race.locality}, ${race.country}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (isDone)
                                    FilledButton.tonalIcon(
                                      onPressed: () =>
                                          _jumpToGrandPrixReplays(race),
                                      icon: const Icon(
                                        Icons.play_circle_outline_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('看回放'),
                                    )
                                  else
                                    OutlinedButton.icon(
                                      onPressed: () => setState(
                                        () => _section = _F1SubSection.live,
                                      ),
                                      icon: const Icon(
                                        Icons.live_tv_rounded,
                                        size: 16,
                                      ),
                                      label: Text(isLive ? '立即看直播' : '直播频道'),
                                    ),
                                ],
                              ),
                              if (race.sessions.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    for (final slot in race.sessions)
                                      _buildSessionSlotChip(tokens, slot),
                                  ],
                                ),
                              ],
                            ],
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
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isMain
              ? tokens.accent.withValues(alpha: 0.4)
              : tokens.hairline,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          color: isMain ? tokens.accent : tokens.textSecondary,
          fontWeight: isMain ? FontWeight.w600 : FontWeight.w400,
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: tokens.accent.withValues(alpha: 0.8)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(retryLabel),
                ),
                OutlinedButton.icon(
                  onPressed: () => context.pushNamed('/f1/sources'),
                  icon: const Icon(Icons.tune_rounded),
                  label: const Text('F1 源管理'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _F1LiveBroadcasterCard extends StatelessWidget {
  const _F1LiveBroadcasterCard({
    required this.broadcaster,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.currentProgram,
  });

  final F1LiveBroadcaster broadcaster;
  final String? currentProgram;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final channel = broadcaster.channel;
    final subtitle = (currentProgram != null && currentProgram!.isNotEmpty)
        ? '正在播出：$currentProgram'
        : broadcaster.roleTag;

    return TvAction(
      key: ValueKey('f1-live-${channel.id}'),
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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 60,
                  height: 46,
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(8),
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
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: tokens.accent,
                              ),
                            ),
                            Text(
                              'LIVE',
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.textSecondary,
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
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.accentSoft,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              broadcaster.regionLabel,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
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
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surface2,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: tokens.hairline),
                            ),
                            child: Text(
                              '${channel.lines.length} 条线路',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: tokens.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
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
                if (!PlatformEnvironmentService.isTelevision)
                  IconButton(
                    tooltip: isFavorite ? '取消收藏' : '收藏频道',
                    onPressed: onToggleFavorite,
                    icon: Icon(
                      isFavorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      color: isFavorite ? tokens.accent : tokens.textMuted,
                      size: 20,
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

class _F1ReplayCard extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final hasProgress = progress != null && progress!.positionSeconds >= 8;

    return TvAction(
      key: ValueKey('f1-replay-${item.id}'),
      label: item.title,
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
                      ColoredBox(
                        color: tokens.surface2,
                        child: Icon(
                          Icons.sports_motorsports_rounded,
                          size: 36,
                          color: tokens.accent.withValues(alpha: 0.7),
                        ),
                      ),
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          item.sessionType.label,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: item.sessionType == F1SessionType.race
                                ? tokens.accent
                                : Colors.white,
                          ),
                        ),
                      ),
                    ),
                    if (item.formattedDuration.isNotEmpty)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            item.formattedDuration,
                            style: const TextStyle(
                              fontSize: 10.5,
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
                          value: progress!.ratio,
                          minHeight: 3,
                          backgroundColor: Colors.black.withValues(alpha: 0.5),
                          color: tokens.accent,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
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
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w600,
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
                                  tooltip: isFavorite ? '取消收藏' : '收藏回放',
                                  onPressed: onToggleFavorite,
                                  icon: Icon(
                                    isFavorite
                                        ? Icons.bookmark_rounded
                                        : Icons.bookmark_border_rounded,
                                    size: 18,
                                    color: isFavorite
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
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surface2,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: tokens.hairline),
                            ),
                            child: Text(
                              item.source.label,
                              style: TextStyle(
                                fontSize: 10,
                                color: tokens.textSecondary,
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
    );
  }
}
