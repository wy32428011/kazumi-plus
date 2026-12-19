import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 红果官方公开实时榜单。
enum HongguoBoard {
  hotPlay('热播榜', 'all', 'hot_play'),
  newRank('新剧榜', 'all', 'new_rank'),
  hotSearch('热搜榜', 'all', 'hot_search'),
  comicHot('漫剧热播', 'comic_series_rank', 'comic_series_hot_play'),
  comicNew('漫剧新剧', 'comic_series_rank', 'comic_series_new_rank');

  const HongguoBoard(this.label, this.selectedItems, this.subSelectedItems);

  final String label;
  final String selectedItems;
  final String subSelectedItems;

  static HongguoBoard parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => HongguoBoard.hotPlay,
  );
}

/// 短剧流派与题材分类（不包含任何擦边分类）。
enum ShortDramaCategory {
  all('全部'),
  urban('现代都市'),
  costume('古装仙侠'),
  twist('反转爽剧'),
  suspense('脑洞悬疑'),
  timeTravel('穿越年代'),
  romance('言情甜宠'),
  aiComic('AI漫剧');

  const ShortDramaCategory(this.label);
  final String label;

  static ShortDramaCategory parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => ShortDramaCategory.all,
  );
}

/// 公开无加密短剧采集源配置。
class ShortDramaSourceConfig {
  const ShortDramaSourceConfig({
    required this.id,
    required this.name,
    required this.apiBaseUrl,
    required this.allAllowedCategoryIds,
    this.categoryIds = const {},
    this.enabled = true,
    this.priority = 100,
    this.isPreset = false,
    this.isStandardPort = true,
    this.lastError,
  });

  final String id;
  final String name;
  final String apiBaseUrl;
  final List<int> allAllowedCategoryIds;
  final Map<String, List<int>> categoryIds;
  final bool enabled;
  final int priority;
  final bool isPreset;
  final bool isStandardPort;
  final String? lastError;

  List<int> categoryIdsFor(ShortDramaCategory category) {
    if (category == ShortDramaCategory.all) return allAllowedCategoryIds;
    final mapped = categoryIds[category.name];
    if (mapped != null && mapped.isNotEmpty) return mapped;
    return const [];
  }

  ShortDramaSourceConfig copyWith({
    String? id,
    String? name,
    String? apiBaseUrl,
    List<int>? allAllowedCategoryIds,
    Map<String, List<int>>? categoryIds,
    bool? enabled,
    int? priority,
    bool? isPreset,
    bool? isStandardPort,
    String? lastError,
    bool clearLastError = false,
  }) => ShortDramaSourceConfig(
    id: id ?? this.id,
    name: name ?? this.name,
    apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
    allAllowedCategoryIds:
        allAllowedCategoryIds ?? this.allAllowedCategoryIds,
    categoryIds: categoryIds ?? this.categoryIds,
    enabled: enabled ?? this.enabled,
    priority: priority ?? this.priority,
    isPreset: isPreset ?? this.isPreset,
    isStandardPort: isStandardPort ?? this.isStandardPort,
    lastError: clearLastError ? null : (lastError ?? this.lastError),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'apiBaseUrl': apiBaseUrl,
    'allAllowedCategoryIds': allAllowedCategoryIds,
    'categoryIds': categoryIds,
    'enabled': enabled,
    'priority': priority,
    'isPreset': isPreset,
    'isStandardPort': isStandardPort,
    'lastError': lastError,
  };

  factory ShortDramaSourceConfig.fromJson(Map<String, dynamic> json) {
    final rawMap = json['categoryIds'] as Map? ?? const {};
    final parsedMap = <String, List<int>>{};
    rawMap.forEach((k, v) {
      if (k is String && v is List) {
        parsedMap[k] = [
          for (final item in v)
            if (item is num) item.toInt(),
        ];
      }
    });
    return ShortDramaSourceConfig(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '自定义短剧源',
      apiBaseUrl: json['apiBaseUrl'] as String? ?? '',
      allAllowedCategoryIds: [
        for (final item in (json['allAllowedCategoryIds'] as List? ?? const []))
          if (item is num) item.toInt(),
      ],
      categoryIds: parsedMap,
      enabled: json['enabled'] as bool? ?? true,
      priority: (json['priority'] as num?)?.toInt() ?? 100,
      isPreset: json['isPreset'] as bool? ?? false,
      isStandardPort: json['isStandardPort'] as bool? ?? true,
      lastError: json['lastError'] as String?,
    );
  }
}

