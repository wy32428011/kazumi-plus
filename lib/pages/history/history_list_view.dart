import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/modules/history/history_module.dart';
import 'package:kazumi/pages/history/history_list_query.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class HistoryListView extends StatefulWidget {
  const HistoryListView({
    super.key,
    required this.entries,
    required this.itemBuilder,
    this.editing = false,
  });

  final List<History> entries;
  final bool editing;
  final Widget Function(History history, BorderRadius borderRadius) itemBuilder;

  @override
  State<HistoryListView> createState() => _HistoryListViewState();
}

class _HistoryListViewState extends State<HistoryListView> {
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  final _scrollController = ScrollController();
  HistorySourceFilter _source = HistorySourceFilter.all;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _updateFilters(VoidCallback update) {
    setState(update);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _clearSearch() {
    _searchController.clear();
    _updateFilters(() => _query = '');
  }

  void _resetFilters() {
    _searchController.clear();
    _updateFilters(() {
      _query = '';
      _source = HistorySourceFilter.all;
    });
    _searchFocus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final groups = groupHistoryEntries(
      widget.entries,
      query: _query,
      source: _source,
    );
    final rows = <_HistoryListRow>[
      for (final group in groups) ...[
        _HistoryListRow(group),
        for (var index = 0; index < group.entries.length; index++)
          _HistoryListRow(group, entryIndex: index),
      ],
    ];
    final rowIndices = <Key, int>{
      for (var index = 0; index < rows.length; index++) rows[index].key: index,
    };
    final count = groups.fold<int>(
      0,
      (total, group) => total + group.entries.length,
    );
    final filtered =
        _query.trim().isNotEmpty || _source != HistorySourceFilter.all;
    final now = DateTime.now();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          _clearSearch();
          _searchFocus.unfocus();
        },
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final contentWidth = constraints.maxWidth.clamp(0.0, 980.0);
            final inset =
                (constraints.maxWidth - contentWidth) / 2 +
                (constraints.maxWidth < 600 ? 16.0 : 24.0);
            return Scrollbar(
              controller: _scrollController,
              child: CustomScrollView(
                key: const PageStorageKey('history-list'),
                controller: _scrollController,
                scrollBehavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (widget.entries.isNotEmpty || filtered)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(inset, 8, inset, 0),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextField(
                              controller: _searchController,
                              focusNode: _searchFocus,
                              textInputAction: TextInputAction.search,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: '搜索番剧、别名或来源',
                                hintStyle: TextStyle(color: tokens.textMuted),
                                isDense: true,
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 20,
                                  color: tokens.textMuted,
                                ),
                                suffixIcon: _query.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: '清除搜索',
                                        onPressed: _clearSearch,
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                filled: true,
                                fillColor: tokens.surface1,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: tokens.hairline,
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: tokens.accent,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                              onChanged: (value) =>
                                  _updateFilters(() => _query = value),
                              onSubmitted: (_) => _searchFocus.unfocus(),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                for (final source in HistorySourceFilter.values)
                                  _filter(source),
                                Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      widget.editing
                                          ? '共 $count 条 · 点按删除移除'
                                          : filtered
                                          ? '找到 $count 条记录'
                                          : '共 $count 条记录 · 最近优先',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: tokens.textMuted,
                                          ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  if (groups.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: _emptyState(filtered),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        inset,
                        0,
                        inset,
                        24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      sliver: SliverList.builder(
                        itemCount: rows.length,
                        findChildIndexCallback: (key) => rowIndices[key],
                        itemBuilder: (context, index) =>
                            _buildRow(context, rows[index], now),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, _HistoryListRow row, DateTime now) {
    final group = row.group;
    final entryIndex = row.entryIndex;
    final tokens = KazumiThemeTokens.of(context);
    if (entryIndex == null) {
      final theme = Theme.of(context);
      return Padding(
        key: row.key,
        padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
        child: Semantics(
          header: true,
          child: Row(
            children: [
              Container(
                width: 3,
                height: 15,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: Text(
                  group.label(now),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: tokens.surface1,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: tokens.hairline),
                ),
                child: Text(
                  '${group.entries.length} 条',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Padding(
      key: row.key,
      padding: const EdgeInsets.only(bottom: 8),
      child: widget.itemBuilder(
        group.entries[entryIndex],
        BorderRadius.circular(16),
      ),
    );
  }

  Widget _filter(HistorySourceFilter source) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final selected = _source == source;
    return TvFocusFrame(
      radius: 999,
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? tokens.accentSoft : tokens.surface1,
          shape: StadiumBorder(
            side: BorderSide(
              color: selected
                  ? tokens.accent.withValues(alpha: 0.55)
                  : tokens.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _updateFilters(() => _source = source),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (selected) ...[
                    Icon(Icons.check_rounded, size: 15, color: tokens.accent),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    source.label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? tokens.accent : tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState(bool filtered) {
    return GeneralEmptyState(
      icon: filtered ? Icons.search_off_rounded : Icons.history_rounded,
      title: filtered ? '没有找到相关记录' : '还没有观看记录',
      actions: [
        if (filtered)
          StateActionButton.tonal(
            onPressed: _resetFilters,
            text: '查看全部记录',
          ),
      ],
    );
  }
}

class _HistoryListRow {
  const _HistoryListRow(this.group, {this.entryIndex});

  final HistoryDateGroup group;
  final int? entryIndex;

  Key get key {
    final index = entryIndex;
    return index == null
        ? ValueKey(group.date)
        : ValueKey(group.entries[index].key);
  }
}
