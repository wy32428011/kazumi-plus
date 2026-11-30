import 'dart:async';
import 'dart:math' as math;

import 'package:kazumi/pages/player/controller/player_super_resolution.dart';

/// 只比较同一档位下连续、完整的稳定播放窗口。
class EnhancementFrameDropMonitor {
  EnhancementFrameDropMonitor({
    required this.isTelevision,
    required this.mode,
    required this.readDroppedFrames,
    required this.readDelayedFrames,
    required this.onDowngrade,
  });

  final bool isTelevision;
  final SuperResolutionMode mode;
  final int Function() readDroppedFrames;
  final Future<int?> Function() readDelayedFrames;
  final void Function(SuperResolutionMode mode) onDowngrade;
  Timer? _timer;

  void update({
    required bool playing,
    required bool buffering,
    required bool enabled,
  }) {
    if (!playing || buffering || !enabled || mode == SuperResolutionMode.off) {
      stop();
      return;
    }
    if (_timer != null) return;

    final threshold = isTelevision ? 4 : 18;
    final interval = Duration(seconds: isTelevision ? 2 : 3);
    ({int tick, int dropped, int? delayed})? previous;
    var highWindows = 0;

    Future<void> sample(Timer timer) async {
      final tick = timer.tick;
      final dropped = readDroppedFrames();
      int? delayed;
      if (isTelevision) {
        try {
          final count = await readDelayedFrames();
          if (count != null && count >= 0) delayed = count;
        } catch (_) {
          // 部分 mpv 视频输出不提供延迟帧计数，仍可使用丢帧计数。
        }
      }
      if (!timer.isActive || timer.tick != tick) return;

      final last = previous;
      previous = (tick: tick, dropped: dropped, delayed: delayed);
      final lastDelayed = last?.delayed;
      final delayedDelta = delayed != null && lastDelayed != null
          ? delayed - lastDelayed
          : 0;
      if (last == null ||
          tick != last.tick + 1 ||
          dropped < last.dropped ||
          delayedDelta < 0) {
        highWindows = 0;
        return;
      }
      // 两个输出计数可能覆盖同一帧，取各自的窗口增量再比较。
      final delta = math.max(dropped - last.dropped, delayedDelta);
      highWindows = delta >= threshold ? highWindows + 1 : 0;
      final nextMode = evaluateAutoDowngradeMode(
        currentMode: mode,
        droppedDeltaInWindow: delta,
        consecutiveHighDropWindows: highWindows,
        autoDowngradeEnabled: true,
        dropThresholdPerWindow: threshold,
      );
      if (nextMode != null) {
        stop();
        onDowngrade(nextMode);
      }
    }

    final timer = _timer = Timer.periodic(interval, sample);
    unawaited(sample(timer)); // 从稳定播放的起点建立基线。
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