/// 红果短剧条目（统一承载红果官方榜单元数据与公开源直达剧目）。
class ShortDramaItem {
  const ShortDramaItem({
    required this.id,
    required this.title,
    this.coverUrl = '',
    this.intro = '',
    this.tags = const [],
    this.episodeCount,
    this.heatText = '',
    this.rank,
    this.updatedAt = '',
    this.originLabel = '红果榜单',
    this.directSourceId,
    this.directVodId,
  });

  /// 稳定主键：`hg:<series_id>` 或 `sd:<sourceId>:<vodId>`。
  final String id;
  final String title;
  final String coverUrl;
  final String intro;
  final List<String> tags;
  final int? episodeCount;
  final String heatText;
  final int? rank;
  final String updatedAt;
  final String originLabel;
  final String? directSourceId;
  final String? directVodId;

  bool get isFromHongguo => id.startsWith('hg:');

  /// 红果官方剧集编号（非红果榜单条目返回 null）。
  String? get hongguoSeriesId {
    if (!id.startsWith('hg:')) return null;
    final sid = id.substring(3).trim();
    return sid.isEmpty ? null : sid;
  }

  /// 红果官方网页播放页链接（供公开无加密源暂未同步时在外部浏览器查看官方试看/入口）。
  String? get hongguoWebUrl {
    final sid = hongguoSeriesId;
    if (sid == null) return null;
    return 'https://hongguoduanju.com/player/$sid';
  }

  String get stableStorageKey =>
      sha256.convert(utf8.encode(id)).toString().substring(0, 24);

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'coverUrl': coverUrl,
    'intro': intro,
    'tags': tags,
    'episodeCount': episodeCount,
    'heatText': heatText,
    'rank': rank,
    'updatedAt': updatedAt,
    'originLabel': originLabel,
    'directSourceId': directSourceId,
    'directVodId': directVodId,
  };

  factory ShortDramaItem.fromJson(Map<String, dynamic> json) => ShortDramaItem(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    coverUrl: json['coverUrl'] as String? ?? '',
    intro: json['intro'] as String? ?? '',
    tags: [
      for (final item in (json['tags'] as List? ?? const []))
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ],
    episodeCount: (json['episodeCount'] as num?)?.toInt(),
    heatText: json['heatText'] as String? ?? '',
    rank: (json['rank'] as num?)?.toInt(),
    updatedAt: json['updatedAt'] as String? ?? '',
    originLabel: json['originLabel'] as String? ?? '红果榜单',
    directSourceId: json['directSourceId'] as String?,
    directVodId: json['directVodId'] as String?,
  );
}

/// 短剧单集播放项（1-based 序号）。
class ShortDramaEpisode {
  const ShortDramaEpisode({
    required this.index,
    required this.title,
    required this.url,
  });

  final int index;
  final String title;
  final String url;
}

/// 单条可播放短剧线路（按来源站与线路隔离，兼容直链流与 XPath 网页嗅探播放页）。
class ShortDramaResolvedLine {
  const ShortDramaResolvedLine({
    required this.sourceId,
    required this.sourceName,
    required this.vodId,
    required this.episodes,
    this.roadName = '',
    this.isStandardPort = true,
    this.isMergedCollection = false,
    this.remarks = '',
    this.apiBaseUrl = '',
    this.coverUrl = '',
    this.intro = '',
    this.userAgent = '',
    this.customReferer = '',
    this.useLegacyParser = false,
    this.adBlocker = false,
    this.requiresWebviewSniff = false,
    this.isXPathRule = false,
  });

  final String sourceId;
  final String sourceName;
  final String vodId;
  final List<ShortDramaEpisode> episodes;
  final String roadName;
  final bool isStandardPort;
  final bool isMergedCollection;
  final String remarks;
  final String apiBaseUrl;
  final String coverUrl;
  final String intro;
  final String userAgent;
  final String customReferer;
  final bool useLegacyParser;
  final bool adBlocker;
  final bool requiresWebviewSniff;
  final bool isXPathRule;

  /// 用于切源列表与选集标题的展示名称（多线路时附带线路名）。
  String get displayName =>
      roadName.isEmpty || roadName == sourceName
          ? sourceName
          : '$sourceName · $roadName';

