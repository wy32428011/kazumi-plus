import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/plugins/api_rule_config.dart';
import 'package:kazumi/plugins/catalog_rule_config.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/plugin/catalog_rule_strategy.dart';
import 'package:kazumi/services/plugin/rule_engine.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/utils/async_single_flight.dart';
import 'package:kazumi/utils/episode_url.dart';

/// 公开无加密短剧全集回源、实时目录更新与多源聚合搜索服务。
///
/// 接入统一 [PluginsController] 规则体系：同时支持 `API`（直链 `.m3u8`/`.mp4`）与
/// `XPath + 网页嗅探` 短剧规则；保留严格剧名/季号匹配、擦边内容黑名单、标准 443 端口优选
/// 及老版本 `ShortDramaRepository` 单元测试与自定义源平滑兼容。
class ShortDramaSourceService extends ChangeNotifier {
  ShortDramaSourceService({
    ShortDramaRepository? repository,
    PluginsController? pluginsController,
    RuleEngine? ruleEngine,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? ShortDramaRepository.instance,
       _pluginsController = pluginsController,
       _ruleEngine = ruleEngine ?? RuleEngine(),
       _textFetcher = textFetcher;

  static const CatalogRuleStrategy _catalogStrategy = CatalogRuleStrategy();

  static const List<String> _blockedCategoryWords = [
    '擦边',
    '福利',
    '成人',
    '伦理',
    '写真',
    '情色',
    '午夜',
  ];

  static const List<String> _safeShortDramaSubTags = [
    '短剧',
    '爽剧',
    '反转',
    '总裁',
    '言情',
    '甜宠',
    '重生',
    '穿越',
    '脑洞',
    '漫剧',
    '逆袭',
    '女频',
  ];

  static final RegExp _directMediaExtPattern = RegExp(
    r'\.(m3u8|mp4|mkv|webm|mov|avi|m4v|ts)$',
    caseSensitive: false,
  );

  final ShortDramaRepository _repository;
  final PluginsController? _pluginsController;
  final RuleEngine _ruleEngine;
  final Future<String> Function(String url)? _textFetcher;

  final Map<ShortDramaCategory, List<ShortDramaItem>> _latestByCategory = {};
  final Map<ShortDramaCategory, int> _latestPage = {};
  final Map<ShortDramaCategory, bool> _latestHasMore = {};
  final Map<ShortDramaCategory, DateTime> _latestFetchedAt = {};
  final Set<ShortDramaCategory> _loadingCategories = {};
  final Set<ShortDramaCategory> _loadingMoreCategories = {};
  final Map<ShortDramaCategory, AsyncSingleFlight<void>> _categoryFlights = {
    for (final cat in ShortDramaCategory.values) cat: AsyncSingleFlight<void>(),
  };
  final Map<
    String,
    ({
      List<ShortDramaResolvedLine> lines,
      DateTime fetchedAt,
      String sourceSignature,
    })
  >
  _resolvedLinesCache = {};
  final AsyncSingleFlight<void> _legacyMigrationFlight =
      AsyncSingleFlight<void>();
  String? _latestError;
  bool _legacyMigrated = false;

  static const Duration latestCacheMaxAge = Duration(minutes: 5);
  static const Duration resolveCacheMaxAge = Duration(minutes: 3);
  static const int _maxResolveCacheEntries = 40;
  static const int _maxLatestPages = 10;

  ShortDramaRepository get repository => _repository;
  PluginsController? get pluginsController => _pluginsController;

  /// 是否已挂载统一规则控制器。
  bool get usesUnifiedPlugins => _pluginsController != null;

  /// 全部支持红果短剧频道的规则（含已停用，供短剧源管理页展示）。
  List<Plugin> get shortDramaPlugins {
    final controller = _pluginsController;
    if (controller == null) return const [];
    return [
      for (final plugin in controller.pluginList)
        if (isShortDramaPlugin(plugin)) plugin,
    ];
  }

  /// 当前已启用的短剧规则列表（按规则管理器中的拖拽排序）。
  List<Plugin> get enabledShortDramaPlugins => [
    for (final plugin in shortDramaPlugins)
      if (plugin.enabled) plugin,
  ];

  List<ShortDramaItem> latestItemsFor(ShortDramaCategory cat) =>
      _latestByCategory[cat] ?? const [];
  bool isLoadingCategory(ShortDramaCategory cat) =>
      _loadingCategories.contains(cat);
  bool isLoadingMoreLatest(ShortDramaCategory cat) =>
      _loadingMoreCategories.contains(cat);
  bool latestHasMore(ShortDramaCategory cat) => _latestHasMore[cat] ?? true;
  DateTime? latestFetchedAt(ShortDramaCategory cat) => _latestFetchedAt[cat];
  String? get latestError => _latestError;

  void trimMemory() {
    _resolvedLinesCache.clear();
    if (_loadingCategories.isNotEmpty ||
        _loadingMoreCategories.isNotEmpty ||
        _latestByCategory.isEmpty) {
      return;
    }
    _latestByCategory.clear();
    _latestPage.clear();
    _latestHasMore.clear();
    _latestFetchedAt.clear();
    _latestError = null;
    notifyListeners();
  }

  /// 对「最新全集」当前已拉取条目执行本地洗牌（「换一批」淘片）。
  void shuffleLatest(ShortDramaCategory category) {
    final current = _latestByCategory[category];
    if (current == null || current.length < 2) return;
    final copy = List<ShortDramaItem>.of(current)..shuffle(Random());
    _latestByCategory[category] = copy;
    notifyListeners();
  }

  /// 静默刷新已过期但已有内容的「最新全集」列表（回前台 / 定时巡检用）。
  Future<void> refreshLatestIfStale(
    ShortDramaCategory category, {
    Duration minGap = const Duration(seconds: 30),
    Duration maxAge = latestCacheMaxAge,
  }) async {
    if (_loadingCategories.contains(category) ||
        _loadingMoreCategories.contains(category)) {
      return;
    }
    final fetchedAt = _latestFetchedAt[category];
    if (fetchedAt == null) return;
    final elapsed = DateTime.now().difference(fetchedAt);
    if (elapsed < minGap || elapsed < maxAge) return;
    await loadLatestFeed(category, silent: true);
  }

  void invalidateResolvedCache([String? dramaId]) {
    if (dramaId == null) {
      _resolvedLinesCache.clear();
    } else {
      _resolvedLinesCache.remove(dramaId);
    }
  }

  static bool isShortDramaPlugin(Plugin plugin) =>
      plugin.supportedMediaTypes.contains(MediaKind.shortDrama.name) &&
      !plugin.requiresNewerClient;

  static String pluginSourceId(Plugin plugin) =>
      plugin.ruleId.isNotEmpty ? plugin.ruleId : pluginIdentityKey(plugin);

  static bool isDirectMediaUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      return false;
    }
    return _directMediaExtPattern.hasMatch(uri.path.toLowerCase());
  }

