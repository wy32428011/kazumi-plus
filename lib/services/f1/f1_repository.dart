import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/storage/disk_payload_cache.dart';
import 'package:kazumi/utils/async_serial_queue.dart';

/// F1 频道独立本机持久化存储（不写入点播四表、直播两表、规则管理或动漫 WebDAV 目录）。
class F1Repository extends ChangeNotifier {
  F1Repository({Box<String>? sourcesBox, Box<String>? stateBox})
    : _injectedSourcesBox = sourcesBox,
      _injectedStateBox = stateBox;

  static final F1Repository instance = F1Repository();

  static const String sourcesBoxName = 'plus_f1_sources_v1';
  static const String stateBoxName = 'plus_f1_state_v1';

  static const String _subscriptionsKey = 'f1_subscriptions_v1';
  static const String _seededPresetsKey = 'f1_seeded_preset_ids_v1';
  static const String _favoriteLiveKey = 'f1_favorite_live_v1';
  static const String _favoriteReplaysKey = 'f1_favorite_replays_v1';
  static const String _pinnedLinesKey = 'f1_pinned_lines_v1';
  static const String _replayProgressKey = 'f1_replay_progress_v1';
  static const String _bilibiliReplayEnabledKey = 'f1_bilibili_replay_v1';
  static const String _playlistCachePrefix = 'f1_playlist:';
  static const String _scheduleCachePrefix = 'f1_schedule:';
  static const String _replayCacheKey = 'f1_replays_cache_v1';

  static const Duration lineFailureCooldown = Duration(minutes: 10);
  static const Duration throughputFreshness = Duration(minutes: 10);
  static const int maxReplayProgressEntries = 80;

