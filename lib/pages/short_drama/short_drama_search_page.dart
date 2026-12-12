import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 红果短剧聚合搜索页：并发检索全网已启用的公开无加密短剧源。
class ShortDramaSearchPage extends StatefulWidget {
  const ShortDramaSearchPage({super.key, this.sourceService});

  final ShortDramaSourceService? sourceService;

  @override
  State<ShortDramaSearchPage> createState() => _ShortDramaSearchPageState();
}

class _ShortDramaSearchPageState extends State<ShortDramaSearchPage> {
  static const List<String> _hotGenres = [
    '闪婚',
    '重生',
    '古装',
    '逆袭',
    '穿越',
    '悬疑',
    '漫剧',
  ];

  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();
  final _controller = TextEditingController();

  bool _searching = false;
  bool _searched = false;
  List<ShortDramaItem> _results = const [];
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_sourceService.repository.tryEnsureInitialized());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit(String raw) async {
    final q = raw.trim();
    final gen = ++_gen;
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _searched = false;
        _results = const [];
      });
      return;
    }
    setState(() {
      _searching = true;
      _searched = true;
    });
    final list = await _sourceService.searchDramas(q);
    if (!mounted || gen != _gen) return;
    setState(() {
      _results = list;
      _searching = false;
    });
  }

  void _applyGenre(String kw) {
    _controller.text = kw;
    _controller.selection = TextSelection.collapsed(offset: kw.length);
    unawaited(_submit(kw));
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;

    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: SysAppBar(
        title: const Text('搜索红果短剧'),
        actions: [
          IconButton(
            tooltip: '短剧源管理',
            onPressed: () => context.pushNamed('/short-drama/sources'),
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
                    hint: '输入短剧剧名或关键词（如：闪婚 / 重生 / 古装）…',
                    onSubmitted: _submit,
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
                        hintText: '输入短剧剧名或关键词（如：闪婚 / 重生 / 古装）…',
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
                                  unawaited(_submit(''));
                                },
                                icon: Icon(
                                  Icons.clear_rounded,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            IconButton(
                              tooltip: '搜索',
                              onPressed: () =>
                                  unawaited(_submit(_controller.text)),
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
                      onChanged: (_) => setState(() {}),
                      onSubmitted: _submit,
                    ),
                  ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Text(
                  '热门题材：',
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                for (final kw in _hotGenres)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: TvFocusFrame(
                      radius: 999,
                      child: ActionChip(
                        label: Text(kw),
                        shape: const StadiumBorder(),
                        backgroundColor: _controller.text.trim() == kw
                            ? tokens.accentSoft
                            : tokens.surface1,
                        side: BorderSide(
                          color: _controller.text.trim() == kw
                              ? tokens.accent.withValues(alpha: 0.65)
                              : tokens.hairline,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _controller.text.trim() == kw
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                        onPressed: () => _applyGenre(kw),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: !_searched
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.theaters_outlined,
                            size: 42,
                            color: tokens.textMuted,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '输入剧名按回车，全网短剧源并发检索免费全集。',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: tokens.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  )
                : _results.isEmpty && !_searching
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '未检索到相关短剧，请尝试缩短关键词。',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: tokens.textSecondary),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                    itemCount: _results.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final item = _results[idx];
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
                                child: item.coverUrl.isNotEmpty
                                    ? NetworkImgLayer(
                                        src: item.coverUrl,
                                        width: 48,
                                        height: 64,
                                        borderRadius: BorderRadius.zero,
                                      )
                                    : ColoredBox(
                                        color: tokens.surface2,
                                        child: Icon(
                                          Icons.theaters_rounded,
                                          color: tokens.accent,
                                        ),
                                      ),
                              ),
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 3),
                              child: Text(
                                [
                                  item.originLabel,
                                  if (item.heatText.isNotEmpty) item.heatText,
                                  ...item.tags.take(2),
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.pushNamed(
                              '/short-drama/detail',
                              arguments: item,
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
}
