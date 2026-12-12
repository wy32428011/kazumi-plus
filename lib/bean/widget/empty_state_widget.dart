import 'package:flutter/material.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// Shrink-wraps in slivers and scrolls within bounded viewports.
class GeneralEmptyState extends StatelessWidget {
  const GeneralEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.actions = const [],
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final List<Widget> actions;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = theme.textTheme;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StateIconBadge(
          icon: icon,
          size: compact ? 52 : 76,
          iconSize: compact ? 26 : 34,
          backgroundColor: tokens.accentSoft,
          foregroundColor: tokens.accent,
        ),
        SizedBox(height: compact ? 14 : 20),
        Semantics(
          header: true,
          liveRegion: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: (compact ? textTheme.titleMedium : textTheme.titleLarge)
                ?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
        if (actions.isNotEmpty) ...[
          SizedBox(height: compact ? 14 : 22),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: actions,
          ),
        ],
      ],
    );

    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: compact
            ? const EdgeInsets.all(16)
            : const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: compact
              ? content
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 30,
                  ),
                  decoration: BoxDecoration(
                    gradient: tokens.cardSheenGradient,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: tokens.hairline, width: 1),
                  ),
                  child: content,
                ),
        ),
      ),
    );
  }
}
