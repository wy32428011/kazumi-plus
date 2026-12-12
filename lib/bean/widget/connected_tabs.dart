import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

const double _connectedGroupHeight = 42;
const double _connectedTrackInset = 3;
const double _connectedGroupGap = 3;

class ConnectedTabs extends StatelessWidget {
  const ConnectedTabs({
    super.key,
    required this.labels,
    this.controller,
    this.padding = EdgeInsets.zero,
  });

  final List<String> labels;
  final TabController? controller;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tabController = controller ?? DefaultTabController.of(context);
    assert(labels.isNotEmpty && labels.length == tabController.length);
    final tokens = KazumiThemeTokens.of(context);

    return Padding(
      padding: padding,
      child: Container(
        height: _connectedGroupHeight,
        padding: const EdgeInsets.all(_connectedTrackInset),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.hairline, width: 1),
        ),
        child: AnimatedBuilder(
          animation: tabController.animation!,
          builder: (context, _) {
            final position = tabController.animation!.value;
            return Row(
              children: [
                for (var index = 0; index < labels.length; index++) ...[
                  if (index != 0) const SizedBox(width: _connectedGroupGap),
                  Expanded(
                    child: _ConnectedSegment(
                      label: labels[index],
                      selection: (1 - (position - index).abs()).clamp(0.0, 1.0),
                      tokens: tokens,
                      onTap: () => tabController.animateTo(index),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ConnectedSegment extends StatefulWidget {
  const _ConnectedSegment({
    required this.label,
    required this.selection,
    required this.tokens,
    required this.onTap,
  });

  final String label;
  final double selection;
  final KazumiThemeTokens tokens;
  final VoidCallback onTap;

  @override
  State<_ConnectedSegment> createState() => _ConnectedSegmentState();
}

class _ConnectedSegmentState extends State<_ConnectedSegment> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = widget.tokens;
    final selection = widget.selection;
    final bgColor = Color.lerp(
      _hovered ? tokens.surface2 : Colors.transparent,
      tokens.accentSoft,
      selection,
    )!;
    final borderColor = Color.lerp(
      Colors.transparent,
      tokens.accentBorder,
      selection,
    )!;
    final textColor = Color.lerp(
      _hovered ? tokens.textPrimary : tokens.textSecondary,
      tokens.accent,
      selection,
    )!;

    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selection > 0.5,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: widget.onTap,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: textColor,
                      fontWeight: selection > 0.5
                          ? FontWeight.w700
                          : FontWeight.w500,
                      letterSpacing: 0.15,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
