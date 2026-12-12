import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/storage/disk_payload_cache.dart';
import 'package:kazumi/utils/async_serial_queue.dart';

/// 直播频道独立持久化存储（不写入点播四表或动漫 WebDAV 目录）。
class LiveRepository extends ChangeNotifier {
  LiveRepository({Box<String>? sourcesBox, Box<String>? stateBox})
    : _injectedSourcesBox = sourcesBox,
      _injectedStateBox = stateBox;

  static final LiveRepository instance = LiveRepository();

  static const String sourcesBoxName = 'plus_live_sources_v1';
  static const String stateBoxName = 'plus_live_state_v1';

  static const String _subscriptionsKey = 'subscriptions_v1';
  static const String _seededPresetsKey = 'seeded_preset_ids_v1';
  static const String _favoritesKey = 'favorites_v1';
  static const String _recentsKey = 'recents_v1';
  static const String _pinnedLinesKey = 'pinned_lines_v1';
  static const String _epgEnabledKey = 'epg_enabled_v1';
  static const String _customEpgUrlKey = 'custom_epg_url_v1';
  static const String _hideIpv6Key = 'hide_ipv6_v1';
  static const String _cachePrefix = 'cache:';
  static const String _epgCachePrefix = 'epg_cache:';

  static const Duration lineFailureCooldown = Duration(minutes: 10);
  static const Duration throughputFreshness = Duration(minutes: 10);
  static const int maxRecentChannels = 30;

  static const List<LiveSubscription> presetSubscriptions = [
    LiveSubscription(
      id: 'kazumi-plus.live.vbskycn',
      name: '国内直播 · 极速源 (vbskycn)',
      url: 'https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u',
        'https://raw.githubusercontent.com/vbskycn/iptv/master/tv/iptv4.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 1,
    ),
    LiveSubscription(
      id: 'kazumi-plus.live.bestfan',
      name: '国内直播 · 央视卫视全量源 (best-fan)',
      url: 'https://cdn.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8',
      fallbackUrls: [
        'https://fastly.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8',
        'https://raw.githubusercontent.com/best-fan/iptv-sources/main/cn_all.m3u8',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: true,
      isPreset: true,
      requiresIpv6: false,
      priority: 2,
    ),
    LiveSubscription(
      id: 'kazumi-plus.live.fanmingming-v6',
      name: '国内直播 · IPv6 专享源 (fanmingming)',
      url: 'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/m3u/ipv6.m3u',
      fallbackUrls: [
        'https://raw.githubusercontent.com/fanmingming/live/main/tv/m3u/ipv6.m3u',
      ],
      format: LivePlaylistFormat.m3u,
      enabled: false,
      isPreset: true,
      requiresIpv6: true,
      priority: 3,
      epgUrl: 'https://live.fanmingming.cn/e.xml',
    ),
  ];

  final Box<String>? _injectedSourcesBox;
  final Box<String>? _injectedStateBox;
  late Box<String> _sourcesBox;
  late Box<String> _stateBox;
  DiskPayloadCache? _sourcesPayloads;
  DiskPayloadCache? _statePayloads;

  bool _initialized = false;
  Future<void>? _initFuture;
  final _writes = AsyncSerialQueue();

  List<LiveSubscription> _subscriptions = [];
  final Set<String> _seededPresetIds = {};
  final Set<String> _favorites = {};
  final List<String> _recents = [];
  final Map<String, String> _pinnedLines = {};
  bool _epgEnabled = true;
  String _customEpgUrl = '';
  bool _hideIpv6WhenUnavailable = false;

  // 内存态遥测：记录短期失败冷却、最近成功延迟与实网测速吞吐量。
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
      namespace: 'live_sources',
    );
    _statePayloads = DiskPayloadCache.forBox(
      _stateBox,
      namespace: 'live_state',
    );
    await _sourcesPayloads!.evacuateLegacyPayloads(prefixes: [_cachePrefix]);
    await _statePayloads!.evacuateLegacyPayloads(prefixes: [_epgCachePrefix]);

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
    _favorites.clear();
    _recents.clear();
    _pinnedLines.clear();

