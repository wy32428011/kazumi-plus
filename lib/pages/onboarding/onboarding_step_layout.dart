import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// Keeps the rule catalog lazy within the responsive onboarding scroll surface.
class OnboardingStepLayout extends StatelessWidget {
  const OnboardingStepLayout({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    required Widget child,
  }) : _child = child,
       _slivers = null;

  const OnboardingStepLayout.slivers({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    required List<Widget> slivers,
  }) : _slivers = slivers,
       _child = null;

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? _child;
  final List<Widget>? _slivers;

  Widget _intro(
    BuildContext context, {
    required bool wide,
    bool compact = false,
  }) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);

    final titleWidget = Semantics(
      header: true,
      child: Text(
        title,
        style: (wide
                ? theme.textTheme.displaySmall
                : compact
                ? theme.textTheme.headlineSmall
                : theme.textTheme.headlineMedium)
            ?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
      ),
    );
    final description = subtitle == null
        ? null
        : Text(
            subtitle!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.textSecondary,
              height: 1.55,
            ),
          );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: SizedBox.square(
                dimension: 48,
                child: FittedBox(child: leading),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  titleWidget,
                  if (description != null) ...[
                    const SizedBox(height: 6),
                    description,
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: wide ? 0 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: leading),
          const SizedBox(height: 22),
          titleWidget,
          if (description != null) ...[
            const SizedBox(height: 10),
            description,
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide =
          constraints.maxWidth >= 840 &&
          constraints.maxHeight >= 480 &&
          MediaQuery.textScalerOf(context).scale(16) <= 24;
      final compact =
          constraints.maxHeight < 400 ||
          MediaQuery.textScalerOf(context).scale(16) > 24;
      final content = _slivers ?? [SliverToBoxAdapter(child: _child!)];
      final scrollView = CustomScrollView(
        key: PageStorageKey('onboarding-$title-$wide'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(0, 16, 0, 24),
            sliver: SliverMainAxisGroup(
              slivers: [
                if (!wide)
                  SliverToBoxAdapter(
                    child: _intro(context, wide: false, compact: compact),
                  ),
                ...content,
              ],
            ),
          ),
        ],
      );
      if (!wide) return scrollView;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: constraints.maxWidth * 0.34,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 32, bottom: 24),
              child: _intro(context, wide: true),
            ),
          ),
          const SizedBox(width: 44),
          Expanded(child: scrollView),
        ],
      );
    },
  );
}

enum OnboardingIconShape { sunny, cookie, clover, flower }

class OnboardingStepIcon extends StatelessWidget {
  const OnboardingStepIcon({
    super.key,
    required this.icon,
    this.shape = OnboardingIconShape.sunny,
  });

  final IconData icon;
  final OnboardingIconShape shape;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final tint = switch (shape) {
      OnboardingIconShape.sunny => tokens.accent,
      OnboardingIconShape.cookie => const Color(0xFF38BDF8),
      OnboardingIconShape.clover => tokens.healthy,
      OnboardingIconShape.flower => const Color(0xFFA78BFA),
    };

    return Container(
      width: 74,
      height: 74,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: tint.withValues(alpha: 0.28)),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: tint.withValues(alpha: 0.42)),
        ),
        child: Icon(icon, size: 30, color: tint),
      ),
    );
  }
}

class OnboardingHint extends StatelessWidget {
  const OnboardingHint({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: tokens.hairline),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, size: 18, color: tokens.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
