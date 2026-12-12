import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/services/storage/disk_payload_cache.dart';
import 'package:kazumi/utils/async_serial_queue.dart';

/// 体育赛事直播独立本机持久化存储（完全隔离点播四表、通用直播两表、F1 与动漫 WebDAV 目录）。
class SportsLiveRepository extends ChangeNotifier {
  SportsLiveRepository({Box<String>? sourcesBox, Box<String>? stateBox})
    : _injectedSourcesBox = sourcesBox,
      _injectedStateBox = stateBox;

  static final SportsLiveRepository instance = SportsLiveRepository();

  static const String sourcesBoxName = 'plus_sports_live_sources_v1';
  static const String stateBoxName = 'plus_sports_live_state_v1';

  static const String _subscriptionsKey = 'sports_live_subscriptions_v1';
  static const String _seededPresetsKey = 'sports_live_seeded_preset_ids_v1';
  static const String _favoriteChannelsKey = 'sports_live_favorites_v1';
  static const String _recentChannelsKey = 'sports_live_recents_v1';
  static const String _pinnedLinesKey = 'sports_live_pinned_lines_v1';
  static const String _playlistCachePrefix = 'sports_live_playlist:';
  static const String _scheduleCacheKey = 'sports_live_schedule_cache_v1';
  static const String _scheduleFetchedAtKey = 'sports_live_schedule_fetched_v1';

  static const Duration lineFailureCooldown = Duration(minutes: 10);
  static const Duration throughputFreshness = Duration(minutes: 10);
  static const int maxRecentEntries = 40;

