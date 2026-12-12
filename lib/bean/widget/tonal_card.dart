import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

const double tonalCardRadius = 16;

class TonalCard extends StatelessWidget {
  const TonalCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.backgroundColor,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor,
        gradient: backgroundColor == null ? tokens.cardSheenGradient : null,
        borderRadius: BorderRadius.circular(tonalCardRadius),
        border: Border.all(color: borderColor ?? tokens.hairline, width: 1),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(tonalCardRadius),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}
