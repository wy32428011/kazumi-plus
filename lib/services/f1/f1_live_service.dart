import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/f1/f1_channel_catalog.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/utils/async_single_flight.dart';

/// F1 专属直播聚合与订阅刷新服务。
///
/// 复用标准 M3U/TXT 解析器与 XMLTV 节目单服务，但仅保留 F1 赛事转播频道与自定义 F1 源，
/// 与通用电视直播频道完全隔离存储。
class F1LiveService extends ChangeNotifier {
  F1LiveService({
    F1Repository? repository,
    LiveEpgService? epgService,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? F1Repository.instance,
       _epgService = epgService,
       _textFetcher = textFetcher {
    _repository.addListener(_onRepositoryChanged);
  }

  static const Duration autoRefreshMaxAge = Duration(hours: 4);

  final F1Repository _repository;
  final LiveEpgService? _epgService;
  final Future<String> Function(String url)? _textFetcher;
  final AsyncSingleFlight<void> _refreshFlight = AsyncSingleFlight<void>();

  List<F1LiveBroadcaster> _broadcasters = const [];
  final Map<String, F1LiveBroadcaster> _byId = {};
  bool _loading = false;
  bool _cacheLoaded = false;
  String? _lastError;

  F1Repository get repository => _repository;
  LiveEpgService? get epgService => _epgService;
  List<F1LiveBroadcaster> get broadcasters => _broadcasters;
  List<LiveChannel> get channels => [
    for (final b in _broadcasters) b.channel,
  ];
  bool get loading => _loading;
  bool get cacheLoaded => _cacheLoaded;
  String? get lastError => _lastError;

  @override
  void dispose() {
    _repository.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  void _onRepositoryChanged() {
    if (_cacheLoaded) {
      _rebuildBroadcasters();
      notifyListeners();
    } else if (hasListeners && _repository.isInitialized) {
      loadFromCache();
    }
  }

  void loadFromCache() {
    _rebuildBroadcasters();
    _cacheLoaded = true;
    notifyListeners();
  }

  bool get needsInitialOrStaleRefresh {
    final enabledSubs = _repository.subscriptions
        .where((s) => s.enabled && !s.isLocalFile)
        .toList(growable: false);
    if (enabledSubs.isEmpty) return false;
    if (_broadcasters.isEmpty) return true;
    final now = DateTime.now();
    return enabledSubs.every((sub) {
      final updated = sub.lastUpdatedAt;
      return updated == null || now.difference(updated) > autoRefreshMaxAge;
    });
  }

  Future<void> ensureReady({bool forceRefresh = false}) async {
    await _repository.tryEnsureInitialized();
    if (!_cacheLoaded) {
      loadFromCache();
    }
    if (forceRefresh || needsInitialOrStaleRefresh) {
      await refreshAll(force: forceRefresh);
    } else if (_epgService != null) {
      unawaited(_epgService.ensureLoaded());
    }
  }

  void trimMemory() {
    if (_loading || (_broadcasters.isEmpty && !_cacheLoaded)) return;
    _broadcasters = const [];
    _byId.clear();
    _cacheLoaded = false;
    notifyListeners();
  }

  Future<void> refreshAll({bool force = false}) {
    return _refreshFlight.run(() async {
      await _repository.tryEnsureInitialized();
      final targets = _repository.subscriptions
          .where((s) => s.enabled && !s.isLocalFile)
          .toList(growable: false);
      if (targets.isEmpty) {
        _rebuildBroadcasters();
        _lastError = null;
        notifyListeners();
        return;
      }

      _loading = true;
      _lastError = null;
      notifyListeners();

      final errors = <String>[];
      var successCount = 0;

      try {
        const maxConcurrent = 3;
        for (var i = 0; i < targets.length; i += maxConcurrent) {
          final batch = targets.skip(i).take(maxConcurrent);
          final results = await Future.wait([
            for (final sub in batch) _refreshSingleInternal(sub),
          ]);
          for (final err in results) {
            if (err == null) {
              successCount++;
            } else {
              errors.add(err);
            }
          }
        }
        _rebuildBroadcasters();
        if (successCount == 0 && errors.isNotEmpty) {
          _lastError = errors.first;
        }
      } finally {
        _loading = false;
        _cacheLoaded = true;
        notifyListeners();
      }

      if (_epgService != null) {
        unawaited(_epgService.ensureLoaded(force: force));
      }
    });
  }

  Future<void> refreshSubscription(String subscriptionId) async {
    await _repository.tryEnsureInitialized();
    final sub = _repository.subscriptions
        .where((s) => s.id == subscriptionId)
        .firstOrNull;
    if (sub == null || sub.isLocalFile) return;
    _loading = true;
    notifyListeners();
    try {
      final err = await _refreshSingleInternal(sub);
      _rebuildBroadcasters();
      _lastError = err;
    } finally {
      _loading = false;
      _cacheLoaded = true;
      notifyListeners();
    }
  }

  Future<String?> _refreshSingleInternal(LiveSubscription sub) async {
    final urls = <String>[
      sub.url,
      ...sub.fallbackUrls,
    ].where((u) => u.trim().isNotEmpty).toList(growable: false);

    Object? lastErr;
    for (final url in urls) {
      try {
        final raw = await _fetchText(url);
        final parsed = LivePlaylistParser.parse(raw, format: sub.format);
        if (parsed.entries.isEmpty) {
          lastErr = const FormatException('未解析到有效直播频道');
          continue;
        }
        await _repository.savePlaylistCache(sub.id, raw);
        await _repository.upsertSubscription(
          sub.copyWith(
            lastUpdatedAt: DateTime.now(),
            clearLastError: true,
            cachedChannelCount: parsed.entries.length,
          ),
        );
        return null;
      } catch (error) {
        lastErr = error;
      }
    }

    final message = _describeFetchError(lastErr);
    await _repository.upsertSubscription(sub.copyWith(lastError: message));
    KazumiLogger().w('F1LiveService: 刷新订阅 ${sub.name} 失败', error: lastErr);
    return '${sub.name}: $message';
  }

  /// 添加自定义 F1 直播源（支持 M3U/TXT 订阅或单条直链 `.m3u8` / `.flv`）。
  Future<LiveSubscription> addCustomSource({
    required String name,
    required String url,
    LivePlaylistFormat format = LivePlaylistFormat.auto,
  }) async {
    final trimmedUrl = url.trim();
    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('请输入有效的 http/https 链接');
    }

    final displayName = name.trim().isEmpty ? uri.host : name.trim();
    String rawContent;
    int entryCount;
    var isLocal = false;

    final lowerPath = uri.path.toLowerCase();
    final looksLikeDirectStream =
        lowerPath.endsWith('.flv') ||
        lowerPath.endsWith('.ts') ||
        (lowerPath.endsWith('.m3u8') && !lowerPath.contains('all'));

    if (looksLikeDirectStream) {
      // 探测是否为播放列表还是直连流
      try {
        final body = await _fetchText(trimmedUrl);
        final parsed = LivePlaylistParser.parse(body, format: format);
        if (parsed.entries.isNotEmpty) {
          rawContent = body;
          entryCount = parsed.entries.length;
        } else {
          rawContent = '#EXTM3U\n#EXTINF:-1,$displayName\n$trimmedUrl\n';
          entryCount = 1;
          isLocal = true;
        }
      } catch (_) {
        rawContent = '#EXTM3U\n#EXTINF:-1,$displayName\n$trimmedUrl\n';
        entryCount = 1;
        isLocal = true;
      }
    } else {
      rawContent = await _fetchText(trimmedUrl);
      final parsed = LivePlaylistParser.parse(rawContent, format: format);
      if (parsed.entries.isEmpty) {
        throw const FormatException('该订阅链接未解析到任何有效频道');
      }
      entryCount = parsed.entries.length;
    }

    await _repository.tryEnsureInitialized();
    final sub = LiveSubscription(
      id: 'f1.custom.${DateTime.now().millisecondsSinceEpoch}',
      name: displayName,
      url: isLocal ? '' : trimmedUrl,
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: false,
      isLocalFile: isLocal,
      priority: 10 + _repository.subscriptions.length,
      lastUpdatedAt: DateTime.now(),
      cachedChannelCount: entryCount,
    );
    await _repository.savePlaylistCache(sub.id, rawContent);
    await _repository.upsertSubscription(sub);
    _rebuildBroadcasters();
    _cacheLoaded = true;
    notifyListeners();
    return sub;
  }

  Future<LiveSubscription> importLocalPlaylist({
    required String name,
    required String content,
    LivePlaylistFormat format = LivePlaylistFormat.auto,
  }) async {
    final parsed = LivePlaylistParser.parse(content, format: format);
    if (parsed.entries.isEmpty) {
      throw const FormatException('文本中未解析到任何可播放直播线路');
    }
    await _repository.tryEnsureInitialized();
    final sub = LiveSubscription(
      id: 'f1.local.${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? '自定义 F1 直播列表' : name.trim(),
      url: '',
      format: format,
      enabled: true,
      isPreset: false,
      isLocalFile: true,
      priority: 5 + _repository.subscriptions.length,
      lastUpdatedAt: DateTime.now(),
      cachedChannelCount: parsed.entries.length,
    );
    await _repository.savePlaylistCache(sub.id, content);
    await _repository.upsertSubscription(sub);
    _rebuildBroadcasters();
    _cacheLoaded = true;
    notifyListeners();
    return sub;
  }

  void _rebuildBroadcasters() {
    final sources =
        <({LiveSubscription subscription, ParsedLivePlaylist playlist})>[];

    for (final sub in _repository.subscriptions) {
      if (!sub.enabled) continue;
      final raw = _repository.cachedPlaylistText(sub.id);
      if (raw == null || raw.isEmpty) continue;
      final parsed = LivePlaylistParser.parse(raw, format: sub.format);
      sources.add((subscription: sub, playlist: parsed));
    }

    _broadcasters = F1ChannelCatalog.aggregate(
      sources: sources,
      isCoolingDown: (url) => _repository.isLineCoolingDown(url),
      latencyProvider: (url) => _repository.lineLatencyMs(url),
      throughputProvider: (url) => _repository.lineThroughputKbps(url),
      pinnedLineProvider: (channelId) => _repository.pinnedLineUrl(channelId),
    );
    _byId
      ..clear()
      ..addEntries(_broadcasters.map((b) => MapEntry(b.channel.id, b)));
  }

  void rebuildAggregation() {
    _rebuildBroadcasters();
    _cacheLoaded = true;
    notifyListeners();
  }

  F1LiveBroadcaster? broadcasterById(String id) => _byId[id];
  LiveChannel? channelById(String id) => _byId[id]?.channel;

  List<F1LiveBroadcaster> search(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return _broadcasters;
    return [
      for (final b in _broadcasters)
        if (b.channel.name.toLowerCase().contains(q) ||
            b.roleTag.toLowerCase().contains(q) ||
            b.regionLabel.toLowerCase().contains(q))
          b,
    ];
  }

  Future<String> _fetchText(String url) async {
    if (_textFetcher != null) {
      return _textFetcher(url);
    }
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    try {
      final resp = await dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'User-Agent': 'Mozilla/5.0'},
        ),
      );
      return resp.data ?? '';
    } finally {
      dio.close();
    }
  }

  static String _describeFetchError(Object? error) {
    if (error is DioException) {
      if (error.response?.statusCode != null) {
        return 'HTTP ${error.response!.statusCode}';
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return '请求超时';
      }
      if (error.error is SocketException) {
        return '网络连接失败';
      }
      return error.message ?? '网络请求失败';
    }
    if (error is FormatException) {
      return error.message;
    }
    return error?.toString() ?? '未知错误';
  }
}
