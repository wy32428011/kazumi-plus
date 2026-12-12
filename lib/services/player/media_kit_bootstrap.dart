import 'package:media_kit/media_kit.dart';

/// `media_kit` / `libmpv` 按需幂等引导器。
///
/// 避免在 `main()` 首帧渲染前同步加载播放器原生动态库，改为首次创建播放器实例
/// 或首屏渲染稳定后的空闲时机按需初始化一次。
class MediaKitBootstrap {
  MediaKitBootstrap._();

  static bool _initialized = false;

  static bool get isInitialized => _initialized;

  static void ensureInitialized() {
    if (_initialized) return;
    MediaKit.ensureInitialized();
    _initialized = true;
  }
}
