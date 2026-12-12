import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 直播频道毫秒级本地检索页（支持频道名、简写如 `cctv5`、`湖南`、分组及当前 EPG 节目检索）。
class LiveSearchPage extends StatefulWidget {
  const LiveSearchPage({super.key, this.sourceService});

  final LiveSourceService? sourceService;

  @override
  State<LiveSearchPage> createState() => _LiveSearchPageState();
}

class _LiveSearchPageState extends State<LiveSearchPage> {
  static const List<String> _quickKeywords = [
    'CCTV',
    '卫视',
    '体育',
    '新闻',
    '电影',
    '少儿',
  ];

  late final LiveSourceService _service =
      widget.sourceService ?? inject<LiveSourceService>();
  final _input = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_service.ensureReady());
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _applyKeyword(String keyword) {
    _input.text = keyword;
    _input.selection = TextSelection.collapsed(offset: keyword.length);
    setState(() => _query = keyword);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;

    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: SysAppBar(
        title: const Text('搜索直播频道'),
        actions: [
          IconButton(
            tooltip: '直播源管理',
            onPressed: () => context.pushNamed('/live/sources'),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([
          _service,
          _service.repository,
          _service.epgService,
        ]),
        builder: (context, _) {
          final results = _service.searchChannels(_query);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: isTv
                    ? TvSearchBox(
                        controller: _input,
                        autofocus: true,
                        hint: '输入台名、简写（如 cctv5、湖南）或正在播出的节目…',
                        onSubmitted: (value) => setState(() => _query = value),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: tokens.surface1,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: tokens.hairline),
                        ),
                        child: TextField(
                          controller: _input,
                          autofocus: true,
                          style: TextStyle(color: tokens.textPrimary),
                          decoration: InputDecoration(
                            hintText: '输入台名、简写（如 cctv5、湖南）或正在播出的节目…',
                            hintStyle: TextStyle(color: tokens.textMuted),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: tokens.accent,
                            ),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清空',
                                    icon: Icon(
                                      Icons.clear_rounded,
                                      color: tokens.textSecondary,
                                    ),
                                    onPressed: () {
                                      _input.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                          ),
                          onChanged: (value) => setState(() => _query = value),
                        ),
                      ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  children: [
                    Text(
                      '快捷筛选：',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    for (final kw in _quickKeywords)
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
                            onPressed: () => _applyKeyword(kw),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: results.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.live_tv_outlined,
                                size: 42,
                                color: tokens.textMuted,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _service.channels.isEmpty
                                    ? '暂无已缓存的直播频道，请先刷新直播源。'
                                    : '未找到匹配的电视频道',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: tokens.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        itemCount: results.length,
                        itemBuilder: (context, index) {
                          final channel = results[index];
                          final prog = _service.epgService.currentProgram(
                            channel,
                          );
                          final isFav = _service.repository.isFavorite(
                            channel.id,
                          );
                          return Padding(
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
                                    horizontal: 14,
                                    vertical: 4,
                                  ),
                                  leading: Container(
                                    width: 52,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: tokens.surface2,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: tokens.hairline,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: channel.logoUrl.isNotEmpty
                                        ? Padding(
                                            padding: const EdgeInsets.all(3),
                                            child: NetworkImgLayer(
                                              src: channel.logoUrl,
                                              width: 44,
                                              height: 32,
                                              fit: BoxFit.contain,
                                              borderRadius: BorderRadius.zero,
                                            ),
                                          )
                                        : Text(
                                            channel.name.characters
                                                .take(2)
                                                .toString(),
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: tokens.accent,
                                            ),
                                          ),
                                  ),
                                  title: Text(
                                    channel.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    prog != null
                                        ? '${channel.group} · 正在播出：${prog.title}'
                                        : '${channel.group} · ${channel.lines.length} 条线路',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: tokens.surface2,
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                          border: Border.all(
                                            color: tokens.hairline,
                                          ),
                                        ),
                                        child: Text(
                                          '${channel.lines.length} 线',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                      if (!isTv)
                                        IconButton(
                                          tooltip: isFav ? '取消收藏' : '收藏频道',
                                          onPressed: () => unawaited(
                                            _service.repository.toggleFavorite(
                                              channel.id,
                                            ),
                                          ),
                                          icon: Icon(
                                            isFav
                                                ? Icons.star_rounded
                                                : Icons.star_outline_rounded,
                                            color: isFav
                                                ? tokens.accent
                                                : tokens.textMuted,
                                          ),
                                        ),
                                    ],
                                  ),
                                  onTap: () => context.pushNamed(
                                    '/live/play',
                                    arguments: LivePlaybackArgs(
                                      channelId: channel.id,
                                      groupName: '搜索结果',
                                      channels: results,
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
          );
        },
      ),
    );
  }
}
