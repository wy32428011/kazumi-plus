import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/storage/disk_payload_cache.dart';
import 'package:kazumi/utils/async_serial_queue.dart';

/// 红果短剧独立本机持久化存储（完全隔离点播四表、直播、F1 与动漫 WebDAV 同步）。
class ShortDramaRepository extends ChangeNotifier {
  ShortDramaRepository({Box<String>? sourcesBox, Box<String>? stateBox})
    : _injectedSourcesBox = sourcesBox,
      _injectedStateBox = stateBox;

  static final ShortDramaRepository instance = ShortDramaRepository();

  static const String sourcesBoxName = 'plus_short_drama_sources_v1';
  static const String stateBoxName = 'plus_short_drama_state_v1';

  static const String _sourcesKey = 'sd_sources_v1';
  static const String _seededPresetsKey = 'sd_seeded_preset_ids_v1';
  static const String _favoritesKey = 'sd_favorites_v1';
  static const String _progressKey = 'sd_progress_v1';
  static const String _pinnedSourceKey = 'sd_pinned_source_v1';
  static const String _searchHistoryKey = 'sd_search_history_v1';
  static const String _blockedTagsKey = 'sd_blocked_tags_v1';
  static const String _tagFilterPausedKey = 'sd_tag_filter_paused_v1';
  static const String _boardCachePrefix = 'sd_board_cache:';

  static const int maxProgressEntries = 100;
  static const int maxSearchHistoryEntries = 15;
  static const int maxBlockedTags = 40;
  static const int sourceFailureThreshold = 2;
  static const Duration lineFailureCooldown = Duration(minutes: 10);
  static const Duration sourceFailureCooldown = Duration(minutes: 5);

