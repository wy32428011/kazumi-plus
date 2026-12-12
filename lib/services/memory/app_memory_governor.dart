import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';

enum DeviceMemoryTier {
  /// Android TV / 电视盒子（常见 1~2 GB RAM，严控位图与后台缓存）。
  television,

  /// iOS / iPadOS 与 Android 手机平板（受系统 Jetsam / LMK 峰值约束）。
  mobile,

  /// Windows / macOS / Linux 桌面设备。
  desktop,
}

typedef MemoryTrimCallback = void Function({required bool aggressive});

/// 全局运行内存治理中枢（面向 Android TV 小内存盒子与 iOS Jetsam 防护）。
///
/// 统一协调三项运行期内存阀门：
/// 1. 按设备形态分级收紧 Flutter `ImageCache` 位图内存上限（替代默认 1000 张 / 100 MiB）；
/// 2. 进入视频播放态时自动卸荷后台海报墙已解码位图缓存，为 `libmpv` 与超分着色器腾出连续内存；
/// 3. 监听操作系统 `didHaveMemoryPressure` 低内存告警，联动排空非活跃频道列表与空闲 WebView。
class AppMemoryGovernor {
  AppMemoryGovernor._();

  static final AppMemoryGovernor instance = AppMemoryGovernor._();

  static const int _mib = 1024 * 1024;
  static const Duration _pressureWindow = Duration(minutes: 10);

  final Set<MemoryTrimCallback> _trimCallbacks = {};
  int _activePlaybackSessions = 0;
  DateTime? _lastMemoryPressureAt;
  DeviceMemoryTier? _tierOverrideForTesting;

  int get activePlaybackSessions => _activePlaybackSessions;
  bool get isInPlaybackMode => _activePlaybackSessions > 0;

  /// 系统近期（10 分钟内）是否触发过低内存告警。
  bool get isUnderRecentMemoryPressure {
    final ts = _lastMemoryPressureAt;
    if (ts == null) return false;
    final diff = DateTime.now().difference(ts);
    if (diff.isNegative) return false;
    return diff < _pressureWindow;
  }

  DeviceMemoryTier get currentTier {
    if (_tierOverrideForTesting != null) {
      return _tierOverrideForTesting!;
    }
    if (PlatformEnvironmentService.isTelevision) {
      return DeviceMemoryTier.television;
    }
    if (Platform.isIOS || Platform.isAndroid) {
      return DeviceMemoryTier.mobile;
    }
    return DeviceMemoryTier.desktop;
  }

  /// 首页频道容器最多同时保活的大厅页面数量（超出按 LRU 自动卸载并释放频道列表内存）。
  int get maxRetainedChannelTabs => switch (currentTier) {
    DeviceMemoryTier.television => 2,
    DeviceMemoryTier.mobile => 2,
    DeviceMemoryTier.desktop => 3,
  };

  ({int maxEntries, int maxBytes}) _browseImageQuota(DeviceMemoryTier tier) =>
      switch (tier) {
        DeviceMemoryTier.television => (maxEntries: 180, maxBytes: 28 * _mib),
        DeviceMemoryTier.mobile => (maxEntries: 260, maxBytes: 45 * _mib),
        DeviceMemoryTier.desktop => (maxEntries: 400, maxBytes: 64 * _mib),
      };

  ({int maxEntries, int maxBytes}) _playbackImageQuota(DeviceMemoryTier tier) =>
      switch (tier) {
        DeviceMemoryTier.television => (maxEntries: 40, maxBytes: 8 * _mib),
        DeviceMemoryTier.mobile => (maxEntries: 60, maxBytes: 12 * _mib),
        DeviceMemoryTier.desktop => (maxEntries: 120, maxBytes: 24 * _mib),
      };

  /// 应用启动时配置平台分级图片位图缓存上限。
  void configureForPlatform({DeviceMemoryTier? tierOverride}) {
    _tierOverrideForTesting = tierOverride;
    _applyImageCacheQuota(playback: isInPlaybackMode);
  }

  /// 注册可回收内存组件（各频道缓存服务、空闲嗅探 WebView 等）。
  VoidCallback registerTrimCallback(MemoryTrimCallback callback) {
    _trimCallbacks.add(callback);
    return () => _trimCallbacks.remove(callback);
  }

  /// 获取幂等播放内存租约：返回的释放闭包即使在异常回滚与 `dispose` 双重触发时也仅扣减一次计数，
  /// 100% 防止播放会话异常中断造成引用计数泄漏或重复扣减。
  VoidCallback acquirePlaybackLease() {
    enterPlaybackMode();
    var released = false;
    return () {
      if (released) return;
      released = true;
      exitPlaybackMode();
    };
  }

  /// 进入视频播放会话：清空后台海报墙位图缓存并收紧播放期图片配额，释放空闲重组件。
  void enterPlaybackMode() {
    _activePlaybackSessions++;
    if (_activePlaybackSessions == 1) {
      try {
        PaintingBinding.instance.imageCache.clear();
      } catch (_) {}
      _applyImageCacheQuota(playback: true);
      _notifyTrimCallbacks(aggressive: false);
    }
  }

  /// 退出视频播放会话：恢复浏览态图片缓存配额。
  void exitPlaybackMode() {
    if (_activePlaybackSessions <= 0) return;
    _activePlaybackSessions--;
    if (_activePlaybackSessions == 0) {
      _applyImageCacheQuota(playback: false);
    }
  }

  /// 响应系统级低内存警告（iOS Jetsam / Android onTrimMemory）。
  void handleSystemMemoryPressure({DateTime? now}) {
    _lastMemoryPressureAt = now ?? DateTime.now();
    KazumiLogger().w('MemoryGovernor: 收到系统内存压力告警，执行缓存回收');
    try {
      final cache = PaintingBinding.instance.imageCache;
      cache.clear();
    } catch (_) {}
    _notifyTrimCallbacks(aggressive: true);
  }

  @visibleForTesting
  void resetForTesting() {
    _activePlaybackSessions = 0;
    _lastMemoryPressureAt = null;
    _tierOverrideForTesting = null;
    _trimCallbacks.clear();
  }

  void _applyImageCacheQuota({required bool playback}) {
    try {
      final cache = PaintingBinding.instance.imageCache;
      final quota = playback
          ? _playbackImageQuota(currentTier)
          : _browseImageQuota(currentTier);
      cache.maximumSize = quota.maxEntries;
      cache.maximumSizeBytes = quota.maxBytes;
    } catch (_) {
      // 允许无 PaintingBinding 的纯 Dart 单元测试环境静默跳过。
    }
  }

  void _notifyTrimCallbacks({required bool aggressive}) {
    for (final callback in List<MemoryTrimCallback>.of(_trimCallbacks)) {
      try {
        callback(aggressive: aggressive);
      } catch (_) {}
    }
  }
}
