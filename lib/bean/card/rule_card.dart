import 'package:flutter/material.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class RuleCard extends StatefulWidget {
  const RuleCard({
    super.key,
    required this.title,
    this.tags = const [],
    this.caption,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.installed = false,
  });

  final String title;
  final List<Widget> tags;
  final String? caption;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final bool installed;

  @override
  State<RuleCard> createState() => _RuleCardState();
}

class _RuleCardState extends State<RuleCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final text = Theme.of(context).textTheme;
    final isDark = tokens.isDark;
    // Keep menu focus from activating the enclosing InkWell's highlight.
    final actions = widget.trailing == null
        ? null
        : Focus(
            parentNode: Focus.maybeOf(context, scopeOk: true),
            canRequestFocus: false,
            skipTraversal: true,
            child: widget.trailing!,
          );
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);

    final selected = widget.selected;
    final installed = widget.installed;
    const radius = 18.0;

    final card = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        selected: selected,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              gradient: selected
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        tokens.accent.withValues(
                          alpha: isDark ? 0.18 : 0.12,
                        ),
                        tokens.surface1,
                      ],
                    )
                  : (_hovered
                        ? LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [tokens.surface2, tokens.surface1],
                          )
                        : tokens.cardSheenGradient),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: selected
                    ? tokens.accent
                    : (_hovered
                          ? tokens.accentBorder
                          : tokens.hairline.withValues(
                              alpha: isDark ? 0.38 : 0.65,
                            )),
                width: selected ? 1.4 : (_hovered ? 1.0 : 0.8),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(radius),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(radius),
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final stacked =
                          constraints.maxWidth < 300 ||
                          MediaQuery.textScalerOf(context).scale(14) > 20;
                      final identity = Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AnimatedContainer(
                            duration: duration,
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: selected || installed
                                  ? tokens.accentSoft
                                  : tokens.surface2,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: selected || installed
                                    ? tokens.accentBorder.withValues(alpha: 0.7)
                                    : tokens.hairlineStrong.withValues(
                                        alpha: 0.5,
                                      ),
                                width: 0.8,
                              ),
                            ),
                            child: Icon(
                              selected
                                  ? Icons.check_rounded
                                  : (installed
                                        ? Icons.verified_rounded
                                        : Icons.extension_rounded),
                              size: 21,
                              color: selected || installed
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.title,
                                  style: text.titleMedium?.copyWith(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (widget.subtitle != null &&
                                    widget.subtitle!.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    widget.subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodySmall?.copyWith(
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                                if (widget.tags.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: widget.tags,
                                  ),
                                ],
                                if (widget.caption != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    widget.caption!,
                                    style: text.bodySmall?.copyWith(
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );
                      if (stacked) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            identity,
                            if (actions != null) ...[
                              const SizedBox(height: 8),
                              Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: actions,
                              ),
                            ],
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: identity),
                          if (actions != null) ...[
                            const SizedBox(width: 12),
                            actions,
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return TvFocusFrame(radius: radius, child: card);
  }
}

class RuleTag extends StatelessWidget {
  const RuleTag({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(
        color: foreground.withValues(alpha: 0.16),
        width: 0.8,
      ),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: foreground,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.15,
      ),
    ),
  );
}