  /// 2026-12-02 实网与 ffprobe 核验通过的公开无加密短剧全集来源池。
  ///
  /// 严禁收录任何「擦边短剧」分类编号（例如红牛 50、金鹰 47）。
  /// `isStandardPort` 按 API + M3U8 + TS 分片全链路核验标记：魔都、360、如意为全链路 443；
  /// 红牛（分片 `:65`）、金鹰（分片 `:18443`）、爱奇艺采集（`:65`）标记为非标端口备选。
  static const List<ShortDramaSourceConfig> presetSources = [
    ShortDramaSourceConfig(
      id: 'kazumi-plus.short-drama.modu',
      name: '魔都短剧',
      apiBaseUrl: 'https://www.mdzyapi.com/api.php/provide/vod/',
      allAllowedCategoryIds: [38, 42],
      categoryIds: {
        'all': [38, 42],
        'aiComic': [42],
      },
      enabled: true,
      priority: 1,
      isPreset: true,
      isStandardPort: true,
    ),
    ShortDramaSourceConfig(
      id: 'kazumi-plus.short-drama.zy360',
      name: '360 短剧（分钟更新）',
      apiBaseUrl: 'https://360zy.com/api.php/provide/vod/',
      allAllowedCategoryIds: [46, 47, 48, 49, 50, 51, 52, 53],
      categoryIds: {
        'all': [46, 47, 51, 52],
        'twist': [46, 51, 53],
        'urban': [47],
        'suspense': [48],
        'timeTravel': [49],
        'costume': [50],
        'romance': [52],
      },
      enabled: true,
      priority: 2,
      isPreset: true,
      isStandardPort: true,
    ),
    ShortDramaSourceConfig(
      id: 'kazumi-plus.short-drama.ruyi',
      name: '如意短剧（分集）',
      apiBaseUrl: 'https://cj.rycjapi.com/api.php/provide/vod/from/rym3u8/',
      allAllowedCategoryIds: [46],
      categoryIds: {'all': [46]},
      enabled: true,
      priority: 3,
      isPreset: true,
      isStandardPort: true,
    ),
    ShortDramaSourceConfig(
      id: 'kazumi-plus.short-drama.hongniu',
      name: '红牛短剧',
      apiBaseUrl: 'https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8/',
      allAllowedCategoryIds: [43, 44, 45, 46, 47, 48, 49, 51],
      categoryIds: {
        'all': [44, 48, 46, 43],
        'costume': [43],
        'urban': [44],
        'timeTravel': [45, 47],
        'romance': [46],
        'twist': [48],
        'suspense': [49],
        'aiComic': [51],
      },
      enabled: true,
      priority: 4,
      isPreset: true,
      isStandardPort: false,
    ),
    ShortDramaSourceConfig(
      id: 'kazumi-plus.short-drama.jinying',
      name: '金鹰短剧',
      apiBaseUrl: 'https://jyzyapi.com/provide/vod/from/jinyingm3u8/',
      allAllowedCategoryIds: [40, 41, 42, 43, 44, 45, 46, 48],
      categoryIds: {
        'all': [41, 45, 43, 40],
        'costume': [40],
        'urban': [41],
        'timeTravel': [42, 44],
        'romance': [43],
        'twist': [45],
        'suspense': [46],
        'aiComic': [48],
      },
      enabled: true,
      priority: 5,
      isPreset: true,
      isStandardPort: false,
    ),
    ShortDramaSourceConfig(
      id: 'kazumi-plus.short-drama.iqiyi',
      name: '爱奇艺采集短剧（备选）',
      apiBaseUrl: 'https://iqiyizyapi.com/api.php/provide/vod/',
      allAllowedCategoryIds: [38, 43],
      categoryIds: {
        'all': [38, 43],
        'aiComic': [43],
      },
      enabled: true,
      priority: 6,
      isPreset: true,
      isStandardPort: false,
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

  List<ShortDramaSourceConfig> _sources = [];
  final Set<String> _seededPresetIds = {};
  final Map<String, ShortDramaItem> _favorites = {};
  final Map<String, ShortDramaWatchProgress> _progress = {};
  final Map<String, String> _pinnedSources = {};
  final List<String> _searchHistory = [];
  final List<String> _blockedTags = [];
  bool _tagFilterPaused = false;

  final Map<String, DateTime> _failedUrlCooldownUntil = {};
  final Map<String, int> _lineLatencyMs = {};
  final Map<String, int> _sourceFailureStreaks = {};
  final Map<String, DateTime> _sourceCooldownUntil = {};
  final Map<String, int> _sourceLatencyMs = {};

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
      namespace: 'short_drama_sources',
    );
    await _sourcesPayloads!.evacuateLegacyPayloads(
      prefixes: [_boardCachePrefix],
    );
    await _loadSourcesAndSeed();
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

  Future<void> _loadSourcesAndSeed() async {
    _sources = [];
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

    final rawSources = _sourcesBox.get(_sourcesKey);
    if (rawSources != null && rawSources.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawSources);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final cfg = ShortDramaSourceConfig.fromJson(
                Map<String, dynamic>.from(item),
              );
              if (cfg.id.isNotEmpty && cfg.apiBaseUrl.isNotEmpty) {
                _sources.add(cfg);
              }
            }
          }
        }
      } catch (_) {
        _sources = [];
      }
    }

    var changed = false;
    for (final preset in presetSources) {
      final existingIdx = _sources.indexWhere((item) => item.id == preset.id);
      if (_seededPresetIds.contains(preset.id)) {
        // 尊重用户删除：已记录预置但不在列表中的源不自动重装；仍在列表中的预置源同步最新白名单与端口元数据并保留用户启停状态。
        if (existingIdx >= 0 && _sources[existingIdx].isPreset) {
          final existing = _sources[existingIdx];
          final synced = preset.copyWith(
            enabled: existing.enabled,
            lastError: existing.lastError,
          );
          if (jsonEncode(existing.toJson()) != jsonEncode(synced.toJson())) {
            _sources[existingIdx] = synced;
            changed = true;
          }
        }
        continue;
      }
      _seededPresetIds.add(preset.id);
      if (existingIdx < 0) {
        _sources.add(preset);
      }
      changed = true;
    }

    _sources.sort((a, b) => a.priority.compareTo(b.priority));
    if (changed) {
      await _sourcesBox.put(
        _seededPresetsKey,
        jsonEncode(_seededPresetIds.toList()),
      );
      await _sourcesBox.put(
        _sourcesKey,
        jsonEncode([for (final s in _sources) s.toJson()]),
      );
    }
  }

  void _loadState() {
    _favorites.clear();
    final rawFav = _stateBox.get(_favoritesKey);
    if (rawFav != null && rawFav.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawFav);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is Map) {
              final item = ShortDramaItem.fromJson(
                Map<String, dynamic>.from(v),
              );
              if (item.id.isNotEmpty) _favorites[k] = item;
            }
          });
        }
      } catch (_) {}
    }

    _progress.clear();
    final rawProg = _stateBox.get(_progressKey);
    if (rawProg != null && rawProg.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawProg);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is Map) {
              final entry = ShortDramaWatchProgress.fromJson(
                Map<String, dynamic>.from(v),
              );
              if (entry.dramaId.isNotEmpty && entry.item.title.isNotEmpty) {
                _progress[k] = entry;
              }
            }
          });
        }
      } catch (_) {}
    }

    _pinnedSources.clear();
    final rawPinned = _stateBox.get(_pinnedSourceKey);
    if (rawPinned != null && rawPinned.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPinned);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is String && k.isNotEmpty && v.isNotEmpty) {
              _pinnedSources[k] = v;
            }
          });
        }
      } catch (_) {}
    }

    _searchHistory.clear();
    final rawHistory = _stateBox.get(_searchHistoryKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawHistory);
        if (decoded is List) {
          final seen = <String>{};
          for (final item in decoded) {
            if (item is String) {
              final trimmed = item.trim();
              final key = trimmed.toLowerCase();
              if (trimmed.isNotEmpty && seen.add(key)) {
                _searchHistory.add(trimmed);
                if (_searchHistory.length >= maxSearchHistoryEntries) break;
              }
            }
          }
        }
      } catch (_) {}
    }

    _blockedTags.clear();
    final rawBlocked = _stateBox.get(_blockedTagsKey);
    if (rawBlocked != null && rawBlocked.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawBlocked);
        if (decoded is List) {
          final seen = <String>{};
          for (final item in decoded) {
            if (item is String) {
              final trimmed = item.trim();
              final key = normalizeShortDramaTag(trimmed);
              if (trimmed.isNotEmpty && seen.add(key)) {
                _blockedTags.add(trimmed);
                if (_blockedTags.length >= maxBlockedTags) break;
              }
            }
          }
        }
      } catch (_) {}
    }

    _tagFilterPaused = _stateBox.get(_tagFilterPausedKey) == '1';
  }

  List<ShortDramaSourceConfig> get sources => List.unmodifiable(_sources);
  List<ShortDramaItem> get favoriteItems => _favorites.values.toList();
  List<String> get searchHistory => List.unmodifiable(_searchHistory);
  List<String> get blockedTags => List.unmodifiable(_blockedTags);
  bool get tagFilterPaused => _tagFilterPaused;
  bool get isTagFilteringActive =>
      !_tagFilterPaused && _blockedTags.isNotEmpty;

  /// 若剧目标签命中已启用的屏蔽规则，返回命中的标签名；否则返回 null。
  String? blockedTagReason(Iterable<String> tags) {
    if (!isTagFilteringActive) return null;
    final blockedKeys = {
      for (final tag in _blockedTags) normalizeShortDramaTag(tag),
    };
    for (final tag in tags) {
      final key = normalizeShortDramaTag(tag);
      if (key.isNotEmpty && blockedKeys.contains(key)) {
        return tag.trim();
      }
    }
    return null;
  }

  bool isTagBlocked(String tag) {
    final key = normalizeShortDramaTag(tag);
    if (key.isEmpty) return false;
    return _blockedTags.any((item) => normalizeShortDramaTag(item) == key);
  }

  List<ShortDramaWatchProgress> get recentProgress {
    final list = _progress.values.toList(growable: false);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  bool isFavorite(String dramaId) => _favorites.containsKey(dramaId);
  ShortDramaWatchProgress? progressFor(String dramaId) => _progress[dramaId];
  String? pinnedSourceId(String dramaId) => _pinnedSources[dramaId];

  Future<void> _persistSources() async {
    await _sourcesBox.put(
      _sourcesKey,
      jsonEncode([for (final s in _sources) s.toJson()]),
    );
  }

  Future<void> _upsertSourceUnlocked(ShortDramaSourceConfig config) async {
    await ensureInitialized();
    final idx = _sources.indexWhere((s) => s.id == config.id);
    if (idx >= 0) {
      _sources[idx] = config;
    } else {
      _sources.add(config);
    }
    _sources.sort((a, b) => a.priority.compareTo(b.priority));
    await _persistSources();
    notifyListeners();
  }

  Future<void> upsertSource(ShortDramaSourceConfig config) =>
      _writes.run(() => _upsertSourceUnlocked(config));

  Future<void> setSourceEnabled(String id, bool enabled) =>
      _writes.run(() async {
        await ensureInitialized();
        final idx = _sources.indexWhere((s) => s.id == id);
        if (idx < 0) return;
        await _upsertSourceUnlocked(_sources[idx].copyWith(enabled: enabled));
      });

  Future<void> removeSource(String id) => _writes.run(() async {
    await ensureInitialized();
    _sources.removeWhere((s) => s.id == id);
    await _persistSources();
    notifyListeners();
  });

  Future<void> toggleFavorite(ShortDramaItem item) => _writes.run(() async {
    await ensureInitialized();
    if (_favorites.containsKey(item.id)) {
      _favorites.remove(item.id);
    } else {
      _favorites[item.id] = item;
    }
    await _stateBox.put(
      _favoritesKey,
      jsonEncode({
        for (final entry in _favorites.entries)
          entry.key: entry.value.toJson(),
      }),
    );
    notifyListeners();
  });

  /// 批量取消追剧（多选管理）。
  Future<void> removeFavorites(Iterable<String> dramaIds) =>
      _writes.run(() async {
        await ensureInitialized();
        var changed = false;
        for (final id in dramaIds) {
          if (_favorites.remove(id) != null) {
            changed = true;
          }
        }
        if (!changed) return;
        await _stateBox.put(
          _favoritesKey,
          jsonEncode({
            for (final entry in _favorites.entries)
              entry.key: entry.value.toJson(),
          }),
        );
        notifyListeners();
      });

  Future<void> saveWatchProgress({
    required ShortDramaItem item,
    required int episodeIndex,
    required String episodeTitle,
    required int positionMs,
    required int durationMs,
    String preferredSourceId = '',
  }) => _writes.run(() async {
    await ensureInitialized();
    final safeDuration = durationMs > 0 ? durationMs : 0;
    final safePosition = safeDuration > 0
        ? positionMs.clamp(0, safeDuration)
        : (positionMs < 0 ? 0 : positionMs);
    _progress[item.id] = ShortDramaWatchProgress(
      dramaId: item.id,
      episodeIndex: episodeIndex,
      episodeTitle: episodeTitle,
      positionMs: safePosition,
      durationMs: safeDuration,
      updatedAt: DateTime.now(),
      item: item,
      preferredSourceId: preferredSourceId,
    );
    if (_progress.length > maxProgressEntries) {
      final sorted = _progress.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final old in sorted.skip(maxProgressEntries)) {
        _progress.remove(old.dramaId);
      }
    }
    await _stateBox.put(
      _progressKey,
      jsonEncode({
        for (final entry in _progress.entries) entry.key: entry.value.toJson(),
      }),
    );
    notifyListeners();
  });

  Future<void> removeProgress(String dramaId) => _writes.run(() async {
    await ensureInitialized();
    if (_progress.remove(dramaId) == null) return;
    await _stateBox.put(
      _progressKey,
      jsonEncode({
        for (final entry in _progress.entries) entry.key: entry.value.toJson(),
      }),
    );
    notifyListeners();
  });

  Future<void> clearAllProgress() => _writes.run(() async {
    await ensureInitialized();
    if (_progress.isEmpty) return;
    _progress.clear();
    await _stateBox.put(_progressKey, jsonEncode(const <String, dynamic>{}));
    notifyListeners();
  });

  Future<void> addSearchHistory(String rawKeyword) => _writes.run(() async {
    await ensureInitialized();
    final trimmed = rawKeyword.trim();
    if (trimmed.isEmpty) return;
    final key = trimmed.toLowerCase();
    _searchHistory.removeWhere((item) => item.toLowerCase() == key);
    _searchHistory.insert(0, trimmed);
    if (_searchHistory.length > maxSearchHistoryEntries) {
      _searchHistory.removeRange(
        maxSearchHistoryEntries,
        _searchHistory.length,
      );
    }
    await _stateBox.put(_searchHistoryKey, jsonEncode(_searchHistory));
    notifyListeners();
  });

  Future<void> removeSearchHistory(String rawKeyword) => _writes.run(() async {
    await ensureInitialized();
    final key = rawKeyword.trim().toLowerCase();
    final before = _searchHistory.length;
    _searchHistory.removeWhere((item) => item.toLowerCase() == key);
    if (_searchHistory.length == before) return;
    await _stateBox.put(_searchHistoryKey, jsonEncode(_searchHistory));
    notifyListeners();
  });

  Future<void> clearSearchHistory() => _writes.run(() async {
    await ensureInitialized();
    if (_searchHistory.isEmpty) return;
    _searchHistory.clear();
    await _stateBox.put(_searchHistoryKey, jsonEncode(const <String>[]));
    notifyListeners();
  });

  Future<void> blockTag(String rawTag) => _writes.run(() async {
    await ensureInitialized();
    final trimmed = rawTag.trim();
    final key = normalizeShortDramaTag(trimmed);
    if (trimmed.isEmpty || key.isEmpty) return;
    if (_blockedTags.any((item) => normalizeShortDramaTag(item) == key)) {
      return;
    }
    _blockedTags.insert(0, trimmed);
    if (_blockedTags.length > maxBlockedTags) {
      _blockedTags.removeRange(maxBlockedTags, _blockedTags.length);
    }
    await _stateBox.put(_blockedTagsKey, jsonEncode(_blockedTags));
    notifyListeners();
  });

  Future<void> unblockTag(String rawTag) => _writes.run(() async {
    await ensureInitialized();
    final key = normalizeShortDramaTag(rawTag);
    final before = _blockedTags.length;
    _blockedTags.removeWhere((item) => normalizeShortDramaTag(item) == key);
    if (_blockedTags.length == before) return;
    await _stateBox.put(_blockedTagsKey, jsonEncode(_blockedTags));
    notifyListeners();
  });

  Future<void> clearBlockedTags() => _writes.run(() async {
    await ensureInitialized();
    if (_blockedTags.isEmpty) return;
    _blockedTags.clear();
    await _stateBox.put(_blockedTagsKey, jsonEncode(const <String>[]));
    notifyListeners();
  });

  Future<void> setTagFilterPaused(bool paused) => _writes.run(() async {
    await ensureInitialized();
    if (_tagFilterPaused == paused) return;
    _tagFilterPaused = paused;
    await _stateBox.put(_tagFilterPausedKey, paused ? '1' : '0');
    notifyListeners();
  });

  Future<void> setPinnedSourceId(String dramaId, String? sourceId) =>
      _writes.run(() async {
        await ensureInitialized();
        if (sourceId == null || sourceId.isEmpty) {
          _pinnedSources.remove(dramaId);
        } else {
          _pinnedSources[dramaId] = sourceId;
        }
        await _stateBox.put(_pinnedSourceKey, jsonEncode(_pinnedSources));
        notifyListeners();
      });

  ({List<ShortDramaItem> items, DateTime? fetchedAt}) loadCachedBoard(
    HongguoBoard board,
  ) {
    if (!_initialized) {
      return (items: const [], fetchedAt: null);
    }
    final raw = _sourcesPayloads?.readSync('$_boardCachePrefix${board.name}');
    if (raw == null || raw.isEmpty) {
      return (items: const [], fetchedAt: null);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final fetchedAt = decoded['fetchedAt'] is String
            ? DateTime.tryParse(decoded['fetchedAt'] as String)
            : null;
        final list = [
          for (final item in (decoded['items'] as List? ?? const []))
            if (item is Map)
              ShortDramaItem.fromJson(Map<String, dynamic>.from(item)),
        ];
        return (items: list, fetchedAt: fetchedAt);
      }
    } catch (_) {}
    return (items: const [], fetchedAt: null);
  }

  Future<void> saveCachedBoard(
    HongguoBoard board,
    List<ShortDramaItem> items, {
    DateTime? fetchedAt,
  }) => _writes.run(() async {
    if (!await tryEnsureInitialized()) return;
    await _sourcesPayloads!.write(
      '$_boardCachePrefix${board.name}',
      jsonEncode({
        'fetchedAt': (fetchedAt ?? DateTime.now()).toIso8601String(),
        'items': [for (final item in items.take(90)) item.toJson()],
      }),
    );
  });

  // === 线路健康与延迟遥测（内存态；连续失败达阈值进入短窗口避让）===

  void markLineFailed(String url, {String? sourceId, DateTime? now}) {
    final cur = now ?? DateTime.now();
    _failedUrlCooldownUntil[url] = cur.add(lineFailureCooldown);
    if (sourceId != null && sourceId.isNotEmpty) {
      final streak = (_sourceFailureStreaks[sourceId] ?? 0) + 1;
      _sourceFailureStreaks[sourceId] = streak;
      if (streak >= sourceFailureThreshold) {
        _sourceCooldownUntil[sourceId] = cur.add(sourceFailureCooldown);
      }
    }
  }

  bool isLineCoolingDown(String url, {DateTime? now}) {
    final until = _failedUrlCooldownUntil[url];
    if (until == null) return false;
    final cur = now ?? DateTime.now();
    if (!cur.isBefore(until)) {
      _failedUrlCooldownUntil.remove(url);
      return false;
    }
    return true;
  }

  bool isSourceCoolingDown(String sourceId, {DateTime? now}) {
    if (sourceId.isEmpty) return false;
    final until = _sourceCooldownUntil[sourceId];
    if (until == null) return false;
    final cur = now ?? DateTime.now();
    if (!cur.isBefore(until)) {
      _sourceCooldownUntil.remove(sourceId);
      _sourceFailureStreaks.remove(sourceId);
      return false;
    }
    return true;
  }

  int sourceFailureStreak(String sourceId) =>
      _sourceFailureStreaks[sourceId] ?? 0;

  void markLineSucceeded(String url, {String? sourceId, int? latencyMs}) {
    _failedUrlCooldownUntil.remove(url);
    if (latencyMs != null && latencyMs >= 0) {
      _lineLatencyMs[url] = latencyMs;
    }
    if (sourceId != null && sourceId.isNotEmpty) {
      _sourceFailureStreaks.remove(sourceId);
      _sourceCooldownUntil.remove(sourceId);
      if (latencyMs != null && latencyMs >= 0) {
        _sourceLatencyMs[sourceId] = latencyMs;
      }
    }
  }

  int? lineLatencyMs(String url) => _lineLatencyMs[url];
  int? sourceLatencyMs(String sourceId) => _sourceLatencyMs[sourceId];

  /// 优先返回单集 URL 实测延迟，未测时回退同来源站最新实测延迟（无记录返回 null，不伪造数值）。
  int? bestMeasuredLatencyMs({required String url, required String sourceId}) =>
      _lineLatencyMs[url] ?? _sourceLatencyMs[sourceId];

  /// 仅当该线路或来源站处于冷却避让期时返回 true。
  bool isResolvedLineCoolingDown(
    ShortDramaResolvedLine line, {
    DateTime? now,
  }) {
    if (isSourceCoolingDown(line.sourceId, now: now)) return true;
    if (line.episodes.isNotEmpty &&
        isLineCoolingDown(line.episodes.first.url, now: now)) {
      return true;
    }
    return false;
  }
}
