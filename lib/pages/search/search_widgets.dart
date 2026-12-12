part of 'search_page.dart';

const _searchSortLabels = {
  'heat': '热度',
  'rank': '排名',
  'score': '评分',
  'match': '匹配',
};

String _sortLabel(String sort) => _searchSortLabels[sort] ?? '热度';

String _filterSummary(SearchFilterState state) => [
  ...state.tags,
  if (state.season.isNotEmpty) state.season,
  if (state.season.isEmpty && state.dateRange != null)
    '${state.dateRange!.start} 至 ${state.dateRange!.end}',
  if (state.scoreRange?.isValid == true) '评分 ${state.scoreRange!.toToken()}',
  if (state.rankRange?.isValid == true) '排名 ${state.rankRange!.toToken()}',
  if (state.weekdays.isNotEmpty)
    '周${state.weekdays.map((day) => '一二三四五六日'[day - 1]).join('、')}',
].join(' · ');

String _readableQuery(String query) {
  final state = SearchParser(query).toFilterState();
  final summary = _filterSummary(state);
  return [
    if (state.keyword.isNotEmpty) state.keyword,
    if (state.id.isNotEmpty) '条目 ${state.id}',
    if (summary.isNotEmpty) summary,
    if (state.sort != 'heat') '${_sortLabel(state.sort)}排序',
  ].join(' · ');
}

class _SearchSortMenu extends StatelessWidget {
  const _SearchSortMenu({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return KazumiMenuButton(
      animated: true,
      menuChildren: [
        for (final sort in _searchSortLabels.entries)
          KazumiMenuItem(
            label: '按${sort.value}排序',
            selected: sort.key == value,
            onPressed: () => onChanged(sort.key),
          ),
      ],
      builder: (context, toggle) => Tooltip(
        message: '排序方式',
        child: Material(
          color: tokens.surface1,
          shape: StadiumBorder(side: BorderSide(color: tokens.hairline)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: toggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.sort_rounded, size: 15, color: tokens.accent),
                  const SizedBox(width: 5),
                  Text(
                    _sortLabel(value),
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 17,
                    color: tokens.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResultGrid extends StatelessWidget {
  const _SearchResultGrid({
    required this.items,
    required this.width,
    required this.showRating,
  });

  final List<BangumiItem> items;
  final double width;
  final bool showRating;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final titleStyle = textTheme.titleSmall!.copyWith(
      fontWeight: FontWeight.w600,
      height: 1.35,
    );

    double textHeight(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout();
      final height = painter.height.ceilToDouble();
      painter.dispose();
      return height;
    }

    final titleHeight = textHeight('番剧\n番剧', titleStyle);
    final metadataHeight = math.max(
      _SearchResultCard.ratingIconSize,
      textHeight('0.0 0000', textTheme.labelMedium!),
    );
    final columns = math.max(2, (width / 172).floor());
    final cardWidth = (width - (columns - 1) * 12) / columns;

    return SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: 12,
        mainAxisSpacing: 18,
        mainAxisExtent:
            cardWidth / _SearchResultCard.coverAspectRatio +
            titleHeight +
            metadataHeight +
            _SearchResultCard.titleSpacing +
            _SearchResultCard.metadataSpacing +
            6,
      ),
      itemCount: items.length,
      itemBuilder: (_, index) => _SearchResultCard(
        item: items[index],
        showRating: showRating,
        titleHeight: titleHeight,
        titleStyle: titleStyle,
      ),
    );
  }
}

class _SearchResultCard extends StatefulWidget {
  const _SearchResultCard({
    required this.item,
    required this.showRating,
    required this.titleHeight,
    required this.titleStyle,
  });

  static const coverAspectRatio = 0.7;
  static const titleSpacing = 8.0;
  static const metadataSpacing = 4.0;
  static const ratingIconSize = 13.0;

  final BangumiItem item;
  final bool showRating;
  final double titleHeight;
  final TextStyle titleStyle;

  @override
  State<_SearchResultCard> createState() => _SearchResultCardState();
}

class _SearchResultCardState extends State<_SearchResultCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final item = widget.item;
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    final year = item.airDate.length >= 4 ? item.airDate.substring(0, 4) : '';
    final hasScore = widget.showRating && item.ratingScore > 0;
    return TvAction(
      key: ValueKey('anime-search-${item.id}'),
      label: title,
      radius: 14,
      onPressed: () => context.pushNamed('/info/', arguments: item),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          type: MaterialType.transparency,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            canRequestFocus: !PlatformEnvironmentService.isTelevision,
            onTap: () => context.pushNamed('/info/', arguments: item),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    color: tokens.surface1,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _hovered
                          ? tokens.accent.withValues(alpha: 0.65)
                          : tokens.hairline,
                      width: _hovered ? 1.2 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: AspectRatio(
                    aspectRatio: _SearchResultCard.coverAspectRatio,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        LayoutBuilder(
                          builder: (_, constraints) => NetworkImgLayer(
                            src:
                                item.images['large'] ??
                                item.images['common'] ??
                                '',
                            width: constraints.maxWidth,
                            height: constraints.maxHeight,
                            borderRadius: BorderRadius.zero,
                          ),
                        ),
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 48,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Color(0xC8080A0F),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (hasScore)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xE00A0C10),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: KazumiThemeTokens.tungstenGold
                                      .withValues(alpha: 0.5),
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.star_rounded,
                                    size: 11,
                                    color: KazumiThemeTokens.tungstenGold,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    item.ratingScore.toStringAsFixed(1),
                                    style: const TextStyle(
                                      color: KazumiThemeTokens.tungstenGold,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: _SearchResultCard.titleSpacing),
                SizedBox(
                  height: widget.titleHeight,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: widget.titleStyle.copyWith(
                      color: _hovered ? tokens.accent : tokens.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: _SearchResultCard.metadataSpacing),
                Row(
                  children: [
                    if (item.rank > 0) ...[
                      Text(
                        '#${item.rank}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tokens.accent,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        year,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchLoadingState extends StatelessWidget {
  const _SearchLoadingState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
      child: Column(
        children: [
          const LoadingIndicator(size: 40),
          const SizedBox(height: 20),
          Semantics(
            liveRegion: true,
            child: Text(
              '正在搜索番剧',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
