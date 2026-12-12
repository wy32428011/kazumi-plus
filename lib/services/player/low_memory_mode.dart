import 'package:kazumi/services/memory/app_memory_governor.dart';
import 'package:kazumi/services/storage/storage.dart';

enum LowMemoryMode {
  auto('auto'),
  always('always'),
  never('never');

  const LowMemoryMode(this._storageValue);

  final String _storageValue;

  static LowMemoryMode get current {
    return switch (GStorage.getSetting(SettingsKeys.lowMemoryPolicy)) {
      'always' => always,
      'never' => never,
      null =>
        (GStorage.getSetting(SettingsKeys.lowMemoryMode) == true)
            ? always
            : auto,
      _ => auto,
    };
  }

  static Stream<void> watch() => GStorage.watchSettings([
    SettingsKeys.lowMemoryPolicy,
    SettingsKeys.lowMemoryMode,
  ]);

  Future<void> save() =>
      GStorage.putSetting(SettingsKeys.lowMemoryPolicy, _storageValue);

  bool isEnabled({required bool isMetered, bool isLocalPlayback = false}) {
    return switch (this) {
      // 自动模式下，计费网络、Android TV 小内存电视盒子、移动设备（iOS/Android）
      // 或近期发生过系统内存压力告警时均自动启用受控内存缓冲，避免默认分配 320 MiB 纯内存缓存。
      auto =>
        !isLocalPlayback &&
            (isMetered ||
                AppMemoryGovernor.instance.currentTier !=
                    DeviceMemoryTier.desktop ||
                AppMemoryGovernor.instance.isUnderRecentMemoryPressure),
      always => true,
      never => false,
    };
  }
}
