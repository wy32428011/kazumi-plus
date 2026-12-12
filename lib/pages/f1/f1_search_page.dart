import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// F1 频道搜索页：同时搜索 F1 直播转播台与央视体育/B站历史赛事回放。
class F1SearchPage extends StatefulWidget {
  const F1SearchPage({
    super.key,
    this.liveService,
    this.replayService,
  });

  final F1LiveService? liveService;
  final F1ReplayService? replayService;

  @override
  State<F1SearchPage> createState() => _F1SearchPageState();
}

class _F1SearchPageState extends State<F1SearchPage> {
  static const List<String> _hotQueries = [
    '正赛',
    '排位赛',
    '冲刺赛',
    '中国',
    '摩纳哥',
    '银石',
    '五星体育',
  ];

  late final F1LiveService _liveService =
      widget.liveService ?? inject<F1LiveService>();
  late final F1ReplayService _replayService =
      widget.replayService ?? inject<F1ReplayService>();
  final _controller = TextEditingController();

  String _query = '';
  bool _searching = false;
  List<F1ReplayItem> _remoteReplays = const [];
  int _searchGen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_liveService.ensureReady());
    unawaited(_replayService.ensureReady());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submitSearch(String raw) async {
    final q = raw.trim();
    final gen = ++_searchGen;
    setState(() {
      _query = q;
      _searching = q.isNotEmpty;
    });
    if (q.isEmpty) {
      setState(() {
        _remoteReplays = const [];
        _searching = false;
      });
      return;
    }
    final list = await _replayService.searchRemote(q);
    if (!mounted || gen != _searchGen) return;
    setState(() {
      _remoteReplays = list;
      _searching = false;
    });
  }

  void _applyQuick(String kw) {
    _controller.text = kw;
    _controller.selection = TextSelection.collapsed(offset: kw.length);
    unawaited(_submitSearch(kw));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;

    return ListenableBuilder(
      listenable: Listenable.merge([_liveService, _replayService]),
      builder: (context, _) {
        final liveHits = _liveService.search(_query);
        final replayHits = _query.isEmpty
            ? _replayService.items.take(20).toList(growable: false)
            : (_remoteReplays.isNotEmpty
                  ? _remoteReplays
                  : _replayService.filterReplays(query: _query));

        return Scaffold(
          backgroundColor: tokens.canvas,
          appBar: SysAppBar(
            title: const Text('搜索 F1 直播与回放'),
            actions: [
              IconButton(
                tooltip: 'F1 源管理',
                onPressed: () => context.pushNamed('/f1/sources'),
                icon: const Icon(Icons.tune_rounded),
              ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_searching)
                LinearProgressIndicator(minHeight: 2, color: tokens.accent),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: isTv
                    ? TvSearchBox(
                        controller: _controller,
                        autofocus: true,
                        hint: '搜索分站、正赛、排位赛或直播台（如：卡塔尔 / 摩纳哥 / 五星）…',
                        onSubmitted: _submitSearch,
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
                            hintText: '搜索分站、正赛、排位赛或直播台（如：卡塔尔 / 摩纳哥 / 五星）…',
                            hintStyle: TextStyle(color: tokens.textMuted),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: tokens.accent,
                            ),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_controller.text.isNotEmpty)
                                  IconButton(
                                    tooltip: '清空',
                                    onPressed: () {
                                      _controller.clear();
                                      unawaited(_submitSearch(''));
                                    },
                                    icon: Icon(
                                      Icons.clear_rounded,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                IconButton(
                                  tooltip: '在线检索',
                                  onPressed: () => unawaited(
                                    _submitSearch(_controller.text),
                                  ),
                                  icon: Icon(
                                    Icons.arrow_forward_rounded,
                                    color: tokens.accent,
                                  ),
                                ),
                              ],
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                          ),
                          onChanged: (v) => setState(() => _query = v.trim()),
                          onSubmitted: _submitSearch,
                        ),
                      ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Text(
                      '快速检索：',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    for (final kw in _hotQueries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: TvFocusFrame(
                          radius: 999,
                          child: ActionChip(
                            label: Text(kw),
                            shape: const StadiumBorder(),
                            backgroundColor: _query == kw
                                ? tokens.accentSoft
                                : tokens.surface1,
                            side: BorderSide(
                              color: _query == kw
                                  ? tokens.accent.withValues(alpha: 0.65)
                                  : tokens.hairline,
                            ),
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _query == kw
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            onPressed: () => _applyQuick(kw),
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
                    if (liveHits.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'F1 直播频道 (${liveHits.length})',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: tokens.accent,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                      ),
                      for (final b in liveHits)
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
                                    color: tokens.accentSoft,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    Icons.live_tv_rounded,
                                    size: 20,
                                    color: tokens.accent,
                                  ),
                                ),
                                title: Text(
                                  b.channel.name,
                                  style: TextStyle(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  '${b.roleTag} · ${b.channel.lines.length} 条线路',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () => context.pushNamed(
                                  '/f1/live',
                                  arguments: F1LivePlaybackArgs(
                                    channelId: b.channel.id,
                                    channels: _liveService.channels,
                                  ),
                                ),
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
                            ? '最新 F1 赛事回放'
                            : 'F1 赛事回放结果 (${replayHits.length})',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.accent,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (replayHits.isEmpty && !_searching)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        child: Center(
                          child: Text(
                            '未找到匹配的 F1 回放，请按回车发起在线检索或更换关键词。',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.textSecondary),
                          ),
                        ),
                      )
                    else
                      for (final item in replayHits)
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
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: SizedBox(
                                    width: 76,
                                    height: 44,
                                    child: item.coverUrl.isNotEmpty
                                        ? NetworkImgLayer(
                                            src: item.coverUrl,
                                            width: 76,
                                            height: 44,
                                            borderRadius: BorderRadius.zero,
                                          )
                                        : ColoredBox(
                                            color: tokens.surface2,
                                            child: Icon(
                                              Icons.sports_motorsports_rounded,
                                              color: tokens.accent,
                                              size: 20,
                                            ),
                                          ),
                                  ),
                                ),
                                title: Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Text(
                                  [
                                    item.sessionType.label,
                                    if (item.formattedDuration.isNotEmpty)
                                      item.formattedDuration,
                                    item.source.label,
                                    item.publishedDateLabel,
                                  ].join(' · '),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () => context.pushNamed(
                                  '/f1/replay',
                                  arguments: F1ReplayPlaybackArgs(
                                    item: item,
                                    playlist: replayHits,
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
