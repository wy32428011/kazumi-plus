import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 红果短剧聚合搜索页：并发检索全网已启用的公开无加密短剧源，支持红果真实热搜词与本机搜索历史。
class ShortDramaSearchPage extends StatefulWidget {
  const ShortDramaSearchPage({
    super.key,
    this.sourceService,
    this.catalogService,
  });

  final ShortDramaSourceService? sourceService;
  final HongguoCatalogService? catalogService;

  @override
  State<ShortDramaSearchPage> createState() => _ShortDramaSearchPageState();
}

class _ShortDramaSearchPageState extends State<ShortDramaSearchPage> {
  static const List<String> _fallbackGenres = [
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
  late final HongguoCatalogService? _catalogService =
      widget.catalogService ?? _tryInjectCatalog();
  final _controller = TextEditingController();

  bool _searching = false;
  bool _searched = false;
  List<ShortDramaItem> _results = const [];
  int _gen = 0;

  static HongguoCatalogService? _tryInjectCatalog() {
    try {
      return inject<HongguoCatalogService>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_sourceService.repository.tryEnsureInitialized());
    final catalog = _catalogService;
    if (catalog != null && catalog.itemsFor(HongguoBoard.hotSearch).isEmpty) {
      unawaited(catalog.ensureBoardLoaded(HongguoBoard.hotSearch));
    }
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
    unawaited(_sourceService.repository.addSearchHistory(q));
    final list = await _sourceService.searchDramas(q);
    if (!mounted || gen != _gen) return;
    setState(() {
      _results = list;
      _searching = false;
    });
  }

  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('清空搜索历史'),
        content: const Text('确定清空所有短剧搜索记录吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _sourceService.repository.clearSearchHistory();
    }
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
    final listenables = <Listenable>[
      _sourceService.repository,
      ?_catalogService,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final hotSearch = _catalogService?.hotSearchKeywords ?? const [];
        final hotTerms = hotSearch.isNotEmpty ? hotSearch : _fallbackGenres;
        final history = _sourceService.repository.searchHistory;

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
                    Icon(
                      hotSearch.isNotEmpty
                          ? Icons.local_fire_department_rounded
                          : Icons.label_outline_rounded,
                      size: 14,
                      color: hotSearch.isNotEmpty
                          ? tokens.accent
                          : tokens.textMuted,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      hotSearch.isNotEmpty ? '红果热搜：' : '热门题材：',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    for (final kw in hotTerms)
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
                    ? _buildIdleView(context, tokens, history)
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
                          final isXPath = item.tags.any(
                            (t) => t.toLowerCase().contains('xpath'),
                          );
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
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: tokens.textPrimary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (item.episodeCount != null &&
                                        item.episodeCount! > 0) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: tokens.accentSoft,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          '${item.episodeCount}集',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: tokens.accent,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    [
                                      item.originLabel,
                                      isXPath ? '网页嗅探' : '直链源',
                                      if (item.heatText.isNotEmpty)
                                        item.heatText,
                                      ...item.tags
                                          .where(
                                            (t) => !t.toLowerCase().contains(
                                              'xpath',
                                            ),
                                          )
                                          .take(2),
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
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
      },
    );
  }

  Widget _buildIdleView(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<String> history,
  ) {
    if (history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.theaters_outlined, size: 42, color: tokens.textMuted),
              const SizedBox(height: 12),
              Text(
                '输入剧名按回车，全网短剧源并发检索免费全集。',
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            Icon(Icons.history_rounded, size: 16, color: tokens.textMuted),
            const SizedBox(width: 6),
            Text(
              '最近搜索',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => unawaited(_confirmClearHistory()),
              icon: const Icon(Icons.delete_outline_rounded, size: 15),
              label: const Text('清空', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final kw in history)
              TvFocusFrame(
                radius: 999,
                child: InputChip(
                  label: Text(kw),
                  shape: const StadiumBorder(),
                  backgroundColor: tokens.surface1,
                  side: BorderSide(color: tokens.hairline),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textPrimary,
                  ),
                  deleteIconColor: tokens.textMuted,
                  onPressed: () => _applyGenre(kw),
                  onDeleted: () =>
                      unawaited(_sourceService.repository.removeSearchHistory(kw)),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
