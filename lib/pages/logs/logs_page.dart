import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/error_widget.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({super.key});

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> {
  final List<String> _logLines = [];
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _filterController = TextEditingController();

  bool _isLoading = true;
  bool _hasError = false;
  String _fullContent = '';
  String _keyword = '';

  static const int _initialLoadCount = 80;
  static const int _loadMoreCount = 120;
  int _displayedLines = 0;
  List<String> _allLines = [];

  @override
  void initState() {
    super.initState();
    _loadLogs();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _filterController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!mounted ||
        _keyword.isNotEmpty ||
        _displayedLines >= _allLines.length) {
      return;
    }

    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.position.pixels;
    if (currentScroll >= maxScroll * 0.8) {
      _loadMoreLines();
    }
  }

  Future<void> _loadLogs() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      final file = await _getLogsFile();
      if (!mounted) return;

      if (await file.exists()) {
        final content = await file.readAsString();
        if (!mounted) return;

        _allLines = content
            .split('\n')
            .where((line) => line.trim().isNotEmpty)
            .toList();
        _fullContent = content;

        final initialCount = _allLines.length < _initialLoadCount
            ? _allLines.length
            : _initialLoadCount;

        setState(() {
          _logLines
            ..clear()
            ..addAll(_allLines.take(initialCount));
          _displayedLines = initialCount;
          _isLoading = false;
        });
      } else {
        setState(() {
          _logLines.clear();
          _allLines = [];
          _fullContent = '';
          _displayedLines = 0;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _isLoading = false;
      });
    }
  }

  void _loadMoreLines() {
    if (_displayedLines >= _allLines.length) return;
    Future.microtask(() {
      if (!mounted) return;
      final remainingLines = _allLines.length - _displayedLines;
      final linesToLoad = remainingLines < _loadMoreCount
          ? remainingLines
          : _loadMoreCount;
      final newLines = _allLines.skip(_displayedLines).take(linesToLoad);
      setState(() {
        _logLines.addAll(newLines);
        _displayedLines += linesToLoad;
      });
    });
  }

  Future<File> _getLogsFile() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/logs/kazumi_logs.log');
  }

  Future<void> _clearLogs() async {
    try {
      final file = await _getLogsFile();
      if (await file.exists()) {
        await file.writeAsString('');
      }
      if (!mounted) return;
      setState(() {
        _logLines.clear();
        _allLines.clear();
        _fullContent = '';
        _displayedLines = 0;
      });
      KazumiDialog.showToast(message: '日志已清空');
    } catch (e) {
      if (!mounted) return;
      KazumiDialog.showToast(message: '清空失败: $e');
    }
  }

  Future<void> _copyLogs() async {
    try {
      await Clipboard.setData(ClipboardData(text: _fullContent));
      if (!mounted) return;
      KazumiDialog.showToast(message: '已复制到剪贴板');
    } catch (e) {
      if (!mounted) return;
      KazumiDialog.showToast(message: '复制失败: $e');
    }
  }

  Color _lineColor(String line, KazumiThemeTokens tokens) {
    final upper = line.toUpperCase();
    if (upper.contains('[ERROR]') ||
        upper.contains(' ERROR ') ||
        upper.contains('EXCEPTION')) {
      return tokens.danger;
    }
    if (upper.contains('[WARN') || upper.contains(' WARNING ')) {
      return tokens.warning;
    }
    return tokens.textPrimary;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return SettingsDetailScaffold(
      title: const Text('日志'),
      actions: [
        IconButton(
          tooltip: '刷新日志',
          onPressed: _isLoading ? null : _loadLogs,
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
        IconButton(
          tooltip: '复制日志',
          onPressed: _fullContent.isEmpty ? null : _copyLogs,
          icon: const Icon(Icons.copy_rounded, size: 19),
        ),
        IconButton(
          tooltip: '清空日志',
          onPressed: _allLines.isEmpty ? null : _clearLogs,
          icon: Icon(
            Icons.delete_sweep_outlined,
            size: 20,
            color: _allLines.isEmpty ? null : tokens.danger,
          ),
        ),
        const SizedBox(width: 8),
      ],
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    if (_isLoading) {
      return const Center(child: LoadingIndicator());
    }

    if (_hasError) {
      return GeneralErrorWidget(
        title: '无法读取日志',
        errMsg: '请稍后重新加载。',
        icon: Icons.receipt_long_rounded,
        onRetry: _loadLogs,
      );
    }

    if (_allLines.isEmpty) {
      return const GeneralEmptyState(
        icon: Icons.receipt_long_rounded,
        title: '还没有日志记录',
      );
    }

    final query = _keyword.trim().toLowerCase();
    final visibleLines = query.isEmpty
        ? _logLines
        : _allLines
              .where((line) => line.toLowerCase().contains(query))
              .take(300)
              .toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _filterController,
                  onChanged: (value) => setState(() => _keyword = value),
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: '过滤日志关键字（如 Error、Danmaku、Rule）',
                    hintStyle: TextStyle(color: tokens.textMuted),
                    isDense: true,
                    filled: true,
                    fillColor: tokens.surface1,
                    prefixIcon: Icon(
                      Icons.manage_search_rounded,
                      size: 20,
                      color: tokens.textMuted,
                    ),
                    suffixIcon: _keyword.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除筛选',
                            onPressed: () {
                              _filterController.clear();
                              setState(() => _keyword = '');
                            },
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: tokens.textSecondary,
                            ),
                          ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: tokens.hairline),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: tokens.accent, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: tokens.surface1,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: tokens.hairline),
                ),
                child: Text(
                  query.isEmpty
                      ? '${_logLines.length}/${_allLines.length} 行'
                      : '${visibleLines.length} 命中',
                  style: textTheme.labelSmall?.copyWith(
                    color: tokens.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: tokens.surface1,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: tokens.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: visibleLines.isEmpty
                  ? Center(
                      child: Text(
                        '没有匹配该关键字的日志行',
                        style: textTheme.bodyMedium?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    )
                  : SelectionArea(
                      child: Scrollbar(
                        controller: _scrollController,
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(12),
                          itemCount: visibleLines.length,
                          itemBuilder: (context, index) {
                            final line = visibleLines[index];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 38,
                                    child: Text(
                                      '${index + 1}',
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11,
                                        color: tokens.textMuted,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      line,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                        height: 1.4,
                                        color: _lineColor(line, tokens),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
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
