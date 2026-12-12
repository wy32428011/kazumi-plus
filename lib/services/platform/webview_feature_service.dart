import 'dart:io';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';

class WebViewFeatureService {
  WebViewFeatureService._();

  static bool? _isDocumentStartScriptSupported;
  static bool? _probedAvailable;
  static Future<void>? _initFuture;

  static bool get isAvailable =>
      _probedAvailable ??
      (!Platform.isAndroid || PlatformEnvironmentService.androidWebViewAvailable);

  /// 只在需要网页解析时检查能力，直链播放不依赖 WebView，冷启动不预先唤醒系统 WebView 进程。
  static Future<void> ensureInitialized() {
    if (_probedAvailable != null) return Future.value();
    return _initFuture ??= initialize().whenComplete(() {
      _initFuture = null;
    });
  }

  static void requireAvailable() {
    if (!isAvailable) throw const WebViewUnavailableException();
  }

  static Future<void> initialize() async {
    if (!Platform.isAndroid) {
      _probedAvailable = true;
      return;
    }
    final packagePresent = PlatformEnvironmentService.androidWebViewAvailable;
    if (!packagePresent) {
      _probedAvailable = false;
      _isDocumentStartScriptSupported = false;
      return;
    }
    try {
      _isDocumentStartScriptSupported = await PlatformWebViewFeature.static()
          .isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
          .timeout(const Duration(seconds: 5));
      _probedAvailable = true;
    } catch (error) {
      // 缺少或禁用系统网页组件的电视仍应允许 API 与直链来源正常工作。
      _probedAvailable = false;
      _isDocumentStartScriptSupported = false;
      KazumiLogger().w('系统 WebView 不可用，保留直链播放能力', error: error);
    }
  }

  static bool get isDocumentStartScriptSupported =>
      _isDocumentStartScriptSupported ?? false;
}

class WebViewUnavailableException implements Exception {
  const WebViewUnavailableException();

  @override
  String toString() => '此设备没有可用的 WebView，此来源需要网页解析或验证，请更换直链来源。';
}
