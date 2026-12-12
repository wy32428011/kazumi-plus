import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

class PaletteCard extends StatefulWidget {
  final Color color;
  final bool selected;

  const PaletteCard({
    super.key,
    required this.color,
    required this.selected,
  });

  @override
  State<StatefulWidget> createState() => _PaletteCardState();
}

class _PaletteCardState extends State<PaletteCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final Hct hct = Hct.fromInt(widget.color.toARGB32());
    final primary = Color(Hct.from(hct.hue, 24.0, 88.0).toInt());
    final tertiary = Color(Hct.from(hct.hue + 48, 22.0, 82.0).toInt());
    final primaryContainer = Color(Hct.from(hct.hue, 36.0, 52.0).toInt());
    final checkbox = Color(Hct.from(hct.hue, 40.0, 38.0).toInt());

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        width: 72,
        height: 72,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: widget.selected
                ? tokens.accentSoft
                : (_hovered ? tokens.surface2 : tokens.surface1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: widget.selected
                  ? widget.color
                  : (_hovered ? tokens.hairlineStrong : tokens.hairline),
              width: widget.selected ? 1.8 : 1.0,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              ClipOval(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(child: ColoredBox(color: primary, child: const SizedBox.expand())),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(child: ColoredBox(color: tertiary, child: const SizedBox.expand())),
                          Expanded(
                            child: ColoredBox(
                              color: primaryContainer,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.selected)
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: checkbox,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.85),
                      width: 1.4,
                    ),
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
