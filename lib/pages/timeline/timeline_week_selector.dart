part of 'timeline_page.dart';

class _TimelineWeekSelector extends StatelessWidget {
  const _TimelineWeekSelector({
    required this.counts,
    this.todayIndex,
    this.isLoading = false,
  });

  final List<int> counts;
  final int? todayIndex;
  final bool isLoading;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  static double heightFor(TextScaler scaler) =>
      42 + scaler.scale(20) + scaler.scale(16);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final minTabWidth = (scaler.scale(14) * 2 + 16).clamp(48.0, 112.0);
        final scrollable = constraints.maxWidth - 10 < minTabWidth * 7;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: tokens.hairline),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: TabBar(
              isScrollable: scrollable,
              tabAlignment: scrollable ? TabAlignment.start : TabAlignment.fill,
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    tokens.accent,
                    Color.lerp(tokens.accent, Colors.white, 0.12)!,
                  ],
                ),
                borderRadius: BorderRadius.circular(22),
              ),
              indicatorAnimation: TabIndicatorAnimation.elastic,
              labelColor: tokens.onAccent,
              unselectedLabelColor: tokens.textSecondary,
              labelPadding: const EdgeInsets.symmetric(horizontal: 4),
              labelStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
              unselectedLabelStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w500,
              ),
              overlayColor: WidgetStateProperty.resolveWith(
                (states) =>
                    states.contains(WidgetState.hovered) ||
                        states.contains(WidgetState.focused)
                    ? tokens.accent.withValues(alpha: 0.12)
                    : null,
              ),
              splashBorderRadius: BorderRadius.circular(22),
              tabs: [
                for (var day = 0; day < 7; day++)
                  Tab(
                    height: heightFor(scaler) - 8,
                    child: Semantics(
                      label:
                          '星期${_weekdays[day]}'
                          '${day == todayIndex ? '，今天' : ''}'
                          '${isLoading ? '，加载中' : '，${counts[day]}部'}',
                      excludeSemantics: true,
                      child: SizedBox(
                        width: scrollable ? minTabWidth : null,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              day == todayIndex ? '今天' : '周${_weekdays[day]}',
                              maxLines: 1,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              isLoading ? '—' : '${counts[day]}',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: theme.textTheme.labelSmall?.fontSize,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
