import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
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

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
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
      appBar: AppBar(
        backgroundColor: tokens.surface1,
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '搜索分站、正赛、排位赛或直播台（如：卡塔尔 / 摩纳哥 / 五星）…',
            border: InputBorder.none,
            hintStyle: TextStyle(color: tokens.textMuted),
          ),
          style: TextStyle(color: tokens.textPrimary),
          onChanged: (v) => setState(() => _query = v.trim()),
          onSubmitted: _submitSearch,
        ),
        actions: [
          if (_controller.text.isNotEmpty)
            IconButton(
              tooltip: '清空',
              onPressed: () {
                _controller.clear();
                unawaited(_submitSearch(''));
              },
              icon: const Icon(Icons.clear_rounded),
            ),
          IconButton(
            tooltip: '在线检索',
            onPressed: () => unawaited(_submitSearch(_controller.text)),
            icon: Icon(Icons.search_rounded, color: tokens.accent),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                if (liveHits.isNotEmpty) ...[
                  Text(
                    'F1 直播频道 (${liveHits.length})',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: tokens.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final b in liveHits)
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
                            Icons.live_tv_rounded,
                            color: tokens.accent,
                          ),
                          title: Text(
                            b.channel.name,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            '${b.roleTag} · ${b.channel.lines.length} 条线路',
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.textSecondary,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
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
                  const SizedBox(height: 12),
                ],
                Text(
                  _query.isEmpty
                      ? '最新 F1 赛事回放'
                      : 'F1 赛事回放结果 (${replayHits.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                if (replayHits.isEmpty && !_searching)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        '未找到匹配的 F1 回放，请按回车发起在线检索或更换关键词。',
                        style: TextStyle(color: tokens.textSecondary),
                      ),
                    ),
                  )
                else
                  for (final item in replayHits)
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
                            Icons.play_circle_outline_rounded,
                            color: tokens.accent,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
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
                          trailing: const Icon(Icons.chevron_right_rounded),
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
