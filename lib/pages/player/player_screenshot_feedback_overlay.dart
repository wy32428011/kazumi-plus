import 'package:flutter/material.dart';

class PlayerScreenshotFeedbackOverlay extends StatelessWidget {
  const PlayerScreenshotFeedbackOverlay({
    super.key,
    required this.animation,
  });

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, child) {
          final value = animation.value;
          if (value == 0.0) {
            return const SizedBox.shrink();
          }

          final dimOpacity =
              0.14 * _pulse(value, begin: 0.0, peak: 0.16, end: 0.60);
          final frameOpacity =
              0.92 *
              _interval(value, begin: 0.0, end: 0.14, curve: Curves.easeOut) *
              (1 -
                  _interval(
                    value,
                    begin: 0.56,
                    end: 1.0,
                    curve: Curves.easeOutCubic,
                  ));
          final frameProgress = _interval(
            value,
            begin: 0.0,
            end: 0.68,
            curve: Curves.easeOutCubic,
          );

          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: const Color(0xFFE5B45B).withValues(
                  alpha: dimOpacity * 0.22,
                ),
              ),
              ColoredBox(
                color: Colors.black.withValues(alpha: dimOpacity),
              ),
              CustomPaint(
                painter: _ScreenshotFramePainter(
                  opacity: frameOpacity,
                  progress: frameProgress,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static double _interval(
    double value, {
    required double begin,
    required double end,
    required Curve curve,
  }) {
    if (value <= begin) {
      return 0.0;
    }
    if (value >= end) {
      return 1.0;
    }
    return curve.transform((value - begin) / (end - begin));
  }

  static double _pulse(
    double value, {
    required double begin,
    required double peak,
    required double end,
  }) {
    if (value <= begin || value >= end) {
      return 0.0;
    }
    if (value <= peak) {
      return _interval(
        value,
        begin: begin,
        end: peak,
        curve: Curves.easeOutCubic,
      );
    }
    return 1 -
        _interval(
          value,
          begin: peak,
          end: end,
          curve: Curves.easeOutCubic,
        );
  }
}

class _ScreenshotFramePainter extends CustomPainter {
  const _ScreenshotFramePainter({
    required this.opacity,
    required this.progress,
  });

  final double opacity;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.0 || size.isEmpty) {
      return;
    }

    final horizontalInset = size.width * (0.052 + 0.024 * progress);
    final verticalInset = size.height * (0.072 + 0.028 * progress);
    final rect = Rect.fromLTRB(
      horizontalInset,
      verticalInset,
      size.width - horizontalInset,
      size.height - verticalInset,
    );

    final cornerLength = (rect.shortestSide * 0.12)
        .clamp(24.0, 56.0)
        .toDouble();
    final strokeWidth = (1.6 + 0.8 * (1 - progress)).clamp(1.6, 2.4);

    // Subtle amber outer framing halo (pure stroke, zero blur filter)
    final accentPaint = Paint()
      ..color = const Color(0xFFE5B45B).withValues(alpha: opacity * 0.65)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeWidth + 1.6;

    final mainPaint = Paint()
      ..color = Colors.white.withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeWidth;

    final path = Path()
      ..moveTo(rect.left, rect.top + cornerLength)
      ..lineTo(rect.left, rect.top)
      ..lineTo(rect.left + cornerLength, rect.top)
      ..moveTo(rect.right - cornerLength, rect.top)
      ..lineTo(rect.right, rect.top)
      ..lineTo(rect.right, rect.top + cornerLength)
      ..moveTo(rect.right, rect.bottom - cornerLength)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.right - cornerLength, rect.bottom)
      ..moveTo(rect.left + cornerLength, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..lineTo(rect.left, rect.bottom - cornerLength);

    canvas.drawPath(path, accentPaint);
    canvas.drawPath(path, mainPaint);

    // Cinema viewfinder center crosshair tick
    final center = rect.center;
    const crossSize = 7.0;
    final crossPaint = Paint()
      ..color = const Color(0xFFE5B45B).withValues(alpha: opacity * 0.72)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.3;
    canvas.drawLine(
      Offset(center.dx - crossSize, center.dy),
      Offset(center.dx + crossSize, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - crossSize),
      Offset(center.dx, center.dy + crossSize),
      crossPaint,
    );
  }

  @override
  bool shouldRepaint(_ScreenshotFramePainter oldDelegate) {
    return oldDelegate.opacity != opacity || oldDelegate.progress != progress;
  }
}
