import 'dart:async';

/// 直播播中卡顿检测状态机：监听缓冲起止，在持续卡顿或短时频繁缓冲时触发自动换线。
class LiveStallDetector {
  LiveStallDetector({
    DateTime Function()? clock,
    this.continuousStallTimeout = const Duration(seconds: 6),
    this.rebufferingWindow = const Duration(seconds: 30),
    this.maxRebuffersInWindow = 3,
    this.minStallDuration = const Duration(milliseconds: 500),
    this.postReadyGracePeriod = const Duration(seconds: 3),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration continuousStallTimeout;
  final Duration rebufferingWindow;
  final int maxRebuffersInWindow;
  final Duration minStallDuration;
  final Duration postReadyGracePeriod;

  bool _active = false;
  bool _hasBackupLine = false;
  bool _currentlyBuffering = false;
  bool _currentlyPlaying = true;
  DateTime? _readyAt;
  DateTime? _bufferingStartedAt;
  final List<DateTime> _stallEnds = [];
  Timer? _continuousTimer;
  void Function(String reason)? _onStallTriggered;

  bool get isActive => _active;
  int get recentStallCount => _stallEnds.length;

  void startReady({
    required bool hasBackupLine,
    required void Function(String reason) onStallTriggered,
    bool initialBuffering = false,
    bool initialPlaying = true,
  }) {
    stop();
    _active = true;
    _hasBackupLine = hasBackupLine;
    _currentlyBuffering = initialBuffering;
    _currentlyPlaying = initialPlaying;
    _readyAt = _clock();
    _onStallTriggered = onStallTriggered;
  }

  void updateHasBackupLine(bool hasBackupLine) {
    _hasBackupLine = hasBackupLine;
    if (!hasBackupLine) {
      _continuousTimer?.cancel();
      _continuousTimer = null;
      _bufferingStartedAt = null;
    }
  }

  void onPlayingChanged(bool isPlaying) {
    _currentlyPlaying = isPlaying;
    if (!isPlaying) {
      _continuousTimer?.cancel();
      _continuousTimer = null;
      _bufferingStartedAt = null;
    }
  }

  void onBufferingChanged(bool isBuffering, {bool? isPlaying}) {
    if (isPlaying != null) {
      _currentlyPlaying = isPlaying;
    }
    if (!_active || !_hasBackupLine) {
      _currentlyBuffering = isBuffering;
      return;
    }

    final now = _clock();
    if (isBuffering) {
      _currentlyBuffering = true;
      if (!_currentlyPlaying) return;
      final readyAt = _readyAt;
      if (readyAt != null && now.difference(readyAt) < postReadyGracePeriod) {
        return;
      }
      if (_bufferingStartedAt != null) return;
      _bufferingStartedAt = now;
      _continuousTimer?.cancel();
      _continuousTimer = Timer(continuousStallTimeout, _handleContinuousTimeout);
      return;
    }

    // 结束缓冲：取消连续超时器并统计高频短卡顿。
    _currentlyBuffering = false;
    _continuousTimer?.cancel();
    _continuousTimer = null;
    final startedAt = _bufferingStartedAt;
    _bufferingStartedAt = null;
    if (startedAt == null || !_currentlyPlaying) return;

    final stallDuration = now.difference(startedAt);
    if (stallDuration < minStallDuration) return;

    _stallEnds.add(now);
    _stallEnds.removeWhere((ts) => now.difference(ts) > rebufferingWindow);
    if (_stallEnds.length >= maxRebuffersInWindow) {
      _trigger('当前线路频繁缓冲卡顿');
    }
  }

  void _handleContinuousTimeout() {
    if (!_active ||
        !_hasBackupLine ||
        !_currentlyBuffering ||
        !_currentlyPlaying ||
        _bufferingStartedAt == null) {
      return;
    }
    _trigger('播放持续卡顿（缓冲超时）');
  }

  void _trigger(String reason) {
    final cb = _onStallTriggered;
    stop();
    cb?.call(reason);
  }

  void stop() {
    _active = false;
    _currentlyBuffering = false;
    _bufferingStartedAt = null;
    _stallEnds.clear();
    _continuousTimer?.cancel();
    _continuousTimer = null;
    _onStallTriggered = null;
  }
}
