import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';

/// 公开无加密短剧全集回源、实时目录更新与多源聚合搜索服务。
class ShortDramaSourceService extends ChangeNotifier {
  ShortDramaSourceService({
    ShortDramaRepository? repository,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? ShortDramaRepository.instance,
       _textFetcher = textFetcher;

  static const List<String> _blockedCategoryWords = [
    '擦边',
    '福利',
    '成人',
    '伦理',
    '写真',
    '情色',
    '午夜',
  ];

  final ShortDramaRepository _repository;
  final Future<String> Function(String url)? _textFetcher;

  final Map<ShortDramaCategory, List<ShortDramaItem>> _latestByCategory = {};
  final Set<ShortDramaCategory> _loadingCategories = {};
  String? _latestError;

  ShortDramaRepository get repository => _repository;
  List<ShortDramaItem> latestItemsFor(ShortDramaCategory cat) =>
      _latestByCategory[cat] ?? const [];
  bool isLoadingCategory(ShortDramaCategory cat) =>
      _loadingCategories.contains(cat);
  String? get latestError => _latestError;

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

  /// 剥离采集站附加在剧名尾部的版本/类型噪音标签（如 `    Ai`、`  漫剧`、`（全集）`），
  /// 不改动剧名正文。
  static String stripTitleNoise(String rawTitle) {
    var s = rawTitle.trim();
    if (s.isEmpty) return '';
    // 移除末尾括号内的标签，如（全集）/(AI漫剧)/[完结]
    s = s.replaceAll(
      RegExp(
        r'(?:\s*[\[【(（]\s*(?:ai漫剧|ai短剧|ai真人版|ai版|ai|漫剧|短剧|爽剧|全集完结|全集|完结|合集|更新至全集)\s*[\]】)）])+\s*$',
        caseSensitive: false,
      ),
      '',
    );
    // 移除末尾以空白分隔的来源后缀，如 `灵葫仙缘    Ai`、`万妖图录传第七季       漫剧`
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

    // 第X季 / 第X部 / 之X / 末尾独立数字 / 末尾罗马数字（支持 1..99 中文数字如 第十五季、第二十一季）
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
      // 忽略 2024/2025 等四位年份，只保留合理续集号 1..20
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

    // 剥离书名号与标点（部分 MacCMS SQL LIKE 对全角逗号/感叹号敏感）
    final noPunct = cleaned
        .replaceAll(RegExp(r'[\p{P}\p{S}]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (noPunct.length >= 4 && !queries.contains(noPunct)) {
      // 取首个足够长的短语避免带空格全句命中失败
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
    final isMerged =
        bestEpisodes.length == 1 &&
        (remarks.contains('全集') ||
            remarks.contains('完结') ||
            bestEpisodes.first.title.contains('全集'));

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

  Future<void> ensureLatestLoaded(
    ShortDramaCategory category, {
    bool force = false,
  }) async {
    if (!force && (_latestByCategory[category]?.isNotEmpty ?? false)) {
      return;
    }
    await loadLatestFeed(category);
  }

  Future<void> loadLatestFeed(ShortDramaCategory category) async {
    if (_loadingCategories.contains(category)) return;
    _loadingCategories.add(category);
    _latestError = null;
    notifyListeners();

    try {
      final enabledSources = _repository.sources
          .where((s) => s.enabled)
          .toList(growable: false);
      final futures = <Future<List<ShortDramaItem>>>[];

      for (final source in enabledSources) {
        final tids = source.categoryIdsFor(category);
        if (tids.isEmpty) continue;
        // 每个来源最多取前 2 个白名单分类第一页保证加载速度与低频并发。
        for (final tid in tids.take(2)) {
          futures.add(_fetchCategoryPage(source, tid, category));
        }
      }

      if (futures.isEmpty) {
        _latestByCategory[category] = const [];
        return;
      }

      final pages = await Future.wait(futures);
      final merged = <ShortDramaItem>[];
      final seenCore = <String>{};
      final allRaw = [for (final list in pages) ...list];

      allRaw.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (final item in allRaw) {
        final key =
            '${normalizeCoreTitle(item.title)}#${extractSequelNumber(item.title) ?? 1}';
        if (seenCore.add(key)) {
          merged.add(item);
        }
      }
      _latestByCategory[category] = merged;
    } catch (e) {
      _latestError = '加载最新短剧失败：$e';
      KazumiLogger().w('ShortDramaSourceService: 加载最新短剧失败', error: e);
    } finally {
      _loadingCategories.remove(category);
      notifyListeners();
    }
  }

  Future<List<ShortDramaItem>> _fetchCategoryPage(
    ShortDramaSourceConfig source,
    int tid,
    ShortDramaCategory category,
  ) async {
    try {
      final url = _appendQuery(source.apiBaseUrl, {
        'ac': 'videolist',
        't': '$tid',
        'pg': '1',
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

  /// 全源并发搜索短剧（排除擦边分类与非短剧条目）。
  Future<List<ShortDramaItem>> searchDramas(String rawKeyword) async {
    final keyword = rawKeyword.trim();
    if (keyword.isEmpty) return const [];
    final enabledSources = _repository.sources
        .where((s) => s.enabled)
        .toList(growable: false);

    final pages = await Future.wait([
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

  /// 并发从公开无加密短剧源回源该短剧的可播全集线路（支持分集与合全集）。
  Future<List<ShortDramaResolvedLine>> resolveLines(ShortDramaItem item) async {
    final enabledSources = _repository.sources
        .where((s) => s.enabled)
        .toList(growable: false);
    if (enabledSources.isEmpty) return const [];

    final futures = <Future<List<ShortDramaResolvedLine>>>[];
    for (final source in enabledSources) {
      final Future<List<ShortDramaResolvedLine>> task;
      if (item.directSourceId == source.id &&
          item.directVodId != null &&
          item.directVodId!.isNotEmpty) {
        task = _resolveByVodId(source, item.directVodId!);
      } else {
        task = _resolveBySearchTitle(source, item.title);
      }
      // 单源总耗时上限 8 秒，避免个别波动源（如 TLS 超时）拖慢整个详情页检索。
      futures.add(
        task.timeout(
          const Duration(seconds: 8),
          onTimeout: () => const <ShortDramaResolvedLine>[],
        ),
      );
    }

    final nested = await Future.wait(futures);
    final all = <ShortDramaResolvedLine>[for (final g in nested) ...g];
    final pinnedId = _repository.pinnedSourceId(item.id);
    return sortResolvedLines(all, pinnedSourceId: pinnedId);
  }

  Future<List<ShortDramaResolvedLine>> _resolveByVodId(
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

  Future<List<ShortDramaResolvedLine>> _resolveBySearchTitle(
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
            // 某些采集站在搜索时会将具体子短剧名设为 type_name（如"言情总裁"），
            // 若是同一白名单体系内合理短剧分类（含短剧/总裁/古装/逆袭/重生/甜宠/悬疑/穿越/漫剧/反转），放行；否则过滤电影/电视剧。
            const shortTags = [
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
            if (!shortTags.any(typeName.contains)) continue;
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
        // 首轮完整剧名已精确命中，无需继续发出次级检索请求。
        if (strictResults.isNotEmpty) break;
      } catch (_) {
        // 网络或协议异常直接中止该源次级查询，避免对不可达站点重复叠加超时等待。
        break;
      }
    }

    return strictResults.isNotEmpty ? strictResults : fallbackResults;
  }

  /// 排序优先级：用户固定源 > 标准 443 分集源 > 标准 443 合全集源 > 非标端口备选源。
  static List<ShortDramaResolvedLine> sortResolvedLines(
    List<ShortDramaResolvedLine> lines, {
    String? pinnedSourceId,
  }) {
    final copy = List<ShortDramaResolvedLine>.of(lines);
    copy.sort((a, b) {
      final aPinned = pinnedSourceId != null && a.sourceId == pinnedSourceId;
      final bPinned = pinnedSourceId != null && b.sourceId == pinnedSourceId;
      if (aPinned != bPinned) return aPinned ? -1 : 1;

      if (a.isStandardPort != b.isStandardPort) {
        return a.isStandardPort ? -1 : 1;
      }

      if (a.isMergedCollection != b.isMergedCollection) {
        return a.isMergedCollection ? 1 : -1;
      }

      if (a.episodes.length != b.episodes.length) {
        return b.episodes.length.compareTo(a.episodes.length);
      }

      return a.sourceName.compareTo(b.sourceName);
    });
    return copy;
  }

  /// 探测并添加自定义 MacCMS 短剧 API 接口。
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

    final isStdPort = !uri.hasPort || uri.port == 443 || uri.port == 80;
    final config = ShortDramaSourceConfig(
      id: 'sd.custom.${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? uri.host : name.trim(),
      apiBaseUrl: trimmed,
      allAllowedCategoryIds: allowedIds,
      categoryIds: allowedIds.isNotEmpty ? {'all': allowedIds} : const {},
      enabled: true,
      priority: 20 + _repository.sources.length,
      isPreset: false,
      isStandardPort: isStdPort,
    );
    await _repository.upsertSource(config);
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
