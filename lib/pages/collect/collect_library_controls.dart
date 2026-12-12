part of 'collect_library_view.dart';

class _CollectCategories extends StatelessWidget {
  const _CollectCategories({
    super.key,
    required this.controller,
    required this.count,
  });

  final TabController controller;
  final int Function(CollectType?) count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tokens.hairline),
      ),
      child: TabBar(
        key: const PageStorageKey('collect-filter-strip'),
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        dividerHeight: 0,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: tokens.accentSoft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.accent.withValues(alpha: 0.55)),
        ),
        labelColor: tokens.accent,
        unselectedLabelColor: tokens.textSecondary,
        labelStyle: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w500,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 2),
        splashBorderRadius: BorderRadius.circular(999),
        tabs: [
          for (final type in _collectCategories)
            Tab(
              height: 36,
              child: Semantics(
                label: '${type?.label ?? '全部'}，${count(type)} 部',
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(type?.label ?? '全部'),
                      if (count(type) > 0) ...[
                        const SizedBox(width: 5),
                        Text(
                          '${count(type)}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CollectLayoutSwitch extends StatelessWidget {
  const _CollectLayoutSwitch({required this.value, required this.onChanged});

  final CollectLayout value;
  final ValueChanged<CollectLayout> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final layout in [CollectLayout.cards, CollectLayout.list])
            Semantics(
              selected: value == layout,
              inMutuallyExclusiveGroup: true,
              child: Tooltip(
                message: '${layout.label}布局',
                child: InkWell(
                  borderRadius: BorderRadius.circular(9),
                  onTap: () => onChanged(layout),
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: value == layout
                          ? tokens.accentSoft
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                      border: value == layout
                          ? Border.all(
                              color: tokens.accent.withValues(alpha: 0.45),
                            )
                          : null,
                    ),
                    child: Icon(
                      layout == CollectLayout.list
                          ? Icons.view_list_rounded
                          : Icons.grid_view_rounded,
                      size: 18,
                      color: value == layout
                          ? tokens.accent
                          : tokens.textSecondary,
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

class _CollectSortMenu extends StatelessWidget {
  const _CollectSortMenu({
    required this.value,
    required this.showLabel,
    required this.onChanged,
  });

  final CollectSort value;
  final bool showLabel;
  final ValueChanged<CollectSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return KazumiMenuButton(
      menuChildren: [
        for (final sort in CollectSort.values)
          KazumiMenuItem(
            selected: value == sort,
            onPressed: () => onChanged(sort),
            label: sort.label,
          ),
      ],
      builder: (context, toggle) {
        return Tooltip(
          message: '排序：${value.label}',
          child: Material(
            color: tokens.surface1,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: tokens.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: toggle,
              child: SizedBox(
                height: 40,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: showLabel ? 12 : 10,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sort_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                      if (showLabel) ...[
                        const SizedBox(width: 6),
                        Text(
                          value.label,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: tokens.textPrimary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
