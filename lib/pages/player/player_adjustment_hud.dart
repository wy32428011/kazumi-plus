import 'package:flutter/material.dart';
import 'package:kazumi/utils/format.dart';

/// 播放器悬浮仪表 HUD 曜石流光（Obsidian Cinema v2）调色板。
///
/// 严禁使用 BackdropFilter / ImageFilter.blur，防止视频层 Impeller 崩溃与低端设备掉帧。
class _HudObsidianPalette {
  static const Color surfaceTop = Color(0xF2161B26);
  static const Color surfaceBottom = Color(0xED0C0F16);
  static const Color trackBg = Color(0xFF232A38);
  static const Color hairline = Color(0xFF2A3242);
  static const Color amber = Color(0xFFE5B45B);
  static const Color amberSoft = Color(0x2EE5B45B);
  static const Color amberBorder = Color(0x7AE5B45B);
  static const Color onAmber = Color(0xFF110E08);
  static const Color brightnessAccent = Color(0xFFF3D28B);
  static const Color textPrimary = Color(0xFFF4F6FA);
  static const Color textSecondary = Color(0xFFA2ABB8);
  static const Color danger = Color(0xFFEF4444);
  static const Color dangerSoft = Color(0x2EEF4444);
  static const List<BoxShadow> elevationShadow = [
    BoxShadow(
      color: Color(0x78000000),
      blurRadius: 20,
      offset: Offset(0, 8),
    ),
  ];
}

enum PlayerAdjustmentHudType {
  brightness,
  volume,
}

class PlayerAdjustmentHud extends StatefulWidget {
  const PlayerAdjustmentHud({
    super.key,
    required this.visible,
    required this.type,
    required this.value,
    this.disableAnimations = false,
  });

  final bool visible;
  final PlayerAdjustmentHudType type;
  final double value;
  final bool disableAnimations;

  @override
  State<PlayerAdjustmentHud> createState() => _PlayerAdjustmentHudState();
}

class _PlayerAdjustmentHudState extends State<PlayerAdjustmentHud> {
  late PlayerAdjustmentHudType _displayType;
  late double _displayValue;
  bool _snapProgressOnNextBuild = false;

  @override
  void initState() {
    super.initState();
    _displayType = widget.type;
    _displayValue = widget.value;
  }

