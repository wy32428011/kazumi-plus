import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/live/live_channel_normalizer.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/utils/async_single_flight.dart';

/// 直播订阅刷新、本地缓存合并、多源聚合并发与检索协调服务。
class LiveSourceService extends ChangeNotifier {
  LiveSourceService({
    LiveRepository? repository,
    LiveEpgService? epgService,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? LiveRepository.instance,
       _epgService = epgService ?? LiveEpgService(repository: repository),
       _textFetcher = textFetcher {
    _repository.addListener(_onRepositoryChanged);
  }

  static const String groupAll = '全部';
  static const String groupFavorites = '收藏';
  static const String groupRecent = '最近';
  static const Duration autoRefreshMaxAge = Duration(hours: 6);

  final LiveRepository _repository;
  final LiveEpgService _epgService;
  final Future<String> Function(String url)? _textFetcher;
  final AsyncSingleFlight<void> _refreshFlight = AsyncSingleFlight<void>();

  List<LiveChannel> _channels = const [];
  final Map<String, LiveChannel> _channelsById = {};
  final List<String> _discoveredEpgUrls = [];
  bool _loading = false;
  bool _cacheLoaded = false;
  String? _lastError;

  LiveRepository get repository => _repository;
  LiveEpgService get epgService => _epgService;
  List<LiveChannel> get channels => _channels;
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
      _rebuildAggregatedChannels();
      notifyListeners();
    } else if (hasListeners && _repository.isInitialized) {
      loadFromCache();
    }
  }

  /// 快速加载已缓存订阅清单，保证直播大厅二次进入零等待。
  void loadFromCache() {
    _rebuildAggregatedChannels();
    _cacheLoaded = true;
    notifyListeners();
  }

