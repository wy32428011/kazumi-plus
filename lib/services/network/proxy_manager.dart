import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/network/proxy_aware_image_cache_manager.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';

// WebView proxies are configured separately by their platform controllers.
class ProxyManager {
  ProxyManager._();

  static void applyProxy() {
    unawaited(applyProxyAsync());
  }

  static Future<void> applyProxyAsync() async {
    await ProxyRoutingService.syncRelayWithSettings();
    DioFactory.reset();
    _applyImageCacheManager();
    KazumiLogger().i('Proxy: 网络客户端配置已刷新');
  }

  static void clearProxy() {
    unawaited(clearProxyAsync());
  }

  static Future<void> clearProxyAsync() async {
    await ProxyRoutingService.syncRelayWithSettings();
    DioFactory.reset();
    _applyImageCacheManager();
    KazumiLogger().i('Proxy: 网络客户端代理已清除');
  }

  static void _applyImageCacheManager() {
    ProxyAwareImageCacheManager.instance.resetNetworkClients();
    CachedNetworkImageProvider.defaultCacheManager =
        ProxyAwareImageCacheManager.instance;
  }
}