    _favorites.addAll(_readStringList(_stateBox.get(_favoritesKey)));
    _recents.addAll(
      _readStringList(_stateBox.get(_recentsKey)).take(maxRecentChannels),
    );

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

    final rawEpgEnabled = _stateBox.get(_epgEnabledKey);
    _epgEnabled = rawEpgEnabled == null ? true : rawEpgEnabled != 'false';
    _customEpgUrl = _stateBox.get(_customEpgUrlKey) ?? '';
    _hideIpv6WhenUnavailable = _stateBox.get(_hideIpv6Key) == 'true';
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
  Set<String> get favoriteChannelIds => Set.unmodifiable(_favorites);
  List<String> get recentChannelIds => List.unmodifiable(_recents);
  bool get epgEnabled => _epgEnabled;
  String get customEpgUrl => _customEpgUrl;
  bool get hideIpv6WhenUnavailable => _hideIpv6WhenUnavailable;

  bool isFavorite(String channelId) => _favorites.contains(channelId);

  String? pinnedLineUrl(String channelId) => _pinnedLines[channelId];

  String? cachedPlaylistText(String subscriptionId) {
    if (!_initialized) return null;
    return _sourcesPayloads?.readSync('$_cachePrefix$subscriptionId');
  }

  String? cachedEpgJson(String dateKey) {
    if (!_initialized) return null;
    return _statePayloads?.readSync('$_epgCachePrefix$dateKey');
  }

  Future<void> saveEpgCache(String dateKey, String jsonPayload) =>
      _writes.run(() async {
        if (!await tryEnsureInitialized()) return;
        // 只保留最近当日的 EPG 按需磁盘缓存，避免体积膨胀且不常驻内存。
        final targetKey = '$_epgCachePrefix$dateKey';
        await _statePayloads!.deleteByPrefix(
          _epgCachePrefix,
          keepKeys: {targetKey},
        );
        await _statePayloads!.write(targetKey, jsonPayload);
      });

  Future<void> savePlaylistCache(String subscriptionId, String rawContent) =>
      _writes.run(() async {
        if (!await tryEnsureInitialized()) return;
        await _sourcesPayloads!.write(
          '$_cachePrefix$subscriptionId',
          rawContent,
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
    await _sourcesPayloads!.delete('$_cachePrefix$id');
    await _persistSubscriptions();
    notifyListeners();
  });

  Future<void> toggleFavorite(String channelId) => _writes.run(() async {
    await ensureInitialized();
    if (!_favorites.add(channelId)) {
      _favorites.remove(channelId);
    }
    await _stateBox.put(_favoritesKey, jsonEncode(_favorites.toList()));
    notifyListeners();
  });

  Future<void> recordRecentChannel(String channelId) => _writes.run(() async {
    await ensureInitialized();
    _recents.remove(channelId);
    _recents.insert(0, channelId);
    if (_recents.length > maxRecentChannels) {
      _recents.removeRange(maxRecentChannels, _recents.length);
    }
    await _stateBox.put(_recentsKey, jsonEncode(_recents));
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

  Future<void> setEpgEnabled(bool enabled) => _writes.run(() async {
    await ensureInitialized();
    _epgEnabled = enabled;
    await _stateBox.put(_epgEnabledKey, enabled ? 'true' : 'false');
    notifyListeners();
  });

  Future<void> setCustomEpgUrl(String url) => _writes.run(() async {
    await ensureInitialized();
    _customEpgUrl = url.trim();
    await _stateBox.put(_customEpgUrlKey, _customEpgUrl);
    notifyListeners();
  });

  Future<void> setHideIpv6WhenUnavailable(bool value) => _writes.run(() async {
    await ensureInitialized();
    _hideIpv6WhenUnavailable = value;
    await _stateBox.put(_hideIpv6Key, value ? 'true' : 'false');
    notifyListeners();
  });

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
