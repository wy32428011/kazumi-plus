import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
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
    return ListenableBuilder(
      listenable: Listenable.merge([_sourceService, _scheduleService]),
      builder: (context, _) {
        final matchHits = _scheduleService.filterMatches(query: _query);
        final channelHits = _sourceService.search(_query);

        return Scaffold(
          backgroundColor: tokens.canvas,
          appBar: AppBar(
            backgroundColor: tokens.surface1,
            title: TextField(
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '搜索赛事、球队或体育台（如：NBA / 英超 / CCTV5 / ESPN）…',
                border: InputBorder.none,
                hintStyle: TextStyle(color: tokens.textMuted),
              ),
              style: TextStyle(color: tokens.textPrimary),
              onChanged: (v) => setState(() => _query = v.trim()),
              onSubmitted: (v) => setState(() => _query = v.trim()),
            ),
            actions: [
              if (_controller.text.isNotEmpty)
                IconButton(
                  tooltip: '清空',
                  onPressed: () {
                    _controller.clear();
                    setState(() => _query = '');
                  },
                  icon: const Icon(Icons.clear_rounded),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (matchHits.isNotEmpty) ...[
                Text(
                  '赛程匹配 (${matchHits.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                for (final m in matchHits.take(15))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      child: ListTile(
                        leading: Icon(
                          Icons.scoreboard_rounded,
                          color: m.status == SportsMatchStatus.live
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                        title: Text(
                          m.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w600,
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
                        trailing: const Icon(Icons.play_arrow_rounded),
                        onTap: () => _openMatch(m),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
              Text(
                _query.isEmpty
                    ? '全部体育信号 (${channelHits.length})'
                    : '频道与单场信号 (${channelHits.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (channelHits.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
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
                    child: Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      child: ListTile(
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
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${entry.category.label} · ${entry.region.label} · ${entry.channel.lines.length} 条线路',
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textSecondary,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => context.pushNamed(
                          '/sports-live/play',
                          arguments: SportsLivePlaybackArgs(
                            channelId: entry.channel.id,
                            channels: [
                              for (final item in channelHits) item.channel,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}
