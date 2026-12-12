import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

typedef VideoPlayerLayout = ({bool fillsWindow, bool hasSidePanel});

/// Fullscreen fills the available window; rotation belongs to the OS.
class VideoPageLayout extends StatelessWidget {
  const VideoPageLayout({
    super.key,
    required this.fullscreen,
    required this.isPip,
    required this.playerBuilder,
    required this.tabs,
    this.sidePanel,
    this.playerAspectRatio = 16 / 9,
  });

  final bool fullscreen;
  final bool isPip;
  final Widget Function(BuildContext context, VideoPlayerLayout layout)
  playerBuilder;
  final Widget tabs;
  final Widget? sidePanel;
  final double playerAspectRatio;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fillsWindow =
            fullscreen || isPip || constraints.maxWidth > constraints.maxHeight;
        final hasSidePanel = fillsWindow && !isPip && sidePanel != null;
        return ColoredBox(
          color: fillsWindow ? Colors.black : tokens.canvas,
          child: SafeArea(
            top: !fillsWindow,
            bottom: !fillsWindow,
            left: !fillsWindow,
            right: !fillsWindow,
            child: Stack(
              alignment: Alignment.centerRight,
              children: [
                Column(
                  children: [
                    Flexible(
                      flex: fillsWindow ? 1 : 0,
                      child: SizedBox(
                        height: fillsWindow ? double.infinity : null,
                        width: double.infinity,
                        child: ColoredBox(
                          color: Colors.black,
                          child: AspectRatio(
                            aspectRatio: playerAspectRatio,
                            child: Builder(
                              builder: (context) => playerBuilder(context, (
                                fillsWindow: fillsWindow,
                                hasSidePanel: hasSidePanel,
                              )),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (!fillsWindow) ...[
                      Container(height: 1, color: tokens.hairline),
                      Expanded(child: tabs),
                    ],
                  ],
                ),
                if (hasSidePanel) sidePanel!,
              ],
            ),
          ),
        );
      },
    );
  }
}