  @override
  void didUpdateWidget(covariant PlayerAdjustmentHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _displayType = widget.type;
      _displayValue = widget.value;
      if (!oldWidget.visible) {
        _snapProgressOnNextBuild = true;
      }
    }
  }

  double get _progress {
    return switch (_displayType) {
      PlayerAdjustmentHudType.brightness =>
        _displayValue.clamp(0.0, 1.0).toDouble(),
      PlayerAdjustmentHudType.volume =>
        (_displayValue / 100).clamp(0.0, 1.0).toDouble(),
    };
  }

  int get _percent => (_progress * 100).round();

  IconData get _icon {
    if (_displayType == PlayerAdjustmentHudType.brightness) {
      if (_percent <= 8) {
        return Icons.brightness_low_rounded;
      }
      if (_percent < 55) {
        return Icons.brightness_medium_rounded;
      }
      return Icons.brightness_high_rounded;
    }
    if (_percent <= 0) {
      return Icons.volume_off_rounded;
    }
    if (_percent < 45) {
      return Icons.volume_down_rounded;
    }
    return Icons.volume_up_rounded;
  }

  Color get _accentColor => switch (_displayType) {
    PlayerAdjustmentHudType.brightness => _HudObsidianPalette.brightnessAccent,
    PlayerAdjustmentHudType.volume => _HudObsidianPalette.amber,
  };

  @override
  Widget build(BuildContext context) {
    final accent = _accentColor;
    final isMutedVolume =
        _displayType == PlayerAdjustmentHudType.volume && _percent <= 0;
    final duration = widget.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 190);
    final snapProgress = _snapProgressOnNextBuild;
    if (snapProgress) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        setState(() {
          _snapProgressOnNextBuild = false;
        });
      });
    }

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: widget.visible ? 1 : 0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: AnimatedSlide(
          offset: widget.visible ? Offset.zero : const Offset(0, -0.16),
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: widget.visible ? 1 : 0.94,
            duration: duration,
            curve: Curves.easeOutBack,
            child: DecoratedBox(
              // Avoid BackdropFilter/ImageFilter.blur: it can trigger Impeller
              // native aborts when HUD saveLayers are drawn over video output.
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    _HudObsidianPalette.surfaceTop,
                    _HudObsidianPalette.surfaceBottom,
                  ],
                ),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _HudObsidianPalette.hairline,
                  width: 1,
                ),
                boxShadow: _HudObsidianPalette.elevationShadow,
              ),
              child: SizedBox(
                width: 232,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(7, 6, 12, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedContainer(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: isMutedVolume
                              ? _HudObsidianPalette.trackBg
                              : accent,
                          shape: BoxShape.circle,
                        ),
                        child: AnimatedSwitcher(
                          duration: duration,
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) {
                            return ScaleTransition(
                              scale: animation,
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            );
                          },
                          child: Icon(
                            _icon,
                            key: ValueKey(_icon),
                            color: isMutedVolume
                                ? _HudObsidianPalette.textSecondary
                                : _HudObsidianPalette.onAmber,
                            size: 17,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SliderTheme(
                          data: SliderThemeData(
                            trackHeight: 8,
                            activeTrackColor: accent,
                            inactiveTrackColor: _HudObsidianPalette.trackBg,
                            thumbColor: _HudObsidianPalette.textPrimary,
                            overlayShape: SliderComponentShape.noOverlay,
                            trackShape: const _HudSliderTrackShape(
                              outerRadius: 99,
                              innerRadius: 3,
                              thumbGap: 6,
                              edgeInset: 2,
                            ),
                            thumbShape: const _HudSliderThumbShape(
                              width: 3.5,
                              height: 16,
                              cornerRadius: 2,
                            ),
                            tickMarkShape: SliderTickMarkShape.noTickMark,
                            padding: EdgeInsets.zero,
                          ),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: _progress),
                            duration: widget.disableAnimations || snapProgress
                                ? Duration.zero
                                : const Duration(milliseconds: 150),
                            curve: Curves.easeOutCubic,
                            builder: (context, animatedProgress, child) {
                              return SizedBox(
                                height: 22,
                                child: Slider(
                                  value: animatedProgress,
                                  onChanged: (_) {},
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 38,
                        child: Text(
                          '$_percent%',
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: TextStyle(
                            color: isMutedVolume
                                ? _HudObsidianPalette.textSecondary
                                : _HudObsidianPalette.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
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

class _HudSliderTrackShape extends SliderTrackShape {
  const _HudSliderTrackShape({
    required this.outerRadius,
    required this.innerRadius,
    this.thumbGap = 10,
    this.edgeInset = 6,
  });

  final double outerRadius;
  final double innerRadius;
  final double thumbGap;
  final double edgeInset;

  Rect _baseTrackRect({
    required RenderBox parentBox,
    required Offset offset,
    required SliderThemeData sliderTheme,
    required bool isEnabled,
    required bool isDiscrete,
  }) {
    final thumbWidth =
        sliderTheme.thumbShape?.getPreferredSize(isEnabled, isDiscrete).width ??
        0;
    final trackHeight = sliderTheme.trackHeight ?? 0;
    final trackLeft = offset.dx + thumbWidth / 2;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackWidth = parentBox.size.width - thumbWidth;
    return Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight);
  }

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final baseTrackRect = _baseTrackRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );

    final safeInset = edgeInset.clamp(0.0, baseTrackRect.width / 2).toDouble();
    return Rect.fromLTRB(
      baseTrackRect.left + safeInset,
      baseTrackRect.top,
      baseTrackRect.right - safeInset,
      baseTrackRect.bottom,
    );
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final canvas = context.canvas;
    final baseTrackRect = _baseTrackRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final effectiveTrackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );

    final activeColor =
        ColorTween(
          begin: sliderTheme.disabledActiveTrackColor,
          end: sliderTheme.activeTrackColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;
    final inactiveColor =
        ColorTween(
          begin: sliderTheme.disabledInactiveTrackColor,
          end: sliderTheme.inactiveTrackColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;

    final thumbX = thumbCenter.dx.clamp(
      effectiveTrackRect.left,
      effectiveTrackRect.right,
    );
    var halfGap = thumbGap / 2;
    final leftRoom = thumbX - baseTrackRect.left;
    final rightRoom = baseTrackRect.right - thumbX;
    if (halfGap > leftRoom) {
      halfGap = leftRoom;
    }
    if (halfGap > rightRoom) {
      halfGap = rightRoom;
    }

    final leftEnd = (thumbX - halfGap).clamp(
      baseTrackRect.left,
      baseTrackRect.right,
    );
    final rightStart = (thumbX + halfGap).clamp(
      baseTrackRect.left,
      baseTrackRect.right,
    );

    final leftRect = Rect.fromLTRB(
      baseTrackRect.left,
      baseTrackRect.top,
      leftEnd,
      baseTrackRect.bottom,
    );
    final rightRect = Rect.fromLTRB(
      rightStart,
      baseTrackRect.top,
      baseTrackRect.right,
      baseTrackRect.bottom,
    );

    final leftColor = textDirection == TextDirection.ltr
        ? activeColor
        : inactiveColor;
    final rightColor = textDirection == TextDirection.ltr
        ? inactiveColor
        : activeColor;

    if (leftRect.width > 0) {
      _paintSegment(
        canvas: canvas,
        segmentRect: leftRect,
        color: leftColor,
        startRadius: outerRadius,
        endRadius: innerRadius,
        anchorToStart: true,
      );
    }

    if (rightRect.width > 0) {
      _paintSegment(
        canvas: canvas,
        segmentRect: rightRect,
        color: rightColor,
        startRadius: innerRadius,
        endRadius: outerRadius,
        anchorToStart: false,
      );
    }
  }

  void _paintSegment({
    required Canvas canvas,
    required Rect segmentRect,
    required Color color,
    required double startRadius,
    required double endRadius,
    required bool anchorToStart,
  }) {
    if (segmentRect.width <= 0) {
      return;
    }

    final minTemplateWidth = startRadius + endRadius;
    final templateWidth = segmentRect.width < minTemplateWidth
        ? minTemplateWidth
        : segmentRect.width;
    final templateRect = anchorToStart
        ? Rect.fromLTWH(
            segmentRect.left,
            segmentRect.top,
            templateWidth,
            segmentRect.height,
          )
        : Rect.fromLTWH(
            segmentRect.right - templateWidth,
            segmentRect.top,
            templateWidth,
            segmentRect.height,
          );

    canvas.save();
    canvas.clipRect(segmentRect);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        templateRect,
        topLeft: Radius.circular(startRadius),
        bottomLeft: Radius.circular(startRadius),
        topRight: Radius.circular(endRadius),
        bottomRight: Radius.circular(endRadius),
      ),
      Paint()..color = color,
    );
    canvas.restore();
  }
}

class _HudSliderThumbShape extends SliderComponentShape {
  const _HudSliderThumbShape({
    required this.width,
    required this.height,
    required this.cornerRadius,
  });

  final double width;
  final double height;
  final double cornerRadius;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) {
    return Size(width, height);
  }

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final thumbColor =
        ColorTween(
          begin: sliderTheme.disabledThumbColor,
          end: sliderTheme.thumbColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;
    final canvas = context.canvas;

    final thumbRect = Rect.fromCenter(
      center: center,
      width: width,
      height: height,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(thumbRect, Radius.circular(cornerRadius)),
      Paint()..color = thumbColor,
    );
  }
}

class PlayerSeekHud extends StatefulWidget {
  const PlayerSeekHud({
    super.key,
    required this.visible,
    required this.currentPosition,
    required this.playerPosition,
    required this.duration,
    required this.direction,
    this.cancelPending = false,
    this.disableAnimations = false,
  });

  final bool visible;
  final Duration currentPosition;
  final Duration playerPosition;
  final Duration duration;
  final int direction;
  final bool cancelPending;
  final bool disableAnimations;

  @override
  State<PlayerSeekHud> createState() => _PlayerSeekHudState();
}

class _PlayerSeekHudState extends State<PlayerSeekHud> {
  late Duration _displayCurrentPosition;
  late Duration _displayPlayerPosition;
  late Duration _displayDuration;
  late int _displayDirection;
  late bool _displayCancelPending;
  bool _snapProgressOnNextBuild = false;

  @override
  void initState() {
    super.initState();
    _displayCurrentPosition = widget.currentPosition;
    _displayPlayerPosition = widget.playerPosition;
    _displayDuration = widget.duration;
    _displayDirection = widget.direction;
    _displayCancelPending = widget.cancelPending;
  }

  @override
  void didUpdateWidget(covariant PlayerSeekHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _displayCurrentPosition = widget.currentPosition;
      _displayPlayerPosition = widget.playerPosition;
      _displayDuration = widget.duration;
      _displayDirection = widget.direction;
      _displayCancelPending = widget.cancelPending;
      if (!oldWidget.visible) {
        _snapProgressOnNextBuild = true;
      }
    }
  }

  int get _effectiveDirection {
    final positionDirection = _displayCurrentPosition.compareTo(
      _displayPlayerPosition,
    );
    if (positionDirection != 0) {
      return positionDirection;
    }
    return _displayDirection;
  }

  bool get _isForward => _effectiveDirection >= 0;

  String get _offsetText {
    final offsetMs =
        (_displayCurrentPosition.inMilliseconds -
                _displayPlayerPosition.inMilliseconds)
            .abs();
    final sign = _isForward ? '+' : '-';
    return '$sign${durationToString(Duration(milliseconds: offsetMs))}';
  }

  double get _progress {
    final durationMs = _displayDuration.inMilliseconds;
    if (durationMs <= 0) {
      return 0;
    }
    return (_displayCurrentPosition.inMilliseconds / durationMs)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final accent = _displayCancelPending
        ? _HudObsidianPalette.danger
        : _HudObsidianPalette.amber;
    final accentTint = _displayCancelPending
        ? _HudObsidianPalette.dangerSoft
        : _HudObsidianPalette.amberSoft;
    final duration = widget.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 190);
    final snapProgress = _snapProgressOnNextBuild;
    final icon = _displayCancelPending
        ? Icons.close_rounded
        : _isForward
        ? Icons.fast_forward_rounded
        : Icons.fast_rewind_rounded;

    if (snapProgress) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        setState(() {
          _snapProgressOnNextBuild = false;
        });
      });
    }

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: widget.visible ? 1 : 0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: AnimatedSlide(
          offset: widget.visible ? Offset.zero : const Offset(0, -0.16),
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: widget.visible ? 1 : 0.94,
            duration: duration,
            curve: Curves.easeOutBack,
            child: DecoratedBox(
              // Avoid BackdropFilter/ImageFilter.blur: it can trigger Impeller
              // native aborts when HUD saveLayers are drawn over video output.
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                boxShadow: _HudObsidianPalette.elevationShadow,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: 256,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        _HudObsidianPalette.surfaceTop,
                        _HudObsidianPalette.surfaceBottom,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: _displayCancelPending
                          ? _HudObsidianPalette.danger.withValues(alpha: 0.65)
                          : _HudObsidianPalette.amberBorder,
                    ),
                  ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(end: _progress),
                          duration: widget.disableAnimations || snapProgress
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          builder: (context, animatedProgress, child) {
                            return _SeekProgressBackground(
                              progress: animatedProgress,
                              fillColor: accentTint,
                              barColor: accent,
                            );
                          },
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 9, 12, 11),
                        child: Row(
                          children: [
                            AnimatedContainer(
                              duration: duration,
                              curve: Curves.easeOutCubic,
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                              child: AnimatedSwitcher(
                                duration: duration,
                                switchInCurve: Curves.easeOutBack,
                                switchOutCurve: Curves.easeInCubic,
                                transitionBuilder: (child, animation) {
                                  return ScaleTransition(
                                    scale: animation,
                                    child: FadeTransition(
                                      opacity: animation,
                                      child: child,
                                    ),
                                  );
                                },
                                child: Icon(
                                  icon,
                                  key: ValueKey(icon),
                                  color: _displayCancelPending
                                      ? Colors.white
                                      : _HudObsidianPalette.onAmber,
                                  size: 20,
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _displayCancelPending
                                        ? '松开取消'
                                        : _offsetText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: _displayCancelPending
                                          ? _HudObsidianPalette.danger
                                          : _HudObsidianPalette.amber,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _displayCancelPending
                                        ? '移回画面继续调整'
                                        : '${durationToString(_displayCurrentPosition)} / ${durationToString(_displayDuration)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: _HudObsidianPalette.textSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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

class _SeekProgressBackground extends StatelessWidget {
  const _SeekProgressBackground({
    required this.progress,
    required this.fillColor,
    required this.barColor,
  });

  final double progress;
  final Color fillColor;
  final Color barColor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final clamped = progress.clamp(0.0, 1.0);
        final width = constraints.maxWidth * clamped;
        return Stack(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Container(width: width, color: fillColor),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2.5,
              child: ColoredBox(
                color: _HudObsidianPalette.trackBg,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(width: width, color: barColor),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class PlayerSpeedHud extends StatefulWidget {
  const PlayerSpeedHud({
    super.key,
    required this.visible,
    required this.speed,
    this.disableAnimations = false,
  });

  final bool visible;
  final double speed;
  final bool disableAnimations;

  @override
  State<PlayerSpeedHud> createState() => _PlayerSpeedHudState();
}

class _PlayerSpeedHudState extends State<PlayerSpeedHud> {
  late double _displaySpeed;

  @override
  void initState() {
    super.initState();
    _displaySpeed = widget.speed;
  }

  @override
  void didUpdateWidget(covariant PlayerSpeedHud oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible) {
      _displaySpeed = widget.speed;
    }
  }

  String get _speedText => '${_displaySpeed.toStringAsFixed(1)}x';

  @override
  Widget build(BuildContext context) {
    final duration = widget.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 160);

    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: widget.visible ? 1 : 0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: AnimatedSlide(
          offset: widget.visible ? Offset.zero : const Offset(0, -0.14),
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: widget.visible ? 1 : 0.95,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: DecoratedBox(
              // Avoid BackdropFilter/ImageFilter.blur: it can trigger Impeller
              // native aborts when HUD saveLayers are drawn over video output.
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    _HudObsidianPalette.surfaceTop,
                    _HudObsidianPalette.surfaceBottom,
                  ],
                ),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _HudObsidianPalette.amberBorder,
                  width: 1,
                ),
                boxShadow: _HudObsidianPalette.elevationShadow,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(7, 5, 13, 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(
                        color: _HudObsidianPalette.amber,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.fast_forward_rounded,
                        color: _HudObsidianPalette.onAmber,
                        size: 15,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _speedText,
                      maxLines: 1,
                      style: const TextStyle(
                        color: _HudObsidianPalette.amber,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      '倍速中',
                      maxLines: 1,
                      style: TextStyle(
                        color: _HudObsidianPalette.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