  bool get needsInitialOrStaleRefresh {
    final enabledSubs = _repository.subscriptions
        .where((s) => s.enabled && !s.isLocalFile)
        .toList(growable: false);
    if (enabledSubs.isEmpty) return false;
    if (_channels.isEmpty) return true;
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
    } else if (_repository.epgEnabled) {
      unawaited(_epgService.ensureLoaded(extraUrls: _discoveredEpgUrls));
    }
  }

  /// 释放非活跃状态下的内存频道列表；磁盘按需缓存保留，再次进入频道时毫秒级恢复。
  void trimMemory() {
    if (_loading || (_channels.isEmpty && !_cacheLoaded)) return;
    _channels = const [];
    _channelsById.clear();
    _discoveredEpgUrls.clear();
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
        _rebuildAggregatedChannels();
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
        // 最多 3 个订阅并发拉取，保持低频有序。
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
        _rebuildAggregatedChannels();
        if (successCount == 0 && errors.isNotEmpty) {
          _lastError = errors.first;
        }
      } finally {
        _loading = false;
        _cacheLoaded = true;
        notifyListeners();
      }

      if (_repository.epgEnabled) {
        unawaited(
          _epgService.ensureLoaded(
            force: force,
            extraUrls: _discoveredEpgUrls,
          ),
        );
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
      _rebuildAggregatedChannels();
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
            epgUrl: parsed.epgUrls.isNotEmpty ? parsed.epgUrls.first : sub.epgUrl,
          ),
        );
        return null;
      } catch (error) {
        lastErr = error;
      }
    }

    final message = _describeFetchError(lastErr);
    await _repository.upsertSubscription(sub.copyWith(lastError: message));
    KazumiLogger().w('LiveSourceService: 刷新订阅 ${sub.name} 失败', error: lastErr);
    return '${sub.name}: $message';
  }

  Future<LiveSubscription> addRemoteSubscription({
    required String name,
    required String url,
    LivePlaylistFormat format = LivePlaylistFormat.auto,
  }) async {
    final trimmedUrl = url.trim();
    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('请输入有效的 http/https 直播源链接');
    }

    final raw = await _fetchText(trimmedUrl);
    final parsed = LivePlaylistParser.parse(raw, format: format);
    if (parsed.entries.isEmpty) {
      throw const FormatException('该订阅链接未解析到任何可播放频道');
    }

    await _repository.tryEnsureInitialized();
    final sub = LiveSubscription(
      id: 'custom.${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? uri.host : name.trim(),
      url: trimmedUrl,
      format: format,
      enabled: true,
      isPreset: false,
      requiresIpv6: parsed.entries.every(
        (e) => LivePlaylistParser.isIpv6Url(e.url),
      ),
      priority: 50 + _repository.subscriptions.length,
      epgUrl: parsed.epgUrls.firstOrNull,
      lastUpdatedAt: DateTime.now(),
      cachedChannelCount: parsed.entries.length,
    );
    await _repository.savePlaylistCache(sub.id, raw);
    await _repository.upsertSubscription(sub);
    _rebuildAggregatedChannels();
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
      throw const FormatException('本地文件中未解析到任何可播放直播频道');
    }
    await _repository.tryEnsureInitialized();
    final sub = LiveSubscription(
      id: 'local.${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? '本地直播列表' : name.trim(),
      url: '',
      format: format,
      enabled: true,
      isPreset: false,
      isLocalFile: true,
      priority: 40 + _repository.subscriptions.length,
      epgUrl: parsed.epgUrls.firstOrNull,
      lastUpdatedAt: DateTime.now(),
      cachedChannelCount: parsed.entries.length,
    );
    await _repository.savePlaylistCache(sub.id, content);
    await _repository.upsertSubscription(sub);
    _rebuildAggregatedChannels();
    _cacheLoaded = true;
    notifyListeners();
    return sub;
  }

  void _rebuildAggregatedChannels() {
    final sources =
        <({LiveSubscription subscription, ParsedLivePlaylist playlist})>[];
    final discoveredEpg = <String>{};

    for (final sub in _repository.subscriptions) {
      if (!sub.enabled) continue;
      if (sub.epgUrl != null && sub.epgUrl!.isNotEmpty) {
        discoveredEpg.add(sub.epgUrl!);
      }
      final raw = _repository.cachedPlaylistText(sub.id);
      if (raw == null || raw.isEmpty) continue;
      final parsed = LivePlaylistParser.parse(raw, format: sub.format);
      discoveredEpg.addAll(parsed.epgUrls);
      sources.add((subscription: sub, playlist: parsed));
    }

    _discoveredEpgUrls
      ..clear()
      ..addAll(discoveredEpg);

    _channels = LiveChannelNormalizer.aggregate(
      sources: sources,
      isCoolingDown: (url) => _repository.isLineCoolingDown(url),
      latencyProvider: (url) => _repository.lineLatencyMs(url),
      throughputProvider: (url) => _repository.lineThroughputKbps(url),
      pinnedLineProvider: (channelId) => _repository.pinnedLineUrl(channelId),
      hideIpv6WhenUnavailable: _repository.hideIpv6WhenUnavailable,
    );

    _channelsById
      ..clear()
      ..addEntries(_channels.map((ch) => MapEntry(ch.id, ch)));
  }

  void rebuildAggregation() {
    _rebuildAggregatedChannels();
    _cacheLoaded = true;
    notifyListeners();
  }

  LiveChannel? channelById(String id) => _channelsById[id];

  List<LiveChannel> get favoriteChannels {
    final favIds = _repository.favoriteChannelIds;
    return [
      for (final ch in _channels)
        if (favIds.contains(ch.id)) ch,
    ];
  }

  List<LiveChannel> get recentChannels {
    final result = <LiveChannel>[];
    for (final id in _repository.recentChannelIds) {
      final ch = _channelsById[id];
      if (ch != null) result.add(ch);
    }
    return result;
  }

  List<String> get availableGroups {
    final present = {for (final ch in _channels) ch.group};
    return [
      groupAll,
      if (favoriteChannels.isNotEmpty) groupFavorites,
      if (recentChannels.isNotEmpty) groupRecent,
      for (final g in LiveChannelNormalizer.standardGroupOrder)
        if (present.contains(g)) g,
    ];
  }

  List<LiveChannel> channelsForGroup(String group) {
    if (group == groupAll) return _channels;
    if (group == groupFavorites) return favoriteChannels;
    if (group == groupRecent) return recentChannels;
    return [
      for (final ch in _channels)
        if (ch.group == group) ch,
    ];
  }

  List<LiveChannel> searchChannels(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return _channels;
    final compactQuery = q.replaceAll(RegExp(r'[\s\-_]+'), '');
    final now = DateTime.now();
    return [
      for (final ch in _channels)
        if (_matchesChannel(ch, q, compactQuery, now)) ch,
    ];
  }

  bool _matchesChannel(
    LiveChannel ch,
    String q,
    String compactQuery,
    DateTime now,
  ) {
    if (ch.name.toLowerCase().contains(q) ||
        ch.group.toLowerCase().contains(q)) {
      return true;
    }
    final compactName = ch.name.toLowerCase().replaceAll(
      RegExp(r'[\s\-_]+'),
      '',
    );
    if (compactQuery.isNotEmpty && compactName.contains(compactQuery)) {
      return true;
    }
    final prog = _epgService.currentProgram(ch, now: now);
    if (prog != null && prog.title.toLowerCase().contains(q)) {
      return true;
    }
    return false;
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
