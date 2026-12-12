import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class PlayerContentTabs extends StatelessWidget {
  const PlayerContentTabs({
    super.key,
    required this.controller,
    required this.onEpisodesSelected,
    this.showComments = true,
    this.tabLabels,
  });

  final TabController controller;
  final VoidCallback onEpisodesSelected;
  final bool showComments;
  final List<String>? tabLabels;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final tabHeight = (MediaQuery.textScalerOf(context).scale(13.5) * 1.45 + 14)
        .clamp(38.0, double.infinity);
    final labels = tabLabels ?? ['选集', if (showComments) '评论'];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surface1,
        border: Border(bottom: BorderSide(color: tokens.hairline, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surface2,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: tokens.hairline),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: TabBar(
              controller: controller,
              padding: EdgeInsets.zero,
              dividerHeight: 0,
              splashBorderRadius: BorderRadius.circular(9),
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: tokens.accent.withValues(alpha: 0.65),
                  width: 1,
                ),
              ),
              labelColor: tokens.accent,
              unselectedLabelColor: tokens.textSecondary,
              labelStyle: theme.textTheme.titleSmall?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: theme.textTheme.titleSmall?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
              labelPadding: const EdgeInsets.symmetric(horizontal: 6),
              onTap: (index) {
                if (index == 0) onEpisodesSelected();
              },
              tabs: [
                for (final label in labels) Tab(text: label, height: tabHeight),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
