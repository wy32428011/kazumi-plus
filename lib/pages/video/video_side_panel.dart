import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:kazumi/bean/widget/side_panel_transition.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class VideoSidePanel extends StatefulWidget {
  const VideoSidePanel({
    super.key,
    required this.fullscreen,
    required this.child,
    this.disableAnimations = false,
    this.onOpened,
    this.onClosed,
  });

  final bool fullscreen;
  final bool disableAnimations;
  final Widget child;
  final VoidCallback? onOpened;
  final VoidCallback? onClosed;

  @override
  State<VideoSidePanel> createState() => VideoSidePanelState();
}

class VideoSidePanelState extends State<VideoSidePanel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController(
    vsync: this,
    duration: SidePanelTransition.duration,
  );
  late final Animation<double> _opacity = _animation.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );

  bool get _isOpening =>
      _animation.status == AnimationStatus.forward ||
      _animation.status == AnimationStatus.completed;

  void toggle() {
    if (_isOpening) {
      close();
    } else {
      if (widget.disableAnimations) {
        _animation.value = 1;
      } else {
        _animation.forward();
      }
      widget.onOpened?.call();
    }
  }

  void close() {
    if (widget.disableAnimations) {
      _animation.value = 0;
    } else {
      _animation.reverse();
    }
    widget.onClosed?.call();
  }

  @override
  void didUpdateWidget(VideoSidePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reset before rendering the new mode to avoid a sidebar flash.
    if (oldWidget.fullscreen != widget.fullscreen) _animation.value = 0;
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: _animation,
        builder: (context, child) {
          if (_animation.isDismissed) return const SizedBox.shrink();
          return Stack(
            alignment: Alignment.centerRight,
            children: [
              FadeTransition(
                opacity: _opacity,
                child: GestureDetector(
                  onTap: close,
                  child: SizedBox.expand(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerRight,
                          end: Alignment.centerLeft,
                          colors: [
                            Colors.black.withValues(alpha: 0.64),
                            Colors.black.withValues(alpha: 0.32),
                            Colors.transparent,
                          ],
                          stops: const [0.0, 0.55, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SidePanelTransition(animation: _animation, child: child!),
            ],
          );
        },
        child: SizedBox(
          // Keep space outside the panel for dismissal.
          width: math.min(
            constraints.maxWidth * 0.9,
            (constraints.maxWidth / 3).clamp(336.0, 428.0),
          ),
          height: constraints.maxHeight,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              boxShadow: [
                BoxShadow(
                  color: Color(0x88000000),
                  blurRadius: 32,
                  offset: Offset(-10, 0),
                ),
              ],
            ),
            child: Material(
              color: tokens.surface1,
              shape: RoundedRectangleBorder(
                borderRadius: const BorderRadiusDirectional.only(
                  topStart: Radius.circular(22),
                  bottomStart: Radius.circular(22),
                ),
                side: BorderSide(color: tokens.hairline, width: 1),
              ),
              clipBehavior: Clip.antiAlias,
              // Consume the hidden status-bar inset for the entire overlay.
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                removeLeft: true,
                child: SafeArea(child: widget.child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
