import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/modules/search/plugin_search_module.dart';
import 'package:kazumi/pages/plugin_editor/catalog_rule_preview.dart';
import 'package:kazumi/pages/plugin_editor/rule_management_widgets.dart';
import 'package:kazumi/plugins/api_rule_config.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

const _h8 = SizedBox(height: 8.0);
const _h10 = SizedBox(height: 10.0);

class PluginTestPage extends StatefulWidget {
  const PluginTestPage({
    super.key,
    required this.plugin,
  });

  final Plugin plugin;

  @override
  State<PluginTestPage> createState() => _PluginTestPageState();
}

class _PluginTestPageState extends State<PluginTestPage> {
  late final Plugin plugin;
  final testKeywordController = TextEditingController();
  final searchRawScrollController = ScrollController();
  final chapterScrollController = ScrollController();
  final fragmentScrollController = ScrollController();

  String searchRaw = '';
  String chapterRaw = '';
  PluginSearchResponse? searchRes;
  List<Road>? chapters;
  bool isTesting = false;
  bool _hasRun = false;
  int _runId = 0;
  String errorMsg = '';
  List<String> searchDiagnostics = [];
  List<String> chapterDiagnostics = [];
  final Map<int, String> _itemFragmentMap = {};
  int? _shownFragmentIndex;

  bool get _hasSearchRaw => searchRaw.isNotEmpty;
  bool get _hasSearchData => searchRes?.data.isNotEmpty ?? false;
  bool get _hasChapters => chapters?.isNotEmpty ?? false;
  bool get _needChapterParse =>
      plugin.chapterMode == RuleMode.api || plugin.chapterRoads.isNotEmpty;

  CancelToken? _testCancelToken;

  @override
  void initState() {
    super.initState();
    plugin = widget.plugin;
    testKeywordController.addListener(
      () => errorMsg.isNotEmpty ? setState(() => errorMsg = '') : null,
    );
  }

  @override
  void dispose() {
    _testCancelToken?.cancel();
    testKeywordController.dispose();
    searchRawScrollController.dispose();
    chapterScrollController.dispose();
    fragmentScrollController.dispose();
    super.dispose();
  }

  void _resetState() => setState(() {
    _runId++;
    isTesting = false;
    _hasRun = false;
    _testCancelToken?.cancel();
    _testCancelToken = null;
    searchRaw = '';
    chapterRaw = '';
    searchRes = null;
    chapters = null;
    errorMsg = '';
    searchDiagnostics = [];
    chapterDiagnostics = [];
    _itemFragmentMap.clear();
    _shownFragmentIndex = null;
  });

  void _toggleFragment(int index) => setState(
    () => _shownFragmentIndex = _shownFragmentIndex == index ? null : index,
  );