  /// 用于本会话失败隔离的唯一线路键（避免同站多线路互相误伤）。
  String get lineKey =>
      roadName.isEmpty ? '$sourceId::$vodId' : '$sourceId::$vodId::$roadName';

  String get hostLabel {
    if (episodes.isEmpty) return '';
    final uri = Uri.tryParse(episodes.first.url);
    if (uri == null || uri.host.isEmpty) return '';
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  String get referer {
    final explicit = customReferer.trim();
    if (explicit.isNotEmpty) return explicit;
    final uri = Uri.tryParse(apiBaseUrl);
    if (uri == null || uri.host.isEmpty) return '';
    return '${uri.scheme}://${uri.host}/';
  }
}

/// 本机保存的红果短剧观看记录与断点续播进度。
class ShortDramaWatchProgress {
  const ShortDramaWatchProgress({
    required this.dramaId,
    required this.episodeIndex,
    required this.episodeTitle,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
    required this.item,
    this.preferredSourceId = '',
  });

  final String dramaId;
  final int episodeIndex;
  final String episodeTitle;
  final int positionMs;
  final int durationMs;
  final DateTime updatedAt;
  final ShortDramaItem item;
  final String preferredSourceId;

  int get positionSeconds => positionMs ~/ 1000;

  double get ratio {
    if (durationMs <= 0) return 0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
    'dramaId': dramaId,
    'episodeIndex': episodeIndex,
    'episodeTitle': episodeTitle,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'updatedAt': updatedAt.toIso8601String(),
    'item': item.toJson(),
    'preferredSourceId': preferredSourceId,
  };

  factory ShortDramaWatchProgress.fromJson(Map<String, dynamic> json) =>
      ShortDramaWatchProgress(
        dramaId: json['dramaId'] as String? ?? '',
        episodeIndex: (json['episodeIndex'] as num?)?.toInt() ?? 0,
        episodeTitle: json['episodeTitle'] as String? ?? '',
        positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        updatedAt:
            DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        item: ShortDramaItem.fromJson(
          Map<String, dynamic>.from(json['item'] as Map? ?? const {}),
        ),
        preferredSourceId: json['preferredSourceId'] as String? ?? '',
      );
}

/// 路由至 `/short-drama/play` 的播放参数。
class ShortDramaPlaybackArgs {
  const ShortDramaPlaybackArgs({
    required this.item,
    required this.lines,
    this.initialLineIndex = 0,
    this.initialEpisodeIndex = 0,
    this.startFromBeginning = false,
  });

  final ShortDramaItem item;
  final List<ShortDramaResolvedLine> lines;
  final int initialLineIndex;
  final int initialEpisodeIndex;
  final bool startFromBeginning;
}

/// 短剧结束态推荐池中的轮换结果。
class ShortDramaRecommendationBatch {
  const ShortDramaRecommendationBatch({
    required this.items,
    required this.nextCursor,
    required this.wrapped,
    required this.poolSize,
  });

  final List<ShortDramaItem> items;
  final int nextCursor;
  final bool wrapped;
  final int poolSize;
}

/// 播完当前集后「即将连播下一集」的倒计时浮层状态。
class ShortDramaUpcomingNext {
  const ShortDramaUpcomingNext({
    required this.episodeIndex,
    required this.episodeTitle,
    required this.remainingSeconds,
  });

  final int episodeIndex;
  final String episodeTitle;
  final int remainingSeconds;
}

/// 提取主机名对应的域名族（后两段，用于线路健康与诊断折叠显示）。
String shortDramaDomainFamily(String rawUrlOrHost) {
  final raw = rawUrlOrHost.trim();
  if (raw.isEmpty) return '';
  final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
  final host = (uri?.host ?? raw).toLowerCase().trim();
  if (host.isEmpty) return '';
  final parts = host.split('.').where((p) => p.isNotEmpty).toList();
  if (parts.length <= 2) return host;
  // IPv4 地址原样保留
  if (parts.length == 4 && parts.every((p) => int.tryParse(p) != null)) {
    return host;
  }
  return parts.sublist(parts.length - 2).join('.');
}

/// 归一化短剧标签键（忽略大小写与前后空白）。
String normalizeShortDramaTag(String raw) => raw.trim().toLowerCase();