  /// 2026-12-02 实网抽样核验通过的全品类体育赛事与频道源池（仅首次见到编号时增量安装）。
  static const List<LiveSubscription> presetSubscriptions = [
    LiveSubscription(
      id: 'kazumi-plus.sports-live.bestfan',
      name: '央视体育极速主源 (best-fan)',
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
      id: 'kazumi-plus.sports-live.vbskycn',
      name: '央视 50fps 备源 (vbskycn · 可选)',
      url: 'https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u',
        'https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: false,
      isPreset: true,
      requiresIpv6: false,
      priority: 2,
    ),
    LiveSubscription(
      id: 'kazumi-plus.sports-live.ccsh',
      name: '国内全品类体育台 (CCSH)',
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
      id: 'kazumi-plus.sports-live.jiandantv',
      name: '国内多线体育备份 (IPTV2026)',
      url: 'https://cdn.jsdelivr.net/gh/jiandantv/IPTV2026@main/live.m3u',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/jiandantv/IPTV2026@main/live.m3u',
        'https://raw.githubusercontent.com/jiandantv/IPTV2026/main/live.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 4,
    ),
    LiveSubscription(
      id: 'kazumi-plus.sports-live.doms9-events',
      name: '全球实时单场赛事流 (doms9 · 可选)',
      url: 'https://raw.githubusercontent.com/doms9/iptv/default/M3U8/events.m3u8',
      fallbackUrls: [
        'https://cdn.jsdelivr.net/gh/doms9/iptv@default/M3U8/events.m3u8',
        'https://fastly.jsdelivr.net/gh/doms9/iptv@default/M3U8/events.m3u8',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: false,
      isPreset: true,
      requiresIpv6: false,
      priority: 5,
    ),
    LiveSubscription(
      id: 'kazumi-plus.sports-live.doms9-tv',
      name: '国际一线体育频道 (doms9)',
      url: 'https://raw.githubusercontent.com/doms9/iptv/default/M3U8/TV.m3u8',
      fallbackUrls: [
        'https://cdn.jsdelivr.net/gh/doms9/iptv@default/M3U8/TV.m3u8',
        'https://fastly.jsdelivr.net/gh/doms9/iptv@default/M3U8/TV.m3u8',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 6,
    ),
    LiveSubscription(
      id: 'kazumi-plus.sports-live.akira-fast',
      name: '海外免费 FAST 体育台 (akiralereal)',
      url: 'https://cdn.jsdelivr.net/gh/akiralereal/iptv@main/IPTV-overseas.m3u',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/akiralereal/iptv@main/IPTV-overseas.m3u',
        'https://raw.githubusercontent.com/akiralereal/iptv/main/IPTV-overseas.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 7,
    ),
    LiveSubscription(
      id: 'kazumi-plus.sports-live.iptv-org',
      name: '全球开源体育扩展池 (iptv-org · 可选)',
      url: 'https://iptv-org.github.io/iptv/categories/sports.m3u',
      fallbackUrls: [
        'https://raw.githubusercontent.com/iptv-org/iptv/gh-pages/categories/sports.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: false,
      isPreset: true,
      requiresIpv6: false,
      priority: 8,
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
  final Set<String> _favoriteChannelIds = {};
  final List<String> _recentChannelIds = [];
  final Map<String, String> _pinnedLines = {};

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
      namespace: 'sports_live_sources',
    );
    await _sourcesPayloads!.evacuateLegacyPayloads(
      prefixes: [_playlistCachePrefix],
      exactKeys: [_scheduleCacheKey],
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
      if (_seededPresetIds.contains(preset.id)) continue;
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
    _favoriteChannelIds
      ..clear()
      ..addAll(_readStringList(_stateBox.get(_favoriteChannelsKey)));
    _recentChannelIds
      ..clear()
      ..addAll(_readStringList(_stateBox.get(_recentChannelsKey)));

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
  Set<String> get favoriteChannelIds => Set.unmodifiable(_favoriteChannelIds);
  List<String> get recentChannelIds => List.unmodifiable(_recentChannelIds);

  bool isFavorite(String channelId) => _favoriteChannelIds.contains(channelId);
  String? pinnedLineUrl(String channelId) => _pinnedLines[channelId];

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

  ({List<SportsMatchItem> items, DateTime? fetchedAt}) loadCachedSchedule() {
    if (!_initialized) {
      return (items: const [], fetchedAt: null);
    }
    final raw = _sourcesPayloads?.readSync(_scheduleCacheKey);
    final tsRaw = _sourcesBox.get(_scheduleFetchedAtKey);
    final fetchedAt = tsRaw != null ? DateTime.tryParse(tsRaw) : null;
    if (raw == null || raw.isEmpty) {
      return (items: const [], fetchedAt: fetchedAt);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final list = [
          for (final item in decoded)
            if (item is Map)
              SportsMatchItem.fromJson(Map<String, dynamic>.from(item)),
        ];
        return (items: list, fetchedAt: fetchedAt);
      }
    } catch (_) {}
    return (items: const [], fetchedAt: fetchedAt);
  }

  Future<void> saveCachedSchedule(
    List<SportsMatchItem> items, {
    DateTime? fetchedAt,
  }) => _writes.run(() async {
    if (!await tryEnsureInitialized()) return;
    await _sourcesPayloads!.write(
      _scheduleCacheKey,
      jsonEncode([for (final item in items.take(240)) item.toJson()]),
    );
    await _sourcesBox.put(
      _scheduleFetchedAtKey,
      (fetchedAt ?? DateTime.now()).toIso8601String(),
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

  Future<void> toggleFavorite(String channelId) => _writes.run(() async {
    await ensureInitialized();
    if (!_favoriteChannelIds.add(channelId)) {
      _favoriteChannelIds.remove(channelId);
    }
    await _stateBox.put(
      _favoriteChannelsKey,
      jsonEncode(_favoriteChannelIds.toList()),
    );
    notifyListeners();
  });

  Future<void> recordRecent(String channelId) => _writes.run(() async {
    await ensureInitialized();
    _recentChannelIds.remove(channelId);
    _recentChannelIds.insert(0, channelId);
    if (_recentChannelIds.length > maxRecentEntries) {
      _recentChannelIds.removeRange(maxRecentEntries, _recentChannelIds.length);
    }
    await _stateBox.put(_recentChannelsKey, jsonEncode(_recentChannelIds));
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
