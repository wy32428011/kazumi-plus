import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/sports_live/sports_live_catalog.dart';
import 'package:kazumi/services/sports_live/sports_live_repository.dart';
import 'package:kazumi/utils/async_single_flight.dart';

/// 体育赛事直播多源聚合与订阅刷新服务。
class SportsLiveSourceService extends ChangeNotifier {
  SportsLiveSourceService({
    SportsLiveRepository? repository,
    LiveEpgService? epgService,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? SportsLiveRepository.instance,
       _epgService = epgService,
       _textFetcher = textFetcher {
    _repository.addListener(_onRepositoryChanged);
  }

  static const Duration autoRefreshMaxAge = Duration(hours: 4);

  final SportsLiveRepository _repository;
  final LiveEpgService? _epgService;
  final Future<String> Function(String url)? _textFetcher;
  final AsyncSingleFlight<void> _refreshFlight = AsyncSingleFlight<void>();

  List<SportsLiveChannelEntry> _entries = const [];
  final Map<String, SportsLiveChannelEntry> _byId = {};
  bool _loading = false;
  bool _cacheLoaded = false;
  String? _lastError;

  SportsLiveRepository get repository => _repository;
  LiveEpgService? get epgService => _epgService;
  List<SportsLiveChannelEntry> get entries => _entries;
  List<LiveChannel> get channels => [for (final item in _entries) item.channel];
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
      _rebuildEntries();
      notifyListeners();
    } else if (hasListeners && _repository.isInitialized) {
      loadFromCache();
    }
  }

  void loadFromCache() {
    _rebuildEntries();
    _cacheLoaded = true;
    notifyListeners();
  }

  bool get needsInitialOrStaleRefresh {
    final enabledSubs = _repository.subscriptions
        .where((s) => s.enabled && !s.isLocalFile)
        .toList(growable: false);
    if (enabledSubs.isEmpty) return false;
    if (_entries.isEmpty) return true;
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
    if (_loading || (_entries.isEmpty && !_cacheLoaded)) return;
    _entries = const [];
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
        _rebuildEntries();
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
        _rebuildEntries();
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
      _rebuildEntries();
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
    KazumiLogger().w(
      'SportsLiveSourceService: 刷新订阅 ${sub.name} 失败',
      error: lastErr,
    );
    return '${sub.name}: $message';
  }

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
      id: 'sl.custom.${DateTime.now().millisecondsSinceEpoch}',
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
    _rebuildEntries();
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
      id: 'sl.local.${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? '自定义体育直播列表' : name.trim(),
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
    _rebuildEntries();
    _cacheLoaded = true;
    notifyListeners();
    return sub;
  }

  void _rebuildEntries() {
    final sources =
        <({LiveSubscription subscription, ParsedLivePlaylist playlist})>[];

    for (final sub in _repository.subscriptions) {
      if (!sub.enabled) continue;
      final raw = _repository.cachedPlaylistText(sub.id);
      if (raw == null || raw.isEmpty) continue;
      final parsed = LivePlaylistParser.parse(raw, format: sub.format);
      sources.add((subscription: sub, playlist: parsed));
    }

    _entries = SportsLiveCatalog.aggregate(
      sources: sources,
      isCoolingDown: (url) => _repository.isLineCoolingDown(url),
      latencyProvider: (url) => _repository.lineLatencyMs(url),
      throughputProvider: (url) => _repository.lineThroughputKbps(url),
      pinnedLineProvider: (channelId) => _repository.pinnedLineUrl(channelId),
    );
    _byId
      ..clear()
      ..addEntries(_entries.map((b) => MapEntry(b.channel.id, b)));
  }

  void rebuildAggregation() {
    _rebuildEntries();
    _cacheLoaded = true;
    notifyListeners();
  }

  SportsLiveChannelEntry? entryById(String id) => _byId[id];
  LiveChannel? channelById(String id) => _byId[id]?.channel;

  List<SportsLiveChannelEntry> filterEntries({
    SportCategory category = SportCategory.all,
    SportsRegionTag? region,
    bool? onlyEventStreams,
    bool favoritesOnly = false,
  }) {
    return [
      for (final item in _entries)
        if ((category == SportCategory.all || item.category == category) &&
            (region == null || item.region == region) &&
            (onlyEventStreams == null ||
                item.isEventStream == onlyEventStreams) &&
            (!favoritesOnly || _repository.isFavorite(item.channel.id)))
          item,
    ];
  }

  List<SportsLiveChannelEntry> search(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return [
      for (final item in _entries)
        if (item.channel.name.toLowerCase().contains(q) ||
            item.roleTag.toLowerCase().contains(q) ||
            item.leagueTag.toLowerCase().contains(q) ||
            item.category.label.toLowerCase().contains(q) ||
            item.region.label.toLowerCase().contains(q))
          item,
    ];
  }

  List<SportsLiveChannelEntry> matchChannelsForEvent(SportsMatchItem match) =>
      SportsLiveCatalog.matchChannelsForEvent(match, _entries);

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
