import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 体育赛事直播搜索页：同时搜索实时赛程、单场赛事流与全品类体育频道。
class SportsLiveSearchPage extends StatefulWidget {
  const SportsLiveSearchPage({
    super.key,
    this.sourceService,
    this.scheduleService,
  });

  final SportsLiveSourceService? sourceService;
  final SportsLiveScheduleService? scheduleService;

  @override
  State<SportsLiveSearchPage> createState() => _SportsLiveSearchPageState();
}

class _SportsLiveSearchPageState extends State<SportsLiveSearchPage> {
  static const List<String> _hotLeagues = [
    'NBA',
    '英超',
    '欧冠',
    '西甲',
    'CCTV',
    'ESPN',
    '网球',
  ];

  late final SportsLiveSourceService _sourceService =
      widget.sourceService ?? inject<SportsLiveSourceService>();
  late final SportsLiveScheduleService _scheduleService =
      widget.scheduleService ?? inject<SportsLiveScheduleService>();
  final _controller = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_sourceService.ensureReady());
    unawaited(_scheduleService.ensureLoaded());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _applyHot(String kw) {
    _controller.text = kw;
    _controller.selection = TextSelection.collapsed(offset: kw.length);
    setState(() => _query = kw);
  }

  void _openMatch(SportsMatchItem match) {
    final candidates = _sourceService.matchChannelsForEvent(match);
    if (candidates.isEmpty) {
      KazumiDialog.showToast(message: '当前暂无可用直播信号，请先刷新源池');
      return;
    }
    context.pushNamed(
      '/sports-live/play',
      arguments: SportsLivePlaybackArgs(
        channelId: candidates.first.channel.id,
        channels: [for (final c in candidates) c.channel],
        matchContext: match,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;

    return ListenableBuilder(
      listenable: Listenable.merge([_sourceService, _scheduleService]),
      builder: (context, _) {
        final matchHits = _scheduleService.filterMatches(query: _query);
        final channelHits = _sourceService.search(_query);

        return Scaffold(
          backgroundColor: tokens.canvas,
          appBar: SysAppBar(
            title: const Text('搜索赛事与体育台'),
            actions: [
              IconButton(
                tooltip: '赛事源管理',
                onPressed: () => context.pushNamed('/sports-live/sources'),
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: isTv
                    ? TvSearchBox(
                        controller: _controller,
                        autofocus: true,
                        hint: '搜索赛事、球队或体育台（如：NBA / 英超 / CCTV5 / ESPN）…',
                        onSubmitted: (v) => setState(() => _query = v.trim()),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: tokens.surface1,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: tokens.hairline),
                        ),
                        child: TextField(
                          controller: _controller,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          style: TextStyle(color: tokens.textPrimary),
                          decoration: InputDecoration(
                            hintText: '搜索赛事、球队或体育台（如：NBA / 英超 / CCTV5 / ESPN）…',
                            hintStyle: TextStyle(color: tokens.textMuted),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: tokens.accent,
                            ),
                            suffixIcon: _controller.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空',
                                    onPressed: () {
                                      _controller.clear();
                                      setState(() => _query = '');
                                    },
                                    icon: Icon(
                                      Icons.clear_rounded,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                          ),
                          onChanged: (v) => setState(() => _query = v.trim()),
                          onSubmitted: (v) => setState(() => _query = v.trim()),
                        ),
                      ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Text(
                      '热门检索：',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    for (final kw in _hotLeagues)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: TvFocusFrame(
                          radius: 999,
                          child: ActionChip(
                            label: Text(kw),
                            shape: const StadiumBorder(),
                            backgroundColor:
                                _query.toUpperCase() == kw.toUpperCase()
                                ? tokens.accentSoft
                                : tokens.surface1,
                            side: BorderSide(
                              color: _query.toUpperCase() == kw.toUpperCase()
                                  ? tokens.accent.withValues(alpha: 0.65)
                                  : tokens.hairline,
                            ),
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _query.toUpperCase() == kw.toUpperCase()
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            onPressed: () => _applyHot(kw),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: [
                    if (matchHits.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '赛程匹配 (${matchHits.length})',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: tokens.accent,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ),
                      for (final m in matchHits.take(15))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TvFocusFrame(
                            radius: 12,
                            child: Material(
                              color: tokens.surface1,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: m.status == SportsMatchStatus.live
                                      ? tokens.accent.withValues(alpha: 0.65)
                                      : tokens.hairline,
                                ),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ListTile(
                                leading: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: m.status == SportsMatchStatus.live
                                        ? tokens.accentSoft
                                        : tokens.surface2,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    Icons.scoreboard_rounded,
                                    size: 20,
                                    color: m.status == SportsMatchStatus.live
                                        ? tokens.accent
                                        : tokens.textSecondary,
                                  ),
                                ),
                                title: Text(
                                  m.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  '${m.status.label} · ${m.sport.label} · ${m.leagueName} ${m.statusDetail}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                trailing: Icon(
                                  Icons.play_circle_fill_rounded,
                                  color: tokens.accent,
                                ),
                                onTap: () => _openMatch(m),
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                    ],
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _query.isEmpty
                            ? '全部体育信号 (${channelHits.length})'
                            : '频道与单场信号 (${channelHits.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.accent,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (channelHits.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        child: Center(
                          child: Text(
                            '未找到匹配的体育频道或直播流，请更换关键词。',
                            style: TextStyle(color: tokens.textSecondary),
                          ),
                        ),
                      )
                    else
                      for (final entry in channelHits.take(80))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TvFocusFrame(
                            radius: 12,
                            child: Material(
                              color: tokens.surface1,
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
                                        : tokens.surface2,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    entry.isEventStream
                                        ? Icons.bolt_rounded
                                        : Icons.live_tv_rounded,
                                    size: 20,
                                    color: tokens.accent,
                                  ),
                                ),
                                title: Text(
                                  entry.channel.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  '${entry.category.label} · ${entry.region.label} · ${entry.channel.lines.length} 条线路',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () => context.pushNamed(
                                  '/sports-live/play',
                                  arguments: SportsLivePlaybackArgs(
                                    channelId: entry.channel.id,
                                    channels: [
                                      for (final item in channelHits)
                                        item.channel,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