  Future<void> _startTest() async {
    if (isTesting) return;
    final keyword = testKeywordController.text.trim();
    if (keyword.isEmpty) {
      setState(() => errorMsg = '请输入作品名称作为测试关键词。');
      return;
    }
    _resetState();
    final runId = _runId;
    final cancelToken = _testCancelToken = CancelToken();
    setState(() {
      isTesting = true;
      _hasRun = true;
    });
    try {
      final searchTrace = await plugin.traceSearch(
        keyword,
        cancelToken: cancelToken,
      );
      if (!mounted || runId != _runId) return;
      setState(() {
        searchRaw = searchTrace.rawResponse;
        searchRes = searchTrace.response;
        searchDiagnostics = searchTrace.diagnostics;
        _itemFragmentMap.addAll(searchTrace.matchedFragments.asMap());
      });
      if (_hasSearchData && _needChapterParse) {
        final firstItem = searchRes!.data.first;
        if (firstItem.src.isNotEmpty) {
          final chapterTrace = await plugin.traceChapters(
            firstItem.src,
            cancelToken: cancelToken,
          );
          if (!mounted || runId != _runId) return;
          setState(() {
            chapterRaw = chapterTrace.rawResponse;
            chapters = chapterTrace.roads;
            chapterDiagnostics = chapterTrace.diagnostics;
          });
        }
      }
    } catch (error, stack) {
      if (!mounted || runId != _runId) return;
      KazumiLogger().e(
        'PluginTest: test failed',
        error: error,
        stackTrace: stack,
      );
      setState(() => errorMsg = error.toString());
    } finally {
      if (mounted && runId == _runId) setState(() => isTesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);

    return SettingsDetailScaffold(
      title: const Text('规则测试'),
      actions: [
        IconButton(
          onPressed: _resetState,
          icon: const Icon(Icons.restart_alt_rounded),
          tooltip: '重置测试',
        ),
        const SizedBox(width: 8),
      ],
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RulePageIntro(
                    title: plugin.name,
                    description: '一次测试，诊断搜索请求、结果解析与播放线路提取全链路。',
                    icon: Icons.science_outlined,
                  ),
                  const SizedBox(height: 16),
                  if (plugin.catalog != null) ...[
                    CatalogRulePreview(plugin: plugin),
                    const SizedBox(height: 16),
                  ],
                  RuleSection(
                    title: '测试基础搜索与选集',
                    description: '选集测试会自动选取第一条检索结果进行线路抽样。',
                    icon: Icons.manage_search_rounded,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(child: _buildKeywordInput(tokens)),
                            const SizedBox(width: 12),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: isTesting
                                    ? tokens.danger
                                    : tokens.accent,
                                foregroundColor: isTesting
                                    ? Colors.white
                                    : tokens.onAccent,
                                minimumSize: const Size(118, 44),
                              ),
                              onPressed: isTesting ? _resetState : _startTest,
                              icon: Icon(
                                isTesting
                                    ? Icons.stop_rounded
                                    : Icons.play_arrow_rounded,
                                size: 19,
                              ),
                              label: Text(isTesting ? '停止测试' : '开始测试'),
                            ),
                          ],
                        ),
                        if (isTesting) ...[
                          const SizedBox(height: 14),
                          LinearProgressIndicator(
                            minHeight: 3,
                            color: tokens.accent,
                            backgroundColor: tokens.surface2,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (errorMsg.isNotEmpty && !isTesting) ...[
                    const SizedBox(height: 14),
                    _buildErrorWidget(theme, tokens),
                  ],
                  const SizedBox(height: 16),
                  _buildExpansionTile(
                    theme: theme,
                    tokens: tokens,
                    number: 1,
                    title: '搜索请求',
                    subtitle: _getSearchSubtitle(),
                    completed: _hasSearchRaw,
                    expanded: false,
                    child: _buildSearchContent(theme, tokens),
                  ),
                  _h10,
                  _buildExpansionTile(
                    theme: theme,
                    tokens: tokens,
                    number: 2,
                    title: '结果解析',
                    subtitle: _getParseSubtitle(),
                    completed: _hasSearchData,
                    expanded: _hasSearchData,
                    child: _buildParseContent(theme, tokens),
                  ),
                  _h10,
                  _buildExpansionTile(
                    theme: theme,
                    tokens: tokens,
                    number: 3,
                    title: '播放线路',
                    subtitle: _getChapterSubtitle(),
                    completed: _hasChapters,
                    expanded: _hasChapters,
                    child: _buildChapterContent(theme, tokens),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpansionTile({
    required ThemeData theme,
    required KazumiThemeTokens tokens,
    required int number,
    required String title,
    required String subtitle,
    required bool completed,
    required bool expanded,
    required Widget child,
  }) {
    final failed =
        _hasRun &&
        !isTesting &&
        !completed &&
        switch (number) {
          1 => true,
          2 => _hasSearchRaw,
          _ => _hasSearchData && _needChapterParse,
        };
    final accent = completed
        ? tokens.healthy
        : failed
        ? tokens.danger
        : tokens.textSecondary;

    return Material(
      color: tokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: completed
              ? tokens.healthy.withValues(alpha: 0.35)
              : failed
              ? tokens.danger.withValues(alpha: 0.40)
              : tokens.hairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: ValueKey('$number-$_hasRun-$completed'),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        leading: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: (completed || failed)
                ? accent.withValues(alpha: 0.15)
                : tokens.surface2,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: completed
                ? Icon(Icons.check_rounded, size: 19, color: accent)
                : failed
                ? Icon(Icons.error_outline_rounded, size: 19, color: accent)
                : Text(
                    '$number',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: failed ? tokens.danger : tokens.textSecondary,
          ),
        ),
        initiallyExpanded: expanded,
        shape: const Border(),
        collapsedShape: const Border(),
        children: [child],
      ),
    );
  }

  Widget _buildKeywordInput(KazumiThemeTokens tokens) => TextField(
    controller: testKeywordController,
    decoration: ruleInputDecoration(
      context,
      label: '测试关键词',
      hint: '输入作品名称',
      prefix: Icon(Icons.search_rounded, color: tokens.textMuted),
    ),
    enabled: !isTesting,
    textInputAction: TextInputAction.search,
    onSubmitted: (_) => _startTest(),
  );

  Widget _buildErrorWidget(ThemeData theme, KazumiThemeTokens tokens) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: tokens.danger.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.danger.withValues(alpha: 0.45)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline_rounded, color: tokens.danger, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    errorMsg,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  _h8,
                  TextButton.icon(
                    onPressed: _startTest,
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.danger,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('重试测试'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _buildLoading(KazumiThemeTokens tokens) =>
      Center(child: LoadingIndicator(color: tokens.accent));

  Widget _buildEmpty(
    String text,
    ThemeData theme,
    KazumiThemeTokens tokens, {
    bool isError = false,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: isError ? tokens.danger : tokens.textSecondary,
        ),
      ),
    ),
  );

  String _getSearchSubtitle() {
    if (isTesting && !_hasSearchRaw) return '正在请求站点…';
    if (!_hasSearchRaw) return _hasRun ? '没有收到响应' : '等待开始';
    return '${plugin.searchMode == RuleMode.api ? 'JSON' : 'HTML'}长度：${searchRaw.length} 字符';
  }

  Widget _codePanel(
    String raw,
    ThemeData theme,
    KazumiThemeTokens tokens, {
    ScrollController? controller,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 14, right: 4, top: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '响应内容',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '复制响应内容',
                  onPressed: () async {
                    try {
                      await Clipboard.setData(ClipboardData(text: raw));
                      if (mounted) {
                        KazumiDialog.showToast(
                          context: context,
                          message: '已复制响应内容',
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        KazumiDialog.showToast(
                          context: context,
                          message: '复制失败，请重试',
                        );
                      }
                    }
                  },
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.hairline),
          SizedBox(
            height: 220,
            child: Scrollbar(
              controller: controller,
              child: SingleChildScrollView(
                controller: controller,
                padding: const EdgeInsets.all(14),
                child: SelectableText(
                  raw,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: tokens.textPrimary,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchContent(ThemeData theme, KazumiThemeTokens tokens) {
    if (isTesting && !_hasSearchRaw) return _buildLoading(tokens);
    if (!_hasSearchRaw) {
      return _buildEmpty('输入关键词后，点击「开始测试」。', theme, tokens);
    }
    return _codePanel(
      _formattedRaw(searchRaw, isJson: plugin.searchMode == RuleMode.api),
      theme,
      tokens,
      controller: searchRawScrollController,
    );
  }

  String _getParseSubtitle() {
    if (isTesting && !_hasSearchRaw) return '等待搜索响应';
    if (!_hasSearchRaw) return _hasRun ? '等待有效响应' : '等待开始';
    if (!_hasSearchData) return '未解析到结果';
    final skipped = searchDiagnostics.isEmpty
        ? ''
        : '，跳过 ${searchDiagnostics.length} 条';
    return '解析到 ${searchRes?.data.length ?? 0} 条结果$skipped';
  }

  Widget _buildParseContent(ThemeData theme, KazumiThemeTokens tokens) {
    if (isTesting && !_hasSearchRaw) return _buildLoading(tokens);
    if (!_hasSearchRaw) return _buildEmpty('请先完成搜索请求测试', theme, tokens);
    if (!_hasSearchData) {
      return _buildEmpty('未解析到搜索结果', theme, tokens, isError: true);
    }

    return Column(
      children: [
        _buildDiagnosticsWidget(searchDiagnostics, theme, tokens),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: searchRes!.data.length,
          itemBuilder: (_, i) =>
              _buildSearchItemCard(searchRes!.data[i], i, theme, tokens),
        ),
      ],
    );
  }

  Widget _buildDiagnosticsWidget(
    List<String> diagnostics,
    ThemeData theme,
    KazumiThemeTokens tokens,
  ) {
    if (diagnostics.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.warning.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: tokens.warning,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '部分节点被跳过（${diagnostics.length}）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.warning,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          _h8,
          ...diagnostics.map(
            (message) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: SelectableText(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchItemCard(
    SearchItem item,
    int i,
    ThemeData theme,
    KazumiThemeTokens tokens,
  ) {
    final isShowingFragment = _shownFragmentIndex == i;
    final fragment = _itemFragmentMap[i] ?? '无匹配片段';

    return Column(
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 8),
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${i + 1}. ${item.name}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: isTesting ? null : () => _toggleFragment(i),
                    icon: Icon(
                      isShowingFragment
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.code_rounded,
                      size: 18,
                      color: tokens.accent,
                    ),
                    tooltip: isShowingFragment ? '隐藏匹配片段' : '查看匹配片段',
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                item.src,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (isShowingFragment)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _codePanel(
              fragment,
              theme,
              tokens,
              controller: fragmentScrollController,
            ),
          ),
      ],
    );
  }

  String _getChapterSubtitle() {
    if (!_hasRun) return '等待开始';
    if (isTesting) return _hasSearchData ? '正在获取播放线路…' : '等待搜索结果';
    if (!_hasSearchData) return '等待有效搜索结果';
    if (!_needChapterParse) return '无需解析章节';
    if (chapters == null) return '未获取章节数据';
    final skipped = chapterDiagnostics.isEmpty
        ? ''
        : '，跳过 ${chapterDiagnostics.length} 条';
    return '获取到 ${chapters?.length ?? 0} 个播放线路$skipped';
  }

  Widget _buildChapterContent(ThemeData theme, KazumiThemeTokens tokens) {
    if (!_needChapterParse) return _buildEmpty('未填写章节规则', theme, tokens);
    if (isTesting) return _buildLoading(tokens);
    if (!_hasSearchData) return _buildEmpty('请先解析到有效结果', theme, tokens);
    if (chapters == null) {
      return _buildEmpty('未获取章节数据', theme, tokens, isError: true);
    }
    if (!_hasChapters) {
      return _buildEmpty('无可用章节', theme, tokens, isError: true);
    }

    return Column(
      children: [
        _buildDiagnosticsWidget(chapterDiagnostics, theme, tokens),
        if (chapterRaw.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _codePanel(
              _formattedRaw(
                chapterRaw,
                isJson: plugin.chapterMode == RuleMode.api,
              ),
              theme,
              tokens,
            ),
          ),
        SizedBox(
          height: 280,
          child: ListView.builder(
            controller: chapterScrollController,
            itemCount: chapters?.length ?? 0,
            itemBuilder: (_, i) =>
                _buildChapterCard(chapters![i], i, theme, tokens),
          ),
        ),
      ],
    );
  }

  String _formattedRaw(String raw, {required bool isJson}) {
    if (!isJson) return raw;
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }

  Widget _buildChapterCard(
    Road road,
    int i,
    ThemeData theme,
    KazumiThemeTokens tokens,
  ) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: tokens.surface2,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: tokens.hairline),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '播放线路 ${i + 1}：${road.name}',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${road.data.length} 集',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: tokens.accent,
                ),
              ),
            ),
          ],
        ),
        _h8,
        SizedBox(
          width: double.infinity,
          height: 116,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...road.identifier.asMap().entries.map(
                  (e) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SelectableText(
                      '${e.key + 1}. ${e.value}\n'
                      '${e.key < road.data.length ? road.data[e.key] : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