  static bool _isStandardPortUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.isEmpty) return true;
    return !uri.hasPort || uri.port == 443 || uri.port == 80;
  }

  static bool _isBlockedTypeName(String typeName) {
    final lower = typeName.toLowerCase();
    return _blockedCategoryWords.any(lower.contains);
  }

  static String _sanitizeHttpUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '';
    }
    return trimmed;
  }

  static String _resolveMaybeRelativeUrl(String baseUrl, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return _sanitizeHttpUrl(trimmed);
    }
    if (baseUrl.trim().isEmpty) return '';
    return _sanitizeHttpUrl(normalizeEpisodeUrl(baseUrl, trimmed));
  }

  /// 将老版本保存在 `plus_short_drama_sources_v1` 中的自定义 MacCMS 源平滑迁移进 `PluginsController`。
  Future<void> syncLegacyCustomSourcesIfNeeded() async {
    final controller = _pluginsController;
    if (controller == null) return;
    if (_legacyMigrated) return;
    await _legacyMigrationFlight.run(() async {
      if (_legacyMigrated) return;
      final ready = await _repository.tryEnsureInitialized();
      if (!ready) return;

      final customLegacy = _repository.sources
          .where((s) => !s.isPreset && s.apiBaseUrl.isNotEmpty)
          .toList(growable: false);
      if (customLegacy.isEmpty) {
        _legacyMigrated = true;
        return;
      }

      final toImport = <Plugin>[];
      for (final legacy in customLegacy) {
        final exists = controller.pluginList.any(
          (p) =>
              p.ruleId == legacy.id ||
              pluginNameKey(p.name) == pluginNameKey(legacy.name),
        );
        if (exists) continue;
        toImport.add(
          buildMacCmsShortDramaPlugin(
            ruleId: legacy.id,
            name: legacy.name,
            apiBaseUrl: legacy.apiBaseUrl,
            allowedCategoryIds: [
              for (final id in legacy.allAllowedCategoryIds) '$id',
            ],
            categoryGroups: {
              for (final entry in legacy.categoryIds.entries)
                entry.key: [for (final id in entry.value) '$id'],
            },
            enabled: legacy.enabled,
            isStandardPort: legacy.isStandardPort,
          ),
        );
      }
      if (toImport.isNotEmpty) {
        try {
          await controller.updatePlugins(toImport);
          _legacyMigrated = true;
        } catch (e) {
          KazumiLogger().w('ShortDramaSourceService: 迁移旧自定义短剧源失败', error: e);
        }
      } else {
        _legacyMigrated = true;
      }
    });
  }

  /// 剥离采集站附加在剧名尾部的版本/类型噪音标签（如 `    Ai`、`  漫剧`、`（全集）`），
  /// 不改动剧名正文。
  static String stripTitleNoise(String rawTitle) {
    var s = rawTitle.trim();
    if (s.isEmpty) return '';
    s = s.replaceAll(
      RegExp(
        r'(?:\s*[\[【(（]\s*(?:ai漫剧|ai短剧|ai真人版|ai版|ai|漫剧|短剧|爽剧|全集完结|全集|完结|合集|更新至全集)\s*[\]】)）])+\s*$',
        caseSensitive: false,
      ),
      '',
    );
    s = s.replaceAll(
      RegExp(
        r'(?:\s+(?:ai漫剧|ai短剧|ai真人版|ai版|ai|漫剧|短剧|爽剧|全集完结|全集|完结|合集))+\s*$',
        caseSensitive: false,
      ),
      '',
    );
    return s.trim();
  }

  /// 提取标题中显式的续集/季号整数（无季号返回 null），防止把第 2 季匹配成第 1 季。
  static int? extractSequelNumber(String rawTitle) {
    final s = stripTitleNoise(rawTitle);
    if (s.isEmpty) return null;

    const zhDigits = {
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
      '十': 10,
    };

    final seasonMatch = RegExp(
      r'第\s*(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*[季部]',
    ).firstMatch(s);
    if (seasonMatch != null) {
      final token = seasonMatch.group(1)!;
      final parsed = int.tryParse(token) ?? _parseZhNumber(token, zhDigits);
      if (parsed != null) return parsed;
    }

    final ofMatch = RegExp(r'之([二三四五六七八九十]|\d)\s*$').firstMatch(s);
    if (ofMatch != null) {
      final token = ofMatch.group(1)!;
      final parsed = int.tryParse(token) ?? _parseZhNumber(token, zhDigits);
      if (parsed != null) return parsed;
    }

    final romanMatch = RegExp(r'(?:\s|：|:)(II|III|IV|V)\s*$').firstMatch(s);
    if (romanMatch != null) {
      return switch (romanMatch.group(1)) {
        'II' => 2,
        'III' => 3,
        'IV' => 4,
        'V' => 5,
        _ => null,
      };
    }

    final trailingDigits = RegExp(r'[^\d](\d{1,2})\s*$').firstMatch(s);
    if (trailingDigits != null) {
      final numVal = int.tryParse(trailingDigits.group(1)!);
      if (numVal != null && numVal >= 1 && numVal <= 20) {
        return numVal;
      }
    }
    return null;
  }

  static int? _parseZhNumber(String token, Map<String, int> zhDigits) {
    if (zhDigits.containsKey(token)) return zhDigits[token];
    if (token.startsWith('十') && token.length == 2) {
      final unit = zhDigits[token[1]];
      return unit != null ? 10 + unit : null;
    }
    if (token.endsWith('十') && token.length == 2) {
      final tens = zhDigits[token[0]];
      return tens != null ? tens * 10 : null;
    }
    if (token.length == 3 && token[1] == '十') {
      final tens = zhDigits[token[0]];
      final unit = zhDigits[token[2]];
      if (tens != null && unit != null) return tens * 10 + unit;
    }
    return null;
  }

  /// 剥离标点、空白、采集噪音及季号词缀，提取核心短剧剧名。
  static String normalizeCoreTitle(String rawTitle) {
    var s = stripTitleNoise(rawTitle).toLowerCase();
    s = s.replaceAll(RegExp(r'第\s*(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*[季部]'), '');
    s = s.replaceAll(RegExp(r'之([二三四五六七八九十]|\d)\s*$'), '');
    s = s.replaceAll(RegExp(r'(?:\s|：|:)(ii|iii|iv|v)\s*$'), '');
    s = s.replaceAllMapped(RegExp(r'([^\d])\d{1,2}\s*$'), (m) => m.group(1)!);
    s = s.replaceAll(RegExp(r'[\s\p{P}\p{S}]+', unicode: true), '');
    return s;
  }

  static bool _sequelNumbersCompatible(String target, String candidate) {
    final targetSeq = extractSequelNumber(target);
    final candSeq = extractSequelNumber(candidate);
    if ((targetSeq ?? 1) != (candSeq ?? 1)) return false;
    if ((targetSeq == null) != (candSeq == null)) {
      if ((targetSeq ?? 1) > 1 || (candSeq ?? 1) > 1) return false;
    }
    return true;
  }

  /// 严格剧名匹配器：必须核心剧名一致且显式季号/续集号不冲突。
  static bool isStrictDramaTitleMatch(String target, String candidate) {
    if (!_sequelNumbersCompatible(target, candidate)) return false;
    final a = normalizeCoreTitle(target);
    final b = normalizeCoreTitle(candidate);
    if (a.isEmpty || b.isEmpty) return false;
    return a == b;
  }

  /// 提取含冒号副标题剧名的主标题前缀（如 `灵葫仙缘：凡夫问道` -> `灵葫仙缘`）。
  static String? extractColonMainTitle(String rawTitle) {
    final cleaned = stripTitleNoise(rawTitle);
    final m = RegExp(r'^([^:：]+)[：:](.+)$').firstMatch(cleaned);
    if (m == null) return null;
    final mainPart = m.group(1)!.trim();
    final subPart = m.group(2)!.trim();
    if (mainPart.isEmpty || subPart.isEmpty) return null;
    if (normalizeCoreTitle(mainPart).length < 4) return null;
    return mainPart;
  }

  /// 受限副标题回退匹配：仅当一方带 `：` 副标题且主标题（≥4 字）与另一方完整核心剧名完全一致、
  /// 且续集号严格兼容时匹配（例如红果《灵葫仙缘：凡夫问道》匹配 360 源《灵葫仙缘 Ai》）。
  static bool isSubtitlePrefixTitleMatch(String target, String candidate) {
    if (!_sequelNumbersCompatible(target, candidate)) return false;
    final targetMain = extractColonMainTitle(target);
    final candMain = extractColonMainTitle(candidate);
    final targetCore = normalizeCoreTitle(target);
    final candCore = normalizeCoreTitle(candidate);
    if (targetMain != null && candMain == null) {
      return normalizeCoreTitle(targetMain) == candCore;
    }
    if (candMain != null && targetMain == null) {
      return normalizeCoreTitle(candMain) == targetCore;
    }
    return false;
  }

  /// 生成按优先级排列的搜索关键词列表：首选清理后的完整剧名；若含冒号副标题或标点差异，提供安全回退词。
  static List<String> buildSearchQueries(String rawTitle) {
    final cleaned = stripTitleNoise(rawTitle);
    if (cleaned.isEmpty) return const [];
    final queries = <String>[cleaned];

    final mainByColon = extractColonMainTitle(cleaned);
    if (mainByColon != null && !queries.contains(mainByColon)) {
      queries.add(mainByColon);
    }

    final noPunct = cleaned
        .replaceAll(RegExp(r'[\p{P}\p{S}]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (noPunct.length >= 4 && !queries.contains(noPunct)) {
      final firstToken = noPunct.split(' ').first;
      if (firstToken.length >= 4 && !queries.contains(firstToken)) {
        queries.add(firstToken);
      }
    }
    return queries.take(2).toList(growable: false);
  }

  /// 解析 MacCMS `vod_play_from` 与 `vod_play_url`，仅保留 `.m3u8` 线路。
  static ShortDramaResolvedLine? parseMacCmsPlayableLine({
    required Map<String, dynamic> vod,
    required ShortDramaSourceConfig source,
  }) {
    final vodId = vod['vod_id']?.toString().trim() ?? '';
    if (vodId.isEmpty) return null;
    final typeName = (vod['type_name'] as String? ?? '').trim();
    if (_isBlockedTypeName(typeName)) return null;

    final rawFrom = (vod['vod_play_from'] as String? ?? '').trim();
    final rawPlay = (vod['vod_play_url'] as String? ?? '').trim();
    if (rawPlay.isEmpty) return null;

    final fromGroups = rawFrom.split(r'$$$');
    final playGroups = rawPlay.split(r'$$$');

    List<ShortDramaEpisode>? bestEpisodes;
    for (var i = 0; i < playGroups.length; i++) {
      final flag = i < fromGroups.length ? fromGroups[i].trim() : '';
      final group = playGroups[i].trim();
      if (group.isEmpty) continue;
      if (flag.isNotEmpty &&
          !flag.toLowerCase().contains('m3u8') &&
          !group.toLowerCase().contains('.m3u8')) {
        continue;
      }

      final eps = <ShortDramaEpisode>[];
      var epIndex = 1;
      for (final rawEntry in group.split('#')) {
        final trimmed = rawEntry.trim();
        if (trimmed.isEmpty) continue;
        final parts = trimmed.split(r'$');
        final String epTitle;
        final String epUrl;
        if (parts.length >= 2) {
          epTitle = parts.first.trim();
          epUrl = parts[1].trim();
        } else {
          epTitle = '第 $epIndex 集';
          epUrl = parts.first.trim();
        }
        final lowerUrl = epUrl.toLowerCase();
        if (!(lowerUrl.startsWith('http://') ||
                lowerUrl.startsWith('https://')) ||
            !lowerUrl.contains('.m3u8')) {
          continue;
        }
        eps.add(
          ShortDramaEpisode(
            index: epIndex,
            title: epTitle.isEmpty ? '第 $epIndex 集' : epTitle,
            url: epUrl,
          ),
        );
        epIndex++;
      }

      if (eps.isNotEmpty) {
        if (bestEpisodes == null || eps.length > bestEpisodes.length) {
          bestEpisodes = eps;
        }
      }
    }

    if (bestEpisodes == null || bestEpisodes.isEmpty) return null;

    final remarks = (vod['vod_remarks'] as String? ?? '').trim();
    final isMerged = _isMergedEpisodes(bestEpisodes, remarks: remarks);

    return ShortDramaResolvedLine(
      sourceId: source.id,
      sourceName: source.name,
      vodId: vodId,
      episodes: bestEpisodes,
      isStandardPort: source.isStandardPort,
      isMergedCollection: isMerged,
      remarks: remarks,
      apiBaseUrl: source.apiBaseUrl,
      coverUrl: _sanitizeHttpUrl(vod['vod_pic'] as String? ?? ''),
      intro: (vod['vod_blurb'] as String? ?? vod['vod_content'] as String? ?? '')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .trim(),
    );
  }

  static bool _isMergedEpisodes(
    List<ShortDramaEpisode> episodes, {
    String remarks = '',
  }) =>
      episodes.length == 1 &&
      (remarks.contains('全集') ||
          remarks.contains('完结') ||
          episodes.first.title.contains('全集'));

  /// 将统一规则引擎解析出的 [Road] 列表转换为 [ShortDramaResolvedLine]（同时兼容直链与 XPath 网页嗅探播放页）。
  static List<ShortDramaResolvedLine> linesFromPluginRoads({
    required Plugin plugin,
    required String vodId,
    required List<Road> roads,
    String remarks = '',
    String coverUrl = '',
    String intro = '',
  }) {
    if (roads.isEmpty) return const [];
    final isXPath =
        plugin.searchMode == RuleMode.xpath ||
        plugin.chapterMode == RuleMode.xpath;
    final allowWebviewSniff = isXPath || plugin.useWebview;
    final channel = plugin.catalog?.channels[MediaKind.shortDrama.name];
    final isStdPort =
        channel?.isStandardPort ?? _isStandardPortUrl(plugin.baseUrl);
    final sourceId = pluginSourceId(plugin);
    final explicitReferer = plugin.referer.trim().isNotEmpty
        ? plugin.referer.trim()
        : (plugin.baseUrl.trim().isNotEmpty
              ? '${plugin.baseUrl.trim().replaceFirst(RegExp(r'/+$'), '')}/'
              : '');

    final candidates =
        <({Road road, List<ShortDramaEpisode> episodes, bool needsSniff})>[];

    for (final road in roads) {
      final eps = <ShortDramaEpisode>[];
      var epIndex = 1;
      for (var i = 0; i < road.data.length; i++) {
        final rawUrl = road.data[i].trim();
        final resolvedUrl = _resolveMaybeRelativeUrl(plugin.baseUrl, rawUrl);
        if (resolvedUrl.isEmpty) continue;
        final isDirect = isDirectMediaUrl(resolvedUrl);
        if (!allowWebviewSniff && !isDirect) continue;

        final rawTitle = i < road.identifier.length
            ? road.identifier[i].trim()
            : '';
        eps.add(
          ShortDramaEpisode(
            index: epIndex,
            title: rawTitle.isEmpty ? '第 $epIndex 集' : rawTitle,
            url: resolvedUrl,
          ),
        );
        epIndex++;
      }
      if (eps.isEmpty) continue;
      final needsSniff = eps.any((e) => !isDirectMediaUrl(e.url));
      candidates.add((road: road, episodes: eps, needsSniff: needsSniff));
    }

    if (candidates.isEmpty) return const [];

    // 对纯 API 直链采集源（如 MacCMS 同时返回 m3u8 与其它直链分组），若多条均为直链且未开启网页嗅探，
    // 优先保留含 .m3u8 且集数最完整的线路；XPath / 网页嗅探源则保留全部线路供用户自由切线。
    final selected = (!allowWebviewSniff && candidates.length > 1)
        ? () {
            final hlsOnly = candidates
                .where(
                  (c) =>
                      c.road.name.toLowerCase().contains('m3u8') ||
                      c.episodes.first.url.toLowerCase().contains('.m3u8'),
                )
                .toList();
            final pool = hlsOnly.isNotEmpty ? hlsOnly : candidates;
            pool.sort((a, b) => b.episodes.length.compareTo(a.episodes.length));
            return [pool.first];
          }()
        : candidates;

    final multiRoads = selected.length > 1;
    return [
      for (final entry in selected)
        ShortDramaResolvedLine(
          sourceId: sourceId,
          sourceName: plugin.name,
          roadName: multiRoads ? entry.road.name : '',
          vodId: vodId,
          episodes: entry.episodes,
          isStandardPort: isStdPort,
          isMergedCollection: _isMergedEpisodes(
            entry.episodes,
            remarks: remarks,
          ),
          remarks: remarks,
          apiBaseUrl: plugin.baseUrl,
          coverUrl: _resolveMaybeRelativeUrl(plugin.baseUrl, coverUrl),
          intro: intro.replaceAll(RegExp(r'<[^>]*>'), '').trim(),
          userAgent: plugin.userAgent,
          customReferer: explicitReferer,
          useLegacyParser: plugin.useLegacyParser,
          adBlocker: plugin.adBlocker,
          requiresWebviewSniff: entry.needsSniff,
          isXPathRule: isXPath,
        ),
    ];
  }

  Future<void> ensureLatestLoaded(
    ShortDramaCategory category, {
    bool force = false,
  }) async {
    if (!force && (_latestByCategory[category]?.isNotEmpty ?? false)) {
      return;
    }
    await loadLatestFeed(category);
  }

  Future<void> loadLatestFeed(
    ShortDramaCategory category, {
    bool silent = false,
  }) {
    return _categoryFlights[category]!.run(() async {
      await _repository.tryEnsureInitialized();
      final hadItems = _latestByCategory[category]?.isNotEmpty ?? false;
      if (!silent || !hadItems) {
        _loadingCategories.add(category);
        _latestError = null;
        notifyListeners();
      }

      try {
        await syncLegacyCustomSourcesIfNeeded();
        final allRaw = await _fetchCategoryRawPage(category, page: 1);
        if (allRaw == null) {
          if (!silent || !hadItems) {
            _latestByCategory[category] = const [];
            _latestPage[category] = 1;
            _latestHasMore[category] = false;
          }
          return;
        }
        final merged = _dedupeAndSortLatest(allRaw);
        if (merged.isNotEmpty || !silent || !hadItems) {
          _latestByCategory[category] = merged;
          _latestPage[category] = 1;
          _latestHasMore[category] = merged.isNotEmpty;
          _latestFetchedAt[category] = DateTime.now();
          _latestError = null;
        }
      } catch (e) {
        if (!silent || !hadItems) {
          _latestError = '加载最新短剧失败：$e';
        }
        KazumiLogger().w('ShortDramaSourceService: 加载最新短剧失败', error: e);
      } finally {
        _loadingCategories.remove(category);
        notifyListeners();
      }
    });
  }

  /// 分页加载「最新全集」下一页并去重追加。
  Future<void> loadMoreLatest(ShortDramaCategory category) {
    return _categoryFlights[category]!.run(() async {
      if (_loadingCategories.contains(category) ||
          _loadingMoreCategories.contains(category) ||
          !(_latestHasMore[category] ?? true)) {
        return;
      }
      final nextPage = (_latestPage[category] ?? 1) + 1;
      if (nextPage > _maxLatestPages) {
        _latestHasMore[category] = false;
        notifyListeners();
        return;
      }

      await _repository.tryEnsureInitialized();
      _loadingMoreCategories.add(category);
      notifyListeners();

      try {
        await syncLegacyCustomSourcesIfNeeded();
        final allRaw = await _fetchCategoryRawPage(category, page: nextPage);
        if (allRaw == null || allRaw.isEmpty) {
          _latestHasMore[category] = false;
          return;
        }
        final existing = _latestByCategory[category] ?? const [];
        final seen = {
          for (final item in existing)
            '${normalizeCoreTitle(item.title)}#${extractSequelNumber(item.title) ?? 1}',
        };
        final merged = List<ShortDramaItem>.of(existing);
        var added = 0;
        allRaw.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        for (final item in allRaw) {
          final key =
              '${normalizeCoreTitle(item.title)}#${extractSequelNumber(item.title) ?? 1}';
          if (seen.add(key)) {
            merged.add(item);
            added++;
          }
        }
        _latestByCategory[category] = merged;
        _latestPage[category] = nextPage;
        _latestHasMore[category] = added > 0 && nextPage < _maxLatestPages;
      } catch (e) {
        KazumiLogger().w(
          'ShortDramaSourceService: 分页加载最新短剧失败 page=$nextPage',
          error: e,
        );
      } finally {
        _loadingMoreCategories.remove(category);
        notifyListeners();
      }
    });
  }

  Future<List<ShortDramaItem>?> _fetchCategoryRawPage(
    ShortDramaCategory category, {
    required int page,
  }) async {
    final futures = <Future<List<ShortDramaItem>>>[];
    if (_pluginsController != null) {
      for (final plugin in enabledShortDramaPlugins) {
        final channel = plugin.catalog?.channels[MediaKind.shortDrama.name];
        if (channel == null) continue;
        final cids = _categoryIdsForPluginChannel(channel, category);
        if (cids.isEmpty) continue;
        for (final cid in cids.take(2)) {
          futures.add(_fetchPluginCategoryPage(plugin, channel, cid, page: page));
        }
      }
    } else {
      final enabledSources = _repository.sources
          .where((s) => s.enabled)
          .toList(growable: false);
      for (final source in enabledSources) {
        final tids = source.categoryIdsFor(category);
        if (tids.isEmpty) continue;
        for (final tid in tids.take(2)) {
          futures.add(_fetchLegacyCategoryPage(source, tid, page: page));
        }
      }
    }

    if (futures.isEmpty) return null;
    final pages = await Future.wait(futures);
    return [for (final list in pages) ...list];
  }

  List<ShortDramaItem> _dedupeAndSortLatest(List<ShortDramaItem> allRaw) {
    final merged = <ShortDramaItem>[];
    final seenCore = <String>{};
    final sorted = List<ShortDramaItem>.of(allRaw)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    for (final item in sorted) {
      final key =
          '${normalizeCoreTitle(item.title)}#${extractSequelNumber(item.title) ?? 1}';
      if (seenCore.add(key)) {
        merged.add(item);
      }
    }
    return merged;
  }

  static List<String> _categoryIdsForPluginChannel(
    CatalogChannel channel,
    ShortDramaCategory category,
  ) {
    final allowed = channel.categoryIds.toSet();
    final List<String> raw;
    if (category == ShortDramaCategory.all) {
      final groupAll = channel.categoryGroups?['all'];
      raw = (groupAll != null && groupAll.isNotEmpty)
          ? groupAll
          : channel.categoryIds;
    } else {
      raw = channel.categoryGroups?[category.name] ?? const [];
    }
    if (allowed.isEmpty) return raw;
    return [
      for (final cid in raw)
        if (allowed.contains(cid)) cid,
    ];
  }

  Future<List<ShortDramaItem>> _fetchPluginCategoryPage(
    Plugin plugin,
    CatalogChannel channel,
    String categoryId, {
    int page = 1,
  }) async {
    try {
      final raw = await _ruleEngine.requestCatalog(
        plugin.executionConfig,
        channel.discover,
        {
          'categoryId': categoryId,
          'page': page,
          'mediaType': MediaKind.shortDrama.name,
        },
        phase: 'short_drama_discover',
      );
      final parsed = _catalogStrategy.parse(raw, channel.discover, page);
      return _itemsFromCatalogResult(
        parsed: parsed,
        plugin: plugin,
        channel: channel,
        operation: channel.discover,
        strictAllowedOnly: true,
      );
    } catch (e) {
      KazumiLogger().w(
        'ShortDramaSourceService: ${plugin.name} cat=$categoryId 拉取失败',
        error: e,
      );
      return const [];
    }
  }

  List<ShortDramaItem> _itemsFromCatalogResult({
    required CatalogParseResult parsed,
    required Plugin plugin,
    required CatalogChannel channel,
    required CatalogOperation operation,
    required bool strictAllowedOnly,
  }) {
    final allowed = channel.categoryIds.toSet();
    final sourceId = pluginSourceId(plugin);
    final isXPathOp = operation.mode == RuleMode.xpath;
    final items = <ShortDramaItem>[];

    for (var i = 0; i < parsed.rows.length; i++) {
      final row = parsed.rows[i];
      final rawNode = i < parsed.rawNodes.length && parsed.rawNodes[i] is Map
          ? Map<String, dynamic>.from(parsed.rawNodes[i] as Map)
          : null;

      final title = (row['title']?.toString() ?? '').trim();
      final rawSource = (row['source']?.toString() ?? '').trim();
      if (title.isEmpty || rawSource.isEmpty) continue;
      if (_isBlockedTypeName(title)) continue;

      final catId = (row['categoryId']?.toString() ?? '').trim();
      final typeName = (rawNode?['type_name'] as String? ?? '').trim();
      if (_isBlockedTypeName(typeName)) continue;

      if (allowed.isNotEmpty && catId.isNotEmpty && !allowed.contains(catId)) {
        if (strictAllowedOnly || !_safeShortDramaSubTags.any(typeName.contains)) {
          continue;
        }
      }

      // MacCMS API 列表节点自带 vod_play_url 时要求包含可播 .m3u8；XPath 列表页或不含播放串的接口直接放行。
      int? epCount;
      final rawPlayUrl = rawNode?['vod_play_url'] as String?;
      if (!isXPathOp && rawPlayUrl != null && !plugin.useWebview) {
        if (!rawPlayUrl.toLowerCase().contains('.m3u8')) continue;
        final matches = '.m3u8'.allMatches(rawPlayUrl.toLowerCase()).length;
        if (matches > 1) epCount = matches;
      }

      final resolvedSource = isXPathOp
          ? normalizeEpisodeUrl(plugin.baseUrl, rawSource)
          : rawSource;
      final remarks = (row['status']?.toString() ?? '').trim();
      final updatedAt =
          (row['updatedAt']?.toString() ??
                  rawNode?['vod_time']?.toString() ??
                  '')
              .trim();
      final poster = _resolveMaybeRelativeUrl(
        plugin.baseUrl,
        row['poster']?.toString() ?? '',
      );
      final intro = (row['description']?.toString() ?? '')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .trim();

      final tags = <String>[
        if (typeName.isNotEmpty) typeName,
        if (remarks.isNotEmpty) remarks,
        if (isXPathOp) 'XPath 源',
      ];

      items.add(
        ShortDramaItem(
          id: 'sd:$sourceId:$resolvedSource',
          title: title,
          coverUrl: poster,
          intro: intro,
          tags: tags,
          episodeCount: epCount,
          heatText: remarks,
          updatedAt: updatedAt,
          originLabel: plugin.name,
          directSourceId: sourceId,
          directVodId: resolvedSource,
        ),
      );
    }
    return items;
  }

  Future<List<ShortDramaItem>> _fetchLegacyCategoryPage(
    ShortDramaSourceConfig source,
    int tid, {
    int page = 1,
  }) async {
    try {
      final url = _appendQuery(source.apiBaseUrl, {
        'ac': 'videolist',
        't': '$tid',
        'pg': '$page',
      });
      final raw = await _fetchText(url);
      return parseMacCmsListResponse(
        raw,
        source: source,
        strictAllowedOnly: true,
      );
    } catch (e) {
      KazumiLogger().w(
        'ShortDramaSourceService: ${source.name} t=$tid 拉取失败',
        error: e,
      );
      return const [];
    }
  }

  /// 解析 MacCMS `ac=videolist` 列表为 [ShortDramaItem]，默认开启严格分类白名单过滤。
  static List<ShortDramaItem> parseMacCmsListResponse(
    String rawJson, {
    required ShortDramaSourceConfig source,
    bool strictAllowedOnly = true,
  }) {
    if (rawJson.trim().isEmpty) return const [];
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return const [];
    final list = decoded['list'];
    if (list is! List) return const [];

    final items = <ShortDramaItem>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final vodId = map['vod_id']?.toString().trim() ?? '';
      final title = (map['vod_name'] as String? ?? '').trim();
      final typeId = (map['type_id'] as num?)?.toInt();
      final typeName = (map['type_name'] as String? ?? '').trim();
      if (vodId.isEmpty || title.isEmpty) continue;
      if (_isBlockedTypeName(typeName)) continue;

      if (strictAllowedOnly &&
          source.allAllowedCategoryIds.isNotEmpty &&
          typeId != null &&
          !source.allAllowedCategoryIds.contains(typeId)) {
        continue;
      }
      final playUrl = (map['vod_play_url'] as String? ?? '');
      if (!playUrl.toLowerCase().contains('.m3u8')) continue;

      final epCount = '.m3u8'.allMatches(playUrl.toLowerCase()).length;
      final remarks = (map['vod_remarks'] as String? ?? '').trim();
      final tags = <String>[
        if (typeName.isNotEmpty) typeName,
        if (remarks.isNotEmpty) remarks,
      ];

      items.add(
        ShortDramaItem(
          id: 'sd:${source.id}:$vodId',
          title: title,
          coverUrl: _sanitizeHttpUrl(map['vod_pic'] as String? ?? ''),
          intro: (map['vod_blurb'] as String? ?? '')
              .replaceAll(RegExp(r'<[^>]*>'), '')
              .trim(),
          tags: tags,
          episodeCount: epCount > 1 ? epCount : null,
          heatText: remarks,
          updatedAt: (map['vod_time'] as String? ?? '').trim(),
          originLabel: source.name,
          directSourceId: source.id,
          directVodId: vodId,
        ),
      );
    }
    return items;
  }

  /// 全源并发搜索短剧（排除擦边分类与非短剧条目；兼容统一 API / XPath 规则）。
  Future<List<ShortDramaItem>> searchDramas(String rawKeyword) async {
    final keyword = rawKeyword.trim();
    if (keyword.isEmpty) return const [];
    await _repository.tryEnsureInitialized();
    await syncLegacyCustomSourcesIfNeeded();

    final List<List<ShortDramaItem>> pages;
    if (_pluginsController != null) {
      final plugins = enabledShortDramaPlugins;
      pages = await Future.wait([
        for (final plugin in plugins)
          _searchPlugin(plugin, keyword).timeout(
            const Duration(seconds: 8),
            onTimeout: () => const <ShortDramaItem>[],
          ),
      ]);
    } else {
      final enabledSources = _repository.sources
          .where((s) => s.enabled)
          .toList(growable: false);
      pages = await Future.wait([
        for (final source in enabledSources)
          () async {
            try {
              final url = _appendQuery(source.apiBaseUrl, {
                'ac': 'videolist',
                'wd': keyword,
                'pg': '1',
              });
              final raw = await _fetchText(url);
              return parseMacCmsListResponse(
                raw,
                source: source,
                strictAllowedOnly: source.allAllowedCategoryIds.isNotEmpty,
              );
            } catch (_) {
              return const <ShortDramaItem>[];
            }
          }(),
      ]);
    }

    final merged = <ShortDramaItem>[];
    final seen = <String>{};
    for (final list in pages) {
      for (final item in list) {
        final key =
            '${normalizeCoreTitle(item.title)}#${extractSequelNumber(item.title) ?? 1}';
        if (seen.add(key)) {
          merged.add(item);
        }
      }
    }
    return merged;
  }

  Future<List<ShortDramaItem>> _searchPlugin(
    Plugin plugin,
    String keyword,
  ) async {
    try {
      final channel = plugin.catalog?.channels[MediaKind.shortDrama.name];
      if (channel != null) {
        final raw = await _ruleEngine.requestCatalog(
          plugin.executionConfig,
          channel.search,
          {
            'keyword': keyword,
            'page': 1,
            'mediaType': MediaKind.shortDrama.name,
          },
          phase: 'short_drama_search',
        );
        final parsed = _catalogStrategy.parse(raw, channel.search, 1);
        return _itemsFromCatalogResult(
          parsed: parsed,
          plugin: plugin,
          channel: channel,
          operation: channel.search,
          strictAllowedOnly: false,
        );
      }

      // 极简动漫式短剧规则（无 catalog，仅配置 search + chapter，例如 XPath 网页短剧规则）。
      final trace = await _ruleEngine.search(plugin.executionConfig, keyword);
      final sourceId = pluginSourceId(plugin);
      final isXPath = plugin.searchMode == RuleMode.xpath;
      final items = <ShortDramaItem>[];
      for (final item in trace.response.data) {
        final title = item.name.trim();
        final rawSrc = item.src.trim();
        if (title.isEmpty || rawSrc.isEmpty || _isBlockedTypeName(title)) {
          continue;
        }
        final resolvedSrc = isXPath
            ? normalizeEpisodeUrl(plugin.baseUrl, rawSrc)
            : rawSrc;
        items.add(
          ShortDramaItem(
            id: 'sd:$sourceId:$resolvedSrc',
            title: title,
            originLabel: plugin.name,
            tags: [isXPath ? 'XPath 源' : 'API 源'],
            directSourceId: sourceId,
            directVodId: resolvedSrc,
          ),
        );
      }
      return items;
    } on NoResultException {
      return const [];
    } catch (e) {
      KazumiLogger().w(
        'ShortDramaSourceService: ${plugin.name} 搜索「$keyword」失败',
        error: e,
      );
      return const [];
    }
  }

  String _enabledSourceSignature() {
    if (_pluginsController != null) {
      return [
        for (final plugin in enabledShortDramaPlugins) pluginSourceId(plugin),
      ].join('|');
    }
    return [
      for (final source in _repository.sources)
        if (source.enabled) source.id,
    ].join('|');
  }

  /// 并发从已启用短剧规则回源该短剧的可播全集线路（支持 API 直链、分集/合全集与 XPath 网页嗅探播放页）。
  ///
  /// 默认启用短 TTL 应用层内存缓存（[resolveCacheMaxAge]），不会向上游 URL 附加 `_t=` 等未知参数；
  /// 传 `forceRefresh: true` 可绕过缓存强制重新匹配。
  Future<List<ShortDramaResolvedLine>> resolveLines(
    ShortDramaItem item, {
    bool forceRefresh = false,
  }) async {
    await _repository.tryEnsureInitialized();
    await syncLegacyCustomSourcesIfNeeded();

    final signature = _enabledSourceSignature();
    final pinnedId = _repository.pinnedSourceId(item.id);
    if (!forceRefresh) {
      final cached = _resolvedLinesCache[item.id];
      if (cached != null &&
          cached.sourceSignature == signature &&
          DateTime.now().difference(cached.fetchedAt) <= resolveCacheMaxAge) {
        return sortResolvedLines(
          cached.lines,
          pinnedSourceId: pinnedId,
          repository: _repository,
        );
      }
    }

    final futures = <Future<List<ShortDramaResolvedLine>>>[];

    if (_pluginsController != null) {
      final plugins = enabledShortDramaPlugins;
      if (plugins.isEmpty) return const [];
      for (final plugin in plugins) {
        final sid = pluginSourceId(plugin);
        final Future<List<ShortDramaResolvedLine>> task;
        if (item.directSourceId == sid &&
            item.directVodId != null &&
            item.directVodId!.isNotEmpty) {
          task = _resolvePluginBySource(
            plugin,
            item.directVodId!,
            fallbackCoverUrl: item.coverUrl,
            fallbackIntro: item.intro,
            fallbackRemarks: item.heatText,
          );
        } else {
          task = _resolvePluginByTitle(plugin, item.title);
        }
        futures.add(
          task.timeout(
            const Duration(seconds: 8),
            onTimeout: () => const <ShortDramaResolvedLine>[],
          ),
        );
      }
    } else {
      final enabledSources = _repository.sources
          .where((s) => s.enabled)
          .toList(growable: false);
      if (enabledSources.isEmpty) return const [];
      for (final source in enabledSources) {
        final Future<List<ShortDramaResolvedLine>> task;
        if (item.directSourceId == source.id &&
            item.directVodId != null &&
            item.directVodId!.isNotEmpty) {
          task = _resolveLegacyByVodId(source, item.directVodId!);
        } else {
          task = _resolveLegacyBySearchTitle(source, item.title);
        }
        futures.add(
          task.timeout(
            const Duration(seconds: 8),
            onTimeout: () => const <ShortDramaResolvedLine>[],
          ),
        );
      }
    }

    final nested = await Future.wait(futures);
    final all = <ShortDramaResolvedLine>[for (final g in nested) ...g];
    if (all.isNotEmpty) {
      _resolvedLinesCache[item.id] = (
        lines: List.unmodifiable(all),
        fetchedAt: DateTime.now(),
        sourceSignature: signature,
      );
      if (_resolvedLinesCache.length > _maxResolveCacheEntries) {
        _resolvedLinesCache.remove(_resolvedLinesCache.keys.first);
      }
    }
    return sortResolvedLines(
      all,
      pinnedSourceId: pinnedId,
      repository: _repository,
    );
  }

  Future<List<ShortDramaResolvedLine>> _resolvePluginBySource(
    Plugin plugin,
    String source, {
    String fallbackCoverUrl = '',
    String fallbackIntro = '',
    String fallbackRemarks = '',
  }) async {
    try {
      final trace = await _ruleEngine.queryChapters(
        plugin.executionConfig,
        source,
      );
      var cover = fallbackCoverUrl;
      var intro = fallbackIntro;
      var remarks = fallbackRemarks;

      // 若是 MacCMS JSON 详情响应，顺带提取简介/封面并复检擦边分类黑名单。
      if (plugin.chapterMode == RuleMode.api && trace.rawResponse.isNotEmpty) {
        try {
          final decoded = jsonDecode(trace.rawResponse);
          if (decoded is Map &&
              decoded['list'] is List &&
              (decoded['list'] as List).isNotEmpty &&
              (decoded['list'] as List).first is Map) {
            final vod = Map<String, dynamic>.from(
              (decoded['list'] as List).first as Map,
            );
            final typeName = (vod['type_name'] as String? ?? '').trim();
            if (_isBlockedTypeName(typeName)) return const [];
            if (cover.isEmpty) cover = (vod['vod_pic'] as String? ?? '').trim();
            if (intro.isEmpty) {
              intro =
                  (vod['vod_blurb'] as String? ??
                          vod['vod_content'] as String? ??
                          '')
                      .trim();
            }
            if (remarks.isEmpty) {
              remarks = (vod['vod_remarks'] as String? ?? '').trim();
            }
          }
        } catch (_) {}
      }

      return linesFromPluginRoads(
        plugin: plugin,
        vodId: source,
        roads: trace.roads,
        remarks: remarks,
        coverUrl: cover,
        intro: intro,
      );
    } catch (e) {
      KazumiLogger().w(
        'ShortDramaSourceService: ${plugin.name} 获取选集($source)失败',
        error: e,
      );
      return const [];
    }
  }

  Future<List<ShortDramaResolvedLine>> _resolvePluginByTitle(
    Plugin plugin,
    String title,
  ) async {
    final queries = buildSearchQueries(title);
    if (queries.isEmpty) return const [];

    final channel = plugin.catalog?.channels[MediaKind.shortDrama.name];
    if (channel != null) {
      return _resolvePluginWithCatalogSearch(plugin, channel, title, queries);
    }
    return _resolvePluginWithRuleSearch(plugin, title, queries);
  }

  Future<List<ShortDramaResolvedLine>> _resolvePluginWithCatalogSearch(
    Plugin plugin,
    CatalogChannel channel,
    String title,
    List<String> queries,
  ) async {
    final strictResults = <ShortDramaResolvedLine>[];
    final fallbackResults = <ShortDramaResolvedLine>[];
    final seenSources = <String>{};
    final allowed = channel.categoryIds.toSet();
    final isXPathOp = channel.search.mode == RuleMode.xpath;
    final sourceCfgForFastMacCms = ShortDramaSourceConfig(
      id: pluginSourceId(plugin),
      name: plugin.name,
      apiBaseUrl: plugin.baseUrl,
      allAllowedCategoryIds: const [],
      isStandardPort: channel.isStandardPort,
    );

    for (final query in queries) {
      try {
        final raw = await _ruleEngine.requestCatalog(
          plugin.executionConfig,
          channel.search,
          {
            'keyword': query,
            'page': 1,
            'mediaType': MediaKind.shortDrama.name,
          },
          phase: 'short_drama_resolve_search',
        );
        final parsed = _catalogStrategy.parse(raw, channel.search, 1);

        for (var i = 0; i < parsed.rows.length; i++) {
          final row = parsed.rows[i];
          final candTitle = (row['title']?.toString() ?? '').trim();
          final rawSrc = (row['source']?.toString() ?? '').trim();
          if (candTitle.isEmpty || rawSrc.isEmpty) continue;
          if (_isBlockedTypeName(candTitle)) continue;

          final resolvedSrc = isXPathOp
              ? normalizeEpisodeUrl(plugin.baseUrl, rawSrc)
              : rawSrc;
          if (seenSources.contains(resolvedSrc)) continue;

          final isStrict = isStrictDramaTitleMatch(title, candTitle);
          final isSubPrefix =
              !isStrict && isSubtitlePrefixTitleMatch(title, candTitle);
          if (!isStrict && !isSubPrefix) continue;

          final rawNode = i < parsed.rawNodes.length && parsed.rawNodes[i] is Map
              ? Map<String, dynamic>.from(parsed.rawNodes[i] as Map)
              : null;
          final catId = (row['categoryId']?.toString() ?? '').trim();
          final typeName = (rawNode?['type_name'] as String? ?? '').trim();
          if (_isBlockedTypeName(typeName)) continue;

          if (allowed.isNotEmpty && catId.isNotEmpty && !allowed.contains(catId)) {
            if (!_safeShortDramaSubTags.any(typeName.contains)) continue;
          }

          // 若为 MacCMS API 搜索且 rawNode 已包含 vod_play_url，直接解析线路省去二次请求。
          List<ShortDramaResolvedLine> lines = const [];
          if (!isXPathOp &&
              !plugin.useWebview &&
              rawNode != null &&
              (rawNode['vod_play_url'] as String? ?? '').isNotEmpty) {
            final fast = parseMacCmsPlayableLine(
              vod: rawNode,
              source: sourceCfgForFastMacCms,
            );
            if (fast != null) {
              lines = [
                ShortDramaResolvedLine(
                  sourceId: fast.sourceId,
                  sourceName: fast.sourceName,
                  vodId: fast.vodId,
                  episodes: fast.episodes,
                  isStandardPort: channel.isStandardPort,
                  isMergedCollection: fast.isMergedCollection,
                  remarks: fast.remarks,
                  apiBaseUrl: plugin.baseUrl,
                  coverUrl: fast.coverUrl,
                  intro: fast.intro,
                  userAgent: plugin.userAgent,
                  customReferer: plugin.referer,
                  useLegacyParser: plugin.useLegacyParser,
                  adBlocker: plugin.adBlocker,
                ),
              ];
            }
          } else {
            lines = await _resolvePluginBySource(
              plugin,
              resolvedSrc,
              fallbackCoverUrl: row['poster']?.toString() ?? '',
              fallbackIntro: row['description']?.toString() ?? '',
              fallbackRemarks: row['status']?.toString() ?? '',
            );
          }

          if (lines.isNotEmpty) {
            seenSources.add(resolvedSrc);
            if (isStrict) {
              strictResults.addAll(lines);
            } else {
              fallbackResults.addAll(lines);
            }
          }
        }
        if (strictResults.isNotEmpty) break;
      } on NoResultException {
        continue;
      } catch (_) {
        break;
      }
    }

    return strictResults.isNotEmpty ? strictResults : fallbackResults;
  }

  /// 极简动漫式规则（无 catalog，仅通过 `search` + `chapter` 执行，原生支持 XPath + WebView 嗅探）。
  Future<List<ShortDramaResolvedLine>> _resolvePluginWithRuleSearch(
    Plugin plugin,
    String title,
    List<String> queries,
  ) async {
    final strictResults = <ShortDramaResolvedLine>[];
    final fallbackResults = <ShortDramaResolvedLine>[];
    final seenSources = <String>{};
    final isXPath = plugin.searchMode == RuleMode.xpath;

    for (final query in queries) {
      try {
        final trace = await _ruleEngine.search(plugin.executionConfig, query);
        for (final item in trace.response.data) {
          final candTitle = item.name.trim();
          final rawSrc = item.src.trim();
          if (candTitle.isEmpty ||
              rawSrc.isEmpty ||
              _isBlockedTypeName(candTitle)) {
            continue;
          }
          final resolvedSrc = isXPath
              ? normalizeEpisodeUrl(plugin.baseUrl, rawSrc)
              : rawSrc;
          if (seenSources.contains(resolvedSrc)) continue;

          final isStrict = isStrictDramaTitleMatch(title, candTitle);
          final isSubPrefix =
              !isStrict && isSubtitlePrefixTitleMatch(title, candTitle);
          if (!isStrict && !isSubPrefix) continue;

          final lines = await _resolvePluginBySource(plugin, resolvedSrc);
          if (lines.isNotEmpty) {
            seenSources.add(resolvedSrc);
            if (isStrict) {
              strictResults.addAll(lines);
              if (strictResults.length >= 2) break;
            } else {
              fallbackResults.addAll(lines);
              if (fallbackResults.isNotEmpty) break;
            }
          }
        }
        if (strictResults.isNotEmpty) break;
      } on NoResultException {
        continue;
      } catch (_) {
        break;
      }
    }

    return strictResults.isNotEmpty ? strictResults : fallbackResults;
  }

  Future<List<ShortDramaResolvedLine>> _resolveLegacyByVodId(
    ShortDramaSourceConfig source,
    String vodId,
  ) async {
    try {
      final url = _appendQuery(source.apiBaseUrl, {
        'ac': 'videolist',
        'ids': vodId,
      });
      final raw = await _fetchText(url);
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final list = decoded['list'];
      if (list is! List || list.isEmpty) return const [];
      final line = parseMacCmsPlayableLine(
        vod: Map<String, dynamic>.from(list.first as Map),
        source: source,
      );
      return line == null ? const [] : [line];
    } catch (_) {
      return const [];
    }
  }

  Future<List<ShortDramaResolvedLine>> _resolveLegacyBySearchTitle(
    ShortDramaSourceConfig source,
    String title,
  ) async {
    final queries = buildSearchQueries(title);
    if (queries.isEmpty) return const [];

    final strictResults = <ShortDramaResolvedLine>[];
    final fallbackResults = <ShortDramaResolvedLine>[];
    final seenVodIds = <String>{};

    for (final query in queries) {
      try {
        final url = _appendQuery(source.apiBaseUrl, {
          'ac': 'videolist',
          'wd': query,
          'pg': '1',
        });
        final raw = await _fetchText(url);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        final list = decoded['list'];
        if (list is! List) continue;

        for (final rawItem in list) {
          if (rawItem is! Map) continue;
          final vod = Map<String, dynamic>.from(rawItem);
          final vodId = vod['vod_id']?.toString().trim() ?? '';
          if (vodId.isEmpty || seenVodIds.contains(vodId)) continue;

          final candName = (vod['vod_name'] as String? ?? '').trim();
          final isStrict = isStrictDramaTitleMatch(title, candName);
          final isSubPrefix =
              !isStrict && isSubtitlePrefixTitleMatch(title, candName);
          if (!isStrict && !isSubPrefix) continue;

          final typeId = (vod['type_id'] as num?)?.toInt();
          final typeName = (vod['type_name'] as String? ?? '').trim();
          if (_isBlockedTypeName(typeName)) continue;
          if (source.allAllowedCategoryIds.isNotEmpty &&
              typeId != null &&
              !source.allAllowedCategoryIds.contains(typeId)) {
            if (!_safeShortDramaSubTags.any(typeName.contains)) continue;
          }

          final line = parseMacCmsPlayableLine(vod: vod, source: source);
          if (line != null) {
            seenVodIds.add(vodId);
            if (isStrict) {
              strictResults.add(line);
            } else {
              fallbackResults.add(line);
            }
          }
        }
        if (strictResults.isNotEmpty) break;
      } catch (_) {
        break;
      }
    }

    return strictResults.isNotEmpty ? strictResults : fallbackResults;
  }

  /// 排序优先级：健康且未在避让期的用户固定源 > 健康线路（443 分集 > 443 合全集 > 嗅探 > 非标端口）> 冷却中线路；
  /// 同档位优先比较真实实测延迟（仅双方均有测速且差距 ≥ 120ms 时调序，绝不编造数字），其次比较集数完整性。
  static List<ShortDramaResolvedLine> sortResolvedLines(
    List<ShortDramaResolvedLine> lines, {
    String? pinnedSourceId,
    ShortDramaRepository? repository,
    DateTime? now,
  }) {
    int tierOf(ShortDramaResolvedLine line) {
      if (!line.isStandardPort && !line.requiresWebviewSniff) return 3;
      if (line.requiresWebviewSniff) return 2;
      return line.isMergedCollection ? 1 : 0;
    }

    bool coolingOf(ShortDramaResolvedLine line) =>
        repository?.isResolvedLineCoolingDown(line, now: now) ?? false;

    int? latencyOf(ShortDramaResolvedLine line) {
      if (repository == null) return null;
      final url = line.episodes.isNotEmpty ? line.episodes.first.url : '';
      return repository.bestMeasuredLatencyMs(
        url: url,
        sourceId: line.sourceId,
      );
    }

    final copy = List<ShortDramaResolvedLine>.of(lines);
    copy.sort((a, b) {
      final aCooling = coolingOf(a);
      final bCooling = coolingOf(b);
      if (aCooling != bCooling) return aCooling ? 1 : -1;

      final aPinned = pinnedSourceId != null && a.sourceId == pinnedSourceId;
      final bPinned = pinnedSourceId != null && b.sourceId == pinnedSourceId;
      if (aPinned != bPinned) return aPinned ? -1 : 1;

      final tierDiff = tierOf(a).compareTo(tierOf(b));
      if (tierDiff != 0) return tierDiff;

      final aLat = latencyOf(a);
      final bLat = latencyOf(b);
      if (aLat != null && bLat != null && (aLat - bLat).abs() >= 120) {
        return aLat.compareTo(bLat);
      }

      if (a.episodes.length != b.episodes.length) {
        return b.episodes.length.compareTo(a.episodes.length);
      }

      return a.displayName.compareTo(b.displayName);
    });
    return copy;
  }

  /// 构造标准 MacCMS 短剧规则（`plusSchemaVersion: 1`，可导出分享、导入和在规则编辑器中修改）。
  static Plugin buildMacCmsShortDramaPlugin({
    required String ruleId,
    required String name,
    required String apiBaseUrl,
    required List<String> allowedCategoryIds,
    Map<String, List<String>>? categoryGroups,
    bool enabled = true,
    bool isStandardPort = true,
  }) {
    final uri = Uri.parse(apiBaseUrl);
    final origin = '${uri.scheme}://${uri.authority}';
    final normalizedIds = [
      for (final id in allowedCategoryIds)
        if (id.trim().isNotEmpty) id.trim(),
    ];
    final hasCatalog = normalizedIds.isNotEmpty;
    CatalogRuleConfig? catalog;
    if (hasCatalog) {
      final defaultCat = normalizedIds.first;
      catalog = CatalogRuleConfig(
        channels: {
          MediaKind.shortDrama.name: CatalogChannel(
            categoryIds: normalizedIds,
            defaultCategoryId: defaultCat,
            categoryGroups: categoryGroups != null && categoryGroups.isNotEmpty
                ? categoryGroups
                : {'all': normalizedIds},
            isStandardPort: isStandardPort,
            categories: CatalogOperation(
              mode: RuleMode.api,
              request: ApiRequestConfig(
                method: 'GET',
                url: apiBaseUrl,
                query: const {'ac': 'list'},
              ),
              listPath: r'$.class[*]',
              fields: const {
                'id': CatalogField(path: r'$.type_id'),
                'name': CatalogField(path: r'$.type_name'),
              },
            ),
            discover: CatalogOperation(
              mode: RuleMode.api,
              request: ApiRequestConfig(
                method: 'GET',
                url: apiBaseUrl,
                query: const {
                  'ac': 'videolist',
                  't': '@categoryId',
                  'pg': '@page',
                },
              ),
              listPath: r'$.list[*]',
              fields: const {
                'id': CatalogField(path: r'$.vod_id'),
                'title': CatalogField(path: r'$.vod_name'),
                'source': CatalogField(path: r'$.vod_id'),
                'poster': CatalogField(path: r'$.vod_pic'),
                'categoryId': CatalogField(path: r'$.type_id'),
                'status': CatalogField(path: r'$.vod_remarks'),
                'description': CatalogField(path: r'$.vod_blurb'),
                'updatedAt': CatalogField(path: r'$.vod_time'),
              },
              totalPagesPath: r'$.pagecount',
            ),
            search: CatalogOperation(
              mode: RuleMode.api,
              request: ApiRequestConfig(
                method: 'GET',
                url: apiBaseUrl,
                query: const {
                  'ac': 'videolist',
                  'wd': '@keyword',
                  'pg': '@page',
                },
              ),
              listPath: r'$.list[*]',
              fields: const {
                'id': CatalogField(path: r'$.vod_id'),
                'title': CatalogField(path: r'$.vod_name'),
                'source': CatalogField(path: r'$.vod_id'),
                'poster': CatalogField(path: r'$.vod_pic'),
                'categoryId': CatalogField(path: r'$.type_id'),
                'status': CatalogField(path: r'$.vod_remarks'),
                'description': CatalogField(path: r'$.vod_blurb'),
                'updatedAt': CatalogField(path: r'$.vod_time'),
              },
              totalPagesPath: r'$.pagecount',
            ),
            detail: CatalogOperation(
              mode: RuleMode.api,
              request: ApiRequestConfig(
                method: 'GET',
                url: apiBaseUrl,
                query: const {'ac': 'videolist', 'ids': '@source'},
              ),
              listPath: r'$.list[*]',
              fields: const {
                'id': CatalogField(path: r'$.vod_id'),
                'title': CatalogField(path: r'$.vod_name'),
                'source': CatalogField(path: r'$.vod_id'),
                'poster': CatalogField(path: r'$.vod_pic'),
                'categoryId': CatalogField(path: r'$.type_id'),
                'status': CatalogField(path: r'$.vod_remarks'),
                'description': CatalogField(path: r'$.vod_content'),
              },
            ),
          ),
        },
      );
    }

    return Plugin(
      api: ApiEndpoints.apiLevel.toString(),
      type: MediaKind.shortDrama.name,
      name: name,
      version: '1.0.0',
      ruleId: ruleId,
      plusSchemaVersion: hasCatalog ? 1 : 0,
      supportedMediaTypes: [MediaKind.shortDrama.name],
      enabled: enabled,
      catalog: catalog,
      muliSources: true,
      useWebview: false,
      useNativePlayer: true,
      usePost: false,
      useLegacyParser: false,
      adBlocker: false,
      userAgent: '',
      baseUrl: origin,
      searchURL: '',
      searchList: '',
      searchName: '',
      searchResult: '',
      chapterRoads: '',
      chapterResult: '',
      referer: '$origin/',
      searchMode: RuleMode.api,
      chapterMode: RuleMode.api,
      searchApiConfig: ApiSearchConfig(
        request: ApiRequestConfig(
          method: 'GET',
          url: apiBaseUrl,
          query: const {'ac': 'videolist', 'wd': '@keyword', 'pg': 1},
        ),
        listPath: r'$.list[*]',
        namePath: r'$.vod_name',
        sourcePath: r'$.vod_id',
      ),
      chapterApiConfig: ApiChapterConfig(
        request: ApiRequestConfig(
          method: 'GET',
          url: apiBaseUrl,
          query: const {'ac': 'videolist', 'ids': '@source'},
        ),
        format: ApiChapterFormat.delimited,
        roadNamesPath: r'$.list[0].vod_play_from',
        roadEpisodesPath: r'$.list[0].vod_play_url',
        roadSeparator: r'$$$',
        episodeSeparator: '#',
        fieldSeparator: r'$',
      ),
    );
  }

  /// 探测并添加自定义 MacCMS 短剧 API 接口；已接入 [PluginsController] 时保存为标准规则。
  Future<ShortDramaSourceConfig> addCustomSource({
    required String name,
    required String apiBaseUrl,
  }) async {
    final trimmed = apiBaseUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const FormatException('请输入有效的 http/https MacCMS API 链接');
    }
    final listUrl = _appendQuery(trimmed, {'ac': 'list'});
    final raw = await _fetchText(listUrl);
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['class'] is! List) {
      throw const FormatException('接口未返回标准 MacCMS 分类列表');
    }

    final allowedIds = <int>[];
    for (final rawCat in decoded['class'] as List) {
      if (rawCat is! Map) continue;
      final tid = (rawCat['type_id'] as num?)?.toInt();
      final tname = (rawCat['type_name'] as String? ?? '').trim();
      if (tid == null || _isBlockedTypeName(tname)) continue;
      if (tname.contains('短剧') ||
          tname.contains('爽剧') ||
          tname.contains('漫剧')) {
        allowedIds.add(tid);
      }
    }

    await _repository.tryEnsureInitialized();
    final isStdPort = !uri.hasPort || uri.port == 443 || uri.port == 80;
    final resolvedName = name.trim().isEmpty ? uri.host : name.trim();
    final id = 'sd.custom.${DateTime.now().millisecondsSinceEpoch}';
    final config = ShortDramaSourceConfig(
      id: id,
      name: resolvedName,
      apiBaseUrl: trimmed,
      allAllowedCategoryIds: allowedIds,
      categoryIds: allowedIds.isNotEmpty ? {'all': allowedIds} : const {},
      enabled: true,
      priority: 20 + _repository.sources.length,
      isPreset: false,
      isStandardPort: isStdPort,
    );

    if (_pluginsController != null) {
      final plugin = buildMacCmsShortDramaPlugin(
        ruleId: id,
        name: resolvedName,
        apiBaseUrl: trimmed,
        allowedCategoryIds: [for (final tid in allowedIds) '$tid'],
        isStandardPort: isStdPort,
      );
      await _pluginsController.updatePlugin(plugin);
    } else {
      await _repository.upsertSource(config);
    }
    notifyListeners();
    return config;
  }

  static String _appendQuery(String baseUrl, Map<String, String> params) {
    final uri = Uri.parse(baseUrl);
    final merged = Map<String, String>.from(uri.queryParameters)..addAll(params);
    return uri.replace(queryParameters: merged).toString();
  }

  Future<String> _fetchText(String url) async {
    if (_textFetcher != null) return _textFetcher(url);
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 9),
      ),
    );
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final resp = await dio.get<String>(
            url,
            options: Options(
              responseType: ResponseType.plain,
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36',
              },
            ),
          );
          return resp.data ?? '';
        } on DioException catch (e) {
          final transient =
              e.type == DioExceptionType.connectionError ||
              e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.unknown;
          if (attempt == 0 && transient) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            continue;
          }
          rethrow;
        }
      }
      return '';
    } finally {
      dio.close();
    }
  }
}