  /// 2026-12-02 实网抽样核验通过的日更/多小时自动更新公开 F1 转播源池。
  ///
  /// 仅首次见到对应稳定 ID 时增量安装；用户禁用或删除后，应用升级不会强制恢复。
  static const List<LiveSubscription> presetSubscriptions = [
    LiveSubscription(
      id: 'kazumi-plus.f1.bestfan',
      name: 'F1 极速主源 · 央视体育 (best-fan)',
      url: 'https://cdn.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8',
        'https://raw.githubusercontent.com/best-fan/iptv-sources/main/cn_all.m3u8',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 1,
    ),
    LiveSubscription(
      id: 'kazumi-plus.f1.vbskycn',
      name: 'F1 极速备源 · 央视 50fps (vbskycn)',
      url: 'https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u',
        'https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 2,
    ),
    LiveSubscription(
      id: 'kazumi-plus.f1.ccsh',
      name: 'F1 全程转播 · 五星/广东/劲爆/纬来 (CCSH)',
      url: 'https://cdn.jsdelivr.net/gh/CCSH/IPTV@main/live.m3u',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/CCSH/IPTV@main/live.m3u',
        'https://raw.githubusercontent.com/CCSH/IPTV/main/live.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 3,
    ),
    LiveSubscription(
      id: 'kazumi-plus.f1.herberthe',
      name: 'F1 备用源 · 五星体育补充 (HerbertHe)',
      url: 'https://m3u.ibert.me/cn_c.m3u',
      fallbackUrls: [
        'https://cdn.jsdelivr.net/gh/HerbertHe/iptv-sources@gh-pages/cn_c.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 4,
    ),
    LiveSubscription(
      id: 'kazumi-plus.f1.iptv-org-sports',
      name: 'F1 国际原声动态池 (iptv-org)',
      url: 'https://iptv-org.github.io/iptv/categories/sports.m3u',
      fallbackUrls: [
        'https://raw.githubusercontent.com/iptv-org/iptv/gh-pages/categories/sports.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 5,
    ),
  ];

  final Box<String>? _injectedSourcesBox;
  final Box<String>? _injectedStateBox;
  late Box<String> _sourcesBox;
  late Box<String> _stateBox;
  DiskPayloadCache? _sourcesPayloads;

  bool _initialized = false;
  Future<void>? _initFuture;
  final _writes = AsyncSerialQueue();

  List<LiveSubscription> _subscriptions = [];
  final Set<String> _seededPresetIds = {};
  final Set<String> _favoriteLiveIds = {};
  final Set<String> _favoriteReplayIds = {};
  final Map<String, String> _pinnedLines = {};
  final Map<String, F1ReplayProgress> _replayProgress = {};
  bool _bilibiliReplayEnabled = true;

  // 内存态线路测速与冷却状态。
  final Map<String, DateTime> _failedLineCooldownUntil = {};
  final Map<String, int> _lineLatencyMs = {};
  final Map<String, ({int kbps, DateTime recordedAt})> _lineThroughput = {};

  bool get isInitialized => _initialized;

  Future<void> ensureInitialized() => init();

  Future<bool> tryEnsureInitialized() async {
    if (_initialized) return true;
    try {
      await ensureInitialized();
      return _initialized;
    } catch (_) {
      return false;
    }
  }

  Future<void> init({bool forceReinit = false}) async {
    if (_initialized && !forceReinit) return;
    final inFlight = _initFuture;
    if (inFlight != null) {
      if (!forceReinit) {
        await inFlight;
        return;
      }
      try {
        await inFlight;
      } catch (_) {}
    }
    late final Future<void> future;
    future = _performInit().whenComplete(() {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    });
    _initFuture = future;
    await future;
  }

  Future<void> _performInit() async {
    _sourcesBox =
        _injectedSourcesBox ?? await _openRecoverableBox(sourcesBoxName);
    _stateBox = _injectedStateBox ?? await _openRecoverableBox(stateBoxName);
    _sourcesPayloads = DiskPayloadCache.forBox(
      _sourcesBox,
      namespace: 'f1_sources',
    );
    await _sourcesPayloads!.evacuateLegacyPayloads(
      prefixes: [_playlistCachePrefix, _scheduleCachePrefix],
      exactKeys: [_replayCacheKey],
    );
    _loadSubscriptionsAndSeed();
    _loadState();
    _initialized = true;
    notifyListeners();
  }

  static Future<Box<String>> _openRecoverableBox(String name) async {
    try {
      return await Hive.openBox<String>(name);
    } catch (_) {
      try {
        if (Hive.isBoxOpen(name)) {
          await Hive.box<String>(name).close();
        }
        await Hive.deleteBoxFromDisk(name);
      } catch (_) {}
      return Hive.openBox<String>(name);
    }
  }

  void _loadSubscriptionsAndSeed() {
    _subscriptions = [];
    _seededPresetIds.clear();

    final rawSeeded = _sourcesBox.get(_seededPresetsKey);
    if (rawSeeded != null && rawSeeded.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSeeded);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is String && item.isNotEmpty) {
              _seededPresetIds.add(item);
            }
          }
        }
      } catch (_) {
        _seededPresetIds.clear();
      }
    }

    final rawSubs = _sourcesBox.get(_subscriptionsKey);
    if (rawSubs != null && rawSubs.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSubs);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final sub = LiveSubscription.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (sub.id.isNotEmpty) {
                _subscriptions.add(sub);
              }
            }
          }
        }
      } catch (_) {
        _subscriptions = [];
      }
    }

    var changed = false;
    for (final preset in presetSubscriptions) {
      if (_seededPresetIds.contains(preset.id)) {
        continue;
      }
      _seededPresetIds.add(preset.id);
      if (!_subscriptions.any((item) => item.id == preset.id)) {
        _subscriptions.add(preset);
      }
      changed = true;
    }

    _subscriptions.sort((a, b) => a.priority.compareTo(b.priority));
    if (changed) {
      _sourcesBox.put(_seededPresetsKey, jsonEncode(_seededPresetIds.toList()));
      _sourcesBox.put(
        _subscriptionsKey,
        jsonEncode([for (final sub in _subscriptions) sub.toJson()]),
      );
    }
  }

  void _loadState() {
    _favoriteLiveIds
      ..clear()
      ..addAll(_readStringList(_stateBox.get(_favoriteLiveKey)));
    _favoriteReplayIds
      ..clear()
      ..addAll(_readStringList(_stateBox.get(_favoriteReplaysKey)));

    _pinnedLines.clear();
    final rawPinned = _stateBox.get(_pinnedLinesKey);
    if (rawPinned != null && rawPinned.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPinned);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is String && k.isNotEmpty && v.isNotEmpty) {
              _pinnedLines[k] = v;
            }
          });
        }
      } catch (_) {}
    }

    _replayProgress.clear();
    final rawProgress = _stateBox.get(_replayProgressKey);
    if (rawProgress != null && rawProgress.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawProgress);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is Map) {
              final entry = F1ReplayProgress.fromJson(
                Map<String, dynamic>.from(v),
              );
              if (entry.replayId.isNotEmpty && entry.item.title.isNotEmpty) {
                _replayProgress[entry.replayId] = entry;
              }
            }
          });
        }
      } catch (_) {}
    }

    final rawBili = _stateBox.get(_bilibiliReplayEnabledKey);
    _bilibiliReplayEnabled = rawBili == null ? true : rawBili != 'false';
  }

  static List<String> _readStringList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is String && item.isNotEmpty) item,
        ];
      }
    } catch (_) {}
    return const [];
  }

  List<LiveSubscription> get subscriptions => List.unmodifiable(_subscriptions);
  Set<String> get favoriteLiveIds => Set.unmodifiable(_favoriteLiveIds);
  Set<String> get favoriteReplayIds => Set.unmodifiable(_favoriteReplayIds);
  bool get bilibiliReplayEnabled => _bilibiliReplayEnabled;

  bool isLiveFavorite(String channelId) => _favoriteLiveIds.contains(channelId);
  bool isReplayFavorite(String replayId) =>
      _favoriteReplayIds.contains(replayId);

  String? pinnedLineUrl(String channelId) => _pinnedLines[channelId];

  F1ReplayProgress? progressForReplay(String replayId) =>
      _replayProgress[replayId];

  List<F1ReplayProgress> get recentReplayProgress {
    final list = _replayProgress.values.toList(growable: false);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  String? cachedPlaylistText(String subscriptionId) {
    if (!_initialized) return null;
    return _sourcesPayloads?.readSync('$_playlistCachePrefix$subscriptionId');
  }

  Future<void> savePlaylistCache(String subscriptionId, String rawContent) =>
      _writes.run(() async {
        if (!await tryEnsureInitialized()) return;
        await _sourcesPayloads!.write(
          '$_playlistCachePrefix$subscriptionId',
          rawContent,
        );
      });

  String? cachedScheduleJson(int season) {
    if (!_initialized) return null;
    return _sourcesPayloads?.readSync('$_scheduleCachePrefix$season');
  }

  Future<void> saveScheduleCache(int season, String rawJson) =>
      _writes.run(() async {
        if (!await tryEnsureInitialized()) return;
        await _sourcesPayloads!.write('$_scheduleCachePrefix$season', rawJson);
      });

  List<F1ReplayItem> loadCachedReplays() {
    if (!_initialized) return const [];
    final raw = _sourcesPayloads?.readSync(_replayCacheKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map)
              F1ReplayItem.fromJson(Map<String, dynamic>.from(item)),
        ];
      }
    } catch (_) {}
    return const [];
  }

  Future<void> saveCachedReplays(List<F1ReplayItem> items) =>
      _writes.run(() async {
        if (!await tryEnsureInitialized()) return;
        await _sourcesPayloads!.write(
          _replayCacheKey,
          jsonEncode([for (final item in items.take(240)) item.toJson()]),
        );
      });

  Future<void> _persistSubscriptions() async {
    await _sourcesBox.put(
      _subscriptionsKey,
      jsonEncode([for (final sub in _subscriptions) sub.toJson()]),
    );
  }

  Future<void> _upsertSubscriptionUnlocked(
    LiveSubscription subscription,
  ) async {
    await ensureInitialized();
    final idx = _subscriptions.indexWhere((s) => s.id == subscription.id);
    if (idx >= 0) {
      _subscriptions[idx] = subscription;
    } else {
      _subscriptions.add(subscription);
    }
    _subscriptions.sort((a, b) => a.priority.compareTo(b.priority));
    await _persistSubscriptions();
    notifyListeners();
  }

  Future<void> upsertSubscription(LiveSubscription subscription) =>
      _writes.run(() => _upsertSubscriptionUnlocked(subscription));

  Future<void> setSubscriptionEnabled(String id, bool enabled) =>
      _writes.run(() async {
        await ensureInitialized();
        final idx = _subscriptions.indexWhere((s) => s.id == id);
        if (idx < 0) return;
        await _upsertSubscriptionUnlocked(
          _subscriptions[idx].copyWith(enabled: enabled),
        );
      });

  Future<void> removeSubscription(String id) => _writes.run(() async {
    await ensureInitialized();
    _subscriptions.removeWhere((s) => s.id == id);
    await _sourcesPayloads!.delete('$_playlistCachePrefix$id');
    await _persistSubscriptions();
    notifyListeners();
  });

  Future<void> toggleLiveFavorite(String channelId) => _writes.run(() async {
    await ensureInitialized();
    if (!_favoriteLiveIds.add(channelId)) {
      _favoriteLiveIds.remove(channelId);
    }
    await _stateBox.put(
      _favoriteLiveKey,
      jsonEncode(_favoriteLiveIds.toList()),
    );
    notifyListeners();
  });

  Future<void> toggleReplayFavorite(String replayId) => _writes.run(() async {
    await ensureInitialized();
    if (!_favoriteReplayIds.add(replayId)) {
      _favoriteReplayIds.remove(replayId);
    }
    await _stateBox.put(
      _favoriteReplaysKey,
      jsonEncode(_favoriteReplayIds.toList()),
    );
    notifyListeners();
  });

  Future<void> setPinnedLineUrl(String channelId, String? url) =>
      _writes.run(() async {
        await ensureInitialized();
        if (url == null || url.isEmpty) {
          _pinnedLines.remove(channelId);
        } else {
          _pinnedLines[channelId] = url;
        }
        await _stateBox.put(_pinnedLinesKey, jsonEncode(_pinnedLines));
        notifyListeners();
      });

  Future<void> setBilibiliReplayEnabled(bool enabled) => _writes.run(() async {
    await ensureInitialized();
    _bilibiliReplayEnabled = enabled;
    await _stateBox.put(
      _bilibiliReplayEnabledKey,
      enabled ? 'true' : 'false',
    );
    notifyListeners();
  });

  Future<void> saveReplayProgress({
    required F1ReplayItem item,
    required int positionSeconds,
    required int durationSeconds,
  }) => _writes.run(() async {
    await ensureInitialized();
    final safeDuration = durationSeconds > 0
        ? durationSeconds
        : item.durationSeconds;
    final clampedPos = positionSeconds.clamp(
      0,
      safeDuration > 0 ? safeDuration : positionSeconds,
    );
    _replayProgress[item.id] = F1ReplayProgress(
      replayId: item.id,
      positionSeconds: clampedPos,
      durationSeconds: safeDuration,
      updatedAt: DateTime.now(),
      item: item,
    );
    if (_replayProgress.length > maxReplayProgressEntries) {
      final sorted = _replayProgress.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final obsolete in sorted.skip(maxReplayProgressEntries)) {
        _replayProgress.remove(obsolete.replayId);
      }
    }
    await _stateBox.put(
      _replayProgressKey,
      jsonEncode({
        for (final entry in _replayProgress.entries)
          entry.key: entry.value.toJson(),
      }),
    );
    notifyListeners();
  });

  Future<void> removeReplayProgress(String replayId) => _writes.run(() async {
    await ensureInitialized();
    if (_replayProgress.remove(replayId) == null) return;
    await _stateBox.put(
      _replayProgressKey,
      jsonEncode({
        for (final entry in _replayProgress.entries)
          entry.key: entry.value.toJson(),
      }),
    );
    notifyListeners();
  });

  // === 线路健康与测速遥测（内存态）===

  void markLineFailed(String url, {DateTime? now}) {
    final ts = now ?? DateTime.now();
    _failedLineCooldownUntil[url] = ts.add(lineFailureCooldown);
  }

  void clearLineFailure(String url) {
    _failedLineCooldownUntil.remove(url);
  }

  void clearChannelFailures(Iterable<String> urls) {
    for (final url in urls) {
      _failedLineCooldownUntil.remove(url);
      _lineThroughput.remove(url);
    }
  }

  bool isLineCoolingDown(String url, {DateTime? now}) {
    final until = _failedLineCooldownUntil[url];
    if (until == null) return false;
    final current = now ?? DateTime.now();
    if (!current.isBefore(until)) {
      _failedLineCooldownUntil.remove(url);
      return false;
    }
    return true;
  }

  void markLineSucceeded(String url, {int? latencyMs}) {
    _failedLineCooldownUntil.remove(url);
    if (latencyMs != null && latencyMs >= 0) {
      _lineLatencyMs[url] = latencyMs;
    }
  }

  void recordLineProbe(
    String url, {
    required bool reachable,
    required int ttfbMs,
    required int throughputKbps,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    if (ttfbMs >= 0 && reachable) {
      _lineLatencyMs[url] = ttfbMs;
    }
    if (!reachable) {
      _lineThroughput[url] = (kbps: 0, recordedAt: ts);
      markLineFailed(url, now: ts);
      return;
    }
    _lineThroughput[url] = (kbps: throughputKbps, recordedAt: ts);
    if (throughputKbps < 180) {
      markLineFailed(url, now: ts);
    } else {
      _failedLineCooldownUntil.remove(url);
    }
  }

  int? lineThroughputKbps(String url, {DateTime? now}) {
    final record = _lineThroughput[url];
    if (record == null) return null;
    final current = now ?? DateTime.now();
    if (current.difference(record.recordedAt) > throughputFreshness) {
      _lineThroughput.remove(url);
      return null;
    }
    return record.kbps;
  }

  bool hasFreshFastProbe(String url, {int minKbps = 450, DateTime? now}) {
    final kbps = lineThroughputKbps(url, now: now);
    return kbps != null && kbps >= minKbps;
  }

  int? lineLatencyMs(String url) => _lineLatencyMs[url];
}
