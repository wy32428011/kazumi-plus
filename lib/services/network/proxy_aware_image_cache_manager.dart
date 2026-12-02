import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/io_client.dart';
import 'package:kazumi/services/network/bangumi_ech_image_service.dart';
import 'package:kazumi/services/network/image_acceleration.dart';
import 'package:kazumi/services/network/image_file_service.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/storage/storage.dart';

class ProxyAwareImageCacheManager extends CacheManager with ImageCacheManager {
  static final ProxyAwareImageCacheManager instance =
      ProxyAwareImageCacheManager._(
        ImageFileService(
          acceleration: () => ImageAcceleration.fromSetting(
            GStorage.getSetting(SettingsKeys.imageAcceleration),
          ),
          clientFactory: _createHttpClient,
          echService: BangumiEchImageService(
            proxyForUrl: ProxyRoutingService.proxyUriFor,
          ),
        ),
      );

  ProxyAwareImageCacheManager._(this._fileService)
    : super(Config(DefaultCacheManager.key, fileService: _fileService));

  final ImageFileService _fileService;

  void resetNetworkClients() => _fileService.resetNetworkClients();

  @override
  Future<void> dispose() async {
    _fileService.close();
    await super.dispose();
  }

  static IOClient _createHttpClient() {
    final client = HttpClient();
    client.findProxy = ProxyRoutingService.findProxyForUri;
    if (ProxyRoutingService.readSnapshot().isActive) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    return IOClient(client);
  }
}
