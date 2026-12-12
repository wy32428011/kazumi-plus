part of 'timeline_page.dart';

const _timelineOptionsTitle = '排序与筛选';

extension _TimelineSortLabel on TimelineSort {
  String get label => switch (this) {
    TimelineSort.popularity => '热度优先',
    TimelineSort.rating => '评分优先',
    TimelineSort.defaultOrder => '默认顺序',
  };
}

class _TimelineOptionsButton extends StatelessWidget {
  const _TimelineOptionsButton({
    required this.availableWidth,
    required this.sort,
    required this.filterCount,
    required this.onPressed,
  });

  final double availableWidth;
  final TimelineSort sort;
  final int filterCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final compact =
        availableWidth < scaler.scale(16) * 22 || scaler.scale(14) > 28;
    final hasFilter = filterCount > 0;
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 42)),
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: compact ? 12 : 14, vertical: 10),
      ),
      backgroundColor: WidgetStatePropertyAll(
        hasFilter ? tokens.accentSoft : tokens.surface1,
      ),
      foregroundColor: WidgetStatePropertyAll(
        hasFilter ? tokens.accent : tokens.textPrimary,
      ),
      side: WidgetStatePropertyAll(
        BorderSide(
          color: hasFilter
              ? tokens.accent.withValues(alpha: 0.65)
              : tokens.hairline,
        ),
      ),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
    );
    final summary =
        '${sort.label}，'
        '${hasFilter ? '已启用 $filterCount 项筛选' : '未启用筛选'}';
    final icon = Badge(
      backgroundColor: tokens.accent,
      textColor: tokens.onAccent,
      isLabelVisible: hasFilter,
      label: Text('$filterCount'),
      child: Icon(
        Icons.tune_rounded,
        size: 18,
        color: hasFilter ? tokens.accent : tokens.textSecondary,
      ),
    );
    return Semantics(
      label: _timelineOptionsTitle,
      value: summary,
      button: true,
      onTap: onPressed,
      excludeSemantics: true,
      child: Tooltip(
        message: '$_timelineOptionsTitle：$summary',
        child: compact
            ? OutlinedButton(style: style, onPressed: onPressed, child: icon)
            : OutlinedButton.icon(
                style: style,
                onPressed: onPressed,
                icon: icon,
                label: Text(
                  sort.label,
                  maxLines: 1,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
      ),
    );
  }
}

class _TimelineOptionsSheet extends StatelessWidget {
  const _TimelineOptionsSheet({required this.controller});

  final TimelineController controller;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Observer(
      builder: (context) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MaterialBottomSheetHeader(
              title: _timelineOptionsTitle,
              onClose: () => Navigator.of(context).pop(),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: materialBottomSheetContentPadding,
                children: [
                  ContentSection(
                    title: '排序',
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in TimelineSort.values)
                          ChoiceChip(
                            label: Text(option.label),
                            selected: controller.sort == option,
                            showCheckmark: false,
                            shape: const StadiumBorder(),
                            backgroundColor: tokens.surface2,
                            selectedColor: tokens.accentSoft,
                            side: BorderSide(
                              color: controller.sort == option
                                  ? tokens.accent.withValues(alpha: 0.68)
                                  : tokens.hairline,
                            ),
                            labelStyle: TextStyle(
                              fontWeight: controller.sort == option
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: controller.sort == option
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            onSelected: (_) => controller.changeSort(option),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  ContentSection.group(
                    title: '显示范围',
                    children: [
                      SwitchListTile(
                        title: const Text('隐藏看过的番剧'),
                        value: controller.notShowWatchedBangumis,
                        onChanged: controller.setNotShowWatchedBangumis,
                      ),
                      SwitchListTile(
                        title: const Text('隐藏抛弃的番剧'),
                        value: controller.notShowAbandonedBangumis,
                        onChanged: controller.setNotShowAbandonedBangumis,
                      ),
                      SwitchListTile(
                        title: const Text('只看正在追的番剧'),
                        value: controller.onlyShowWatchingBangumis,
                        onChanged: controller.setOnlyShowWatchingBangumis,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
