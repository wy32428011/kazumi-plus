import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/plugins/api_rule_config.dart';
import 'package:kazumi/plugins/catalog_rule_config.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/media/media_catalog.dart';
import 'package:kazumi/services/media/media_text_normalizer.dart';
import 'package:kazumi/services/media/vod_payload_cache.dart';
import 'package:kazumi/services/plugin/api_rule_strategy.dart';
import 'package:kazumi/services/plugin/catalog_rule_strategy.dart';
import 'package:kazumi/services/plugin/rule_engine.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart';
import 'package:kazumi/utils/episode_url.dart';

/// 来源列表始终读取当前规则快照，删除或禁用后不会被旧缓存重新启用。
class RuleMediaCatalogService implements MediaCatalogService {
  RuleMediaCatalogService(
    this.pluginsController, {
    double Function(Plugin plugin, MediaKind kind)? scoreProvider,
    VodPayloadCache? payloadCache,
  }) : _scoreProvider = scoreProvider,
       _payloadCache = payloadCache ?? VodPayloadCache.instance;

  final PluginsController pluginsController;
  double Function(Plugin plugin, MediaKind kind)? _scoreProvider;
  final VodPayloadCache _payloadCache;

  /// 无本地实测历史时的冷启动回退顺序（优先独立 1080P/高清健康源，移出低清 maoyan 与假活 modu 置顶）。
  static const _coldStartFallbackOrder = [
    'kazumi-plus.iqiyi',
    'kazumi-plus.zy360',
    'kazumi-plus.hongniu',
    'kazumi-plus.4kav',
    'kazumi-plus.guangsu',
    'kazumi-plus.baofeng',
    'kazumi-plus.subo',
    'kazumi-plus.ikun',
    'kazumi-plus.jinying',
    'kazumi-plus.huya',
    'kazumi-plus.haohua',
    'kazumi-plus.xinlang',
    'kazumi-plus.maoyan',
    'kazumi-plus.modu',
  ];

  /// 允许 Phase 2 的实测评分引擎动态注入排序函数。
  void setScoreProvider(
    double Function(Plugin plugin, MediaKind kind)? provider,
  ) {
    _scoreProvider = provider;
  }

  @override
  List<MediaProvider> providersFor(MediaKind kind) {
    final providers = [
      for (final plugin in pluginsController.pluginList)
        if (_available(plugin) &&
            plugin.supportedMediaTypes.contains(kind.name) &&
            plugin.catalog!.channels.containsKey(kind.name))
          RuleMediaProvider(plugin, payloadCache: _payloadCache),
    ];
    final scorer = _scoreProvider;
    providers.sort((a, b) {
      if (scorer != null) {
        final diff = scorer(b.plugin, kind).compareTo(scorer(a.plugin, kind));
        if (diff != 0) return diff;
      }
      final indexA = _coldStartFallbackOrder.indexOf(a.ruleId);
      final indexB = _coldStartFallbackOrder.indexOf(b.ruleId);
      final rankA = indexA < 0 ? 100 : indexA;
      final rankB = indexB < 0 ? 100 : indexB;
      return rankA.compareTo(rankB);
    });
    return providers;
  }

  @override
  MediaProvider? providerById(String ruleId) {
    for (final plugin in pluginsController.pluginList) {
      if (plugin.ruleId == ruleId && _available(plugin)) {
        return RuleMediaProvider(plugin, payloadCache: _payloadCache);
      }
    }
    return null;
  }

  bool _available(Plugin plugin) =>
      plugin.enabled &&
      plugin.ruleId.isNotEmpty &&
      plugin.plusSchemaVersion == 1 &&
      plugin.catalog != null &&
      !plugin.requiresNewerClient;
}

/// 一个规则同时提供资料与播放；底层持久化身份始终保留来源 MediaRef，
/// 并通过 [VodPayloadCache] 非破坏式复用 MacCMS `ac=videolist` 完整载荷。
class RuleMediaProvider implements MediaProvider {
  RuleMediaProvider(
    this.plugin, {
    RuleEngine? engine,
    VodPayloadCache? payloadCache,
  }) : _engine = engine ?? RuleEngine(),
       _payloadCache = payloadCache ?? VodPayloadCache.instance;

  @override
  final Plugin plugin;
  final RuleEngine _engine;
  final VodPayloadCache _payloadCache;
  static const _strategy = CatalogRuleStrategy();
  static const _apiStrategy = ApiRuleStrategy();
  bool _validated = false;

  @override
  String get ruleId => plugin.ruleId;

  @override
  List<MediaKind> get supportedKinds => MediaKind.ruleSupportedValues
      .where(
        (kind) =>
            plugin.supportedMediaTypes.contains(kind.name) &&
            plugin.catalog?.channels.containsKey(kind.name) == true,
      )
      .toList();

  CatalogChannel _channel(MediaKind kind) {
    // 预览或磁盘手工修改也走同一校验，将缺字段展示为明确的来源错误。
    if (!_validated) {
      plugin.validateCatalog();
      _validated = true;
    }
    final channel = plugin.catalog?.channels[kind.name];
    if (channel == null || !supportedKinds.contains(kind)) {
      throw UnsupportedError('${plugin.name} 未配置${kind.label}资料');
    }
    return channel;
  }

  Future<CatalogParseResult> _execute(
    CatalogOperation operation,
    MediaKind kind, {
    required String phase,
    String source = '',
    String categoryId = '',
    String keyword = '',
    String seasonId = '',
    String sort = '',
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    if (page < 1) throw const FormatException('页码必须从 1 开始');
    final raw = await _engine.requestCatalog(
      plugin.executionConfig,
      operation,
      {
        'source': source,
        'categoryId': categoryId,
        'keyword': keyword,
        'seasonId': seasonId,
        'sort': sort,
        'page': page,
        'mediaType': kind.name,
      },
      phase: phase,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled == true) {
      throw cancelToken!.cancelError ?? StateError('请求已取消');
    }
    try {
      return _strategy.parse(raw, operation, page);
    } catch (error) {
      throw CatalogErrorException(plugin.name, '$phase解析', cause: error);
    }
  }

  @override
  Future<List<MediaCategory>> queryCategories(
    MediaKind kind, {
    CancelToken? cancelToken,
  }) async {
    final channel = _channel(kind);
    final parsed = await _execute(
      channel.categories,
      kind,
      phase: '分类',
      cancelToken: cancelToken,
    );
    final categories = <String, MediaCategory>{};
    for (final row in parsed.rows) {
      final id = _text(row['id']);
      final name = _plainText(row['name']);
      if (channel.categoryIds.contains(id) && name.isNotEmpty) {
        categories[id] = MediaCategory(id: id, name: name, kind: kind);
      }
    }
    // 默认分类排在前面，界面不需要了解各站的分类编号。
    return [
      if (categories.containsKey(channel.defaultCategoryId))
        categories[channel.defaultCategoryId]!,
      ...categories.values.where(
        (item) => item.id != channel.defaultCategoryId,
      ),
    ];
  }

  @override
  Future<MediaPage> queryDiscover(
    MediaKind kind, {
    String? categoryId,
    MediaSort? sort,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final channel = _channel(kind);
    final curated = channel.curatedWorks;
    final selected =
        categoryId ?? (curated == null ? channel.defaultCategoryId : null);
    if (selected != null && !channel.categoryIds.contains(selected)) {
      throw const FormatException('分类不属于当前频道');
    }
    if (curated != null && page != 1) {
      return MediaPage(items: const [], page: page, hasMore: false);
    }
    final parsed = await _execute(
      channel.discover,
      kind,
      phase: '目录',
      source: curated?.keys.join(',') ?? '',
      categoryId: selected ?? '',
      sort: sort?.name ?? '',
      page: page,
      cancelToken: cancelToken,
    );
    return _page(
      parsed,
      channel.discover,
      kind,
      channel,
      page,
      selectedCategoryId: selected,
    );
  }

  @override
  Future<MediaPage> searchMedia(
    MediaKind kind,
    String keyword, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final channel = _channel(kind);
    final curated = channel.curatedWorks;
    final query = keyword.trim();
    if (query.isEmpty || (curated != null && page != 1)) {
      return MediaPage(items: const [], page: page, hasMore: false);
    }
    final parsed = await _execute(
      channel.search,
      kind,
      phase: '搜索',
      source: curated?.keys.join(',') ?? '',
      keyword: curated == null ? query : '',
      page: page,
      categoryId: curated == null ? channel.defaultCategoryId : '',
      cancelToken: cancelToken,
    );
    return _page(
      parsed,
      channel.search,
      kind,
      channel,
      page,
      curatedKeyword: curated == null ? null : query.toLowerCase(),
    );
  }

  MediaPage _page(
    CatalogParseResult parsed,
    CatalogOperation operation,
    MediaKind kind,
    CatalogChannel channel,
    int page, {
    String? selectedCategoryId,
    String? curatedKeyword,
  }) {
    final items = <String, MediaSummary>{};
    for (var i = 0; i < parsed.rows.length; i++) {
      final row = parsed.rows[i];
      if (!_allowsRow(channel, row)) continue;
      if (selectedCategoryId != null &&
          _text(row['categoryId']) != selectedCategoryId) {
        continue;
      }
      final rawNode = i < parsed.rawNodes.length ? parsed.rawNodes[i] : null;
      final rawMap = rawNode is Map
          ? Map<String, Object?>.from(rawNode)
          : null;
      final item = _summary(row, operation, kind, rawMap: rawMap);
      if (item == null) continue;
      if (curatedKeyword != null &&
          ![
            item.title,
            ..._strings(row['aliases']),
            ..._strings(rawMap?['vod_sub']),
            ...channel.curatedWorks![item.ref.id]!,
          ].any((text) => text.toLowerCase().contains(curatedKeyword))) {
        continue;
      }
      items[item.ref.key] = item;
      _cacheRowPayload(
        item: item,
        row: row,
        rawMap: rawMap,
        operation: operation,
        channel: channel,
      );
    }
    // 搜索页可能全部属于其它类型；仍沿用原站总页数，不能把过滤空页当末页。
    return MediaPage(
      items: items.values.toList(),
      page: page,
      hasMore: parsed.hasMore,
    );
  }

  bool _allowsRow(CatalogChannel channel, Map<String, Object?> row) {
    if (!channel.categoryIds.contains(_text(row['categoryId']))) return false;
    final curated = channel.curatedWorks;
    if (curated == null) return true;
    String? scalarId(Object? value) =>
        value is String || value is num ? _text(value) : null;
    final id = scalarId(row['id']);
    return id != null &&
        curated.containsKey(id) &&
        scalarId(row['source']) == id &&
        scalarId(row['categoryId']) != null;
  }

  Map<String, Object?> _apiFields(
    Object? node,
    Map<String, CatalogField> fields,
  ) => fields.map(
    (name, field) => MapEntry(
      name,
      field.path.isEmpty
          ? null
          : RestrictedJsonPath.readFirst(node, field.path),
    ),
  );

  void _cacheRowPayload({
    required MediaSummary item,
    required Map<String, Object?> row,
    required Map<String, Object?>? rawMap,
    required CatalogOperation operation,
    required CatalogChannel channel,
  }) {
    final richMeta = _extractRichMeta(
      summary: item,
      row: row,
      rawMap: rawMap,
      hasExplicitSeasons: channel.detail.seasonsPath.isNotEmpty,
    );
    MediaDetail? detail;
    SourcePlaylist? playlist;

    // 仅对无显式分季的 MacCMS API 完整载荷预生成 detail 与 playlist，实现 3→1 复用。
    if (operation.mode == RuleMode.api &&
        rawMap != null &&
        channel.detail.mode == RuleMode.api &&
        channel.detail.seasonsPath.isEmpty &&
        _looksLikeFullMacCmsVodNode(rawMap)) {
      if (channel.curatedWorks != null) {
        // 列表与详情可以配置不同的字段映射，不能只凭列表编号预缓存详情和线路。
        final detailRow = _apiFields(rawMap, channel.detail.fields);
        if (!_allowsRow(channel, detailRow) ||
            _text(detailRow['id']) != item.ref.id ||
            _text(detailRow['categoryId']) != _text(row['categoryId'])) {
          _payloadCache.invalidate(item.ref);
          return;
        }
      }
      detail = MediaDetail(
        summary: item,
        description: richMeta.description.isNotEmpty
            ? richMeta.description
            : _plainText(row['description']),
        aliases: richMeta.aliases,
        genres: richMeta.genres,
        castText: richMeta.actors.join(' / '),
      );
      playlist = _tryParseMacCmsPlaylist(item, rawMap);
    }

    _putPayload(
      _CatalogVodPayload(
        channel: channel,
        categoryId: _text(row['categoryId']),
        summary: item,
        richMeta: richMeta,
        detail: detail,
        playlist: playlist,
      ),
    );
  }

  void _putPayload(_CatalogVodPayload payload) {
    // 普通缓存会合并旧详情/线路，精选载荷必须整体替换，不能继承未经校验的部分。
    if (payload.channel.curatedWorks != null) {
      _payloadCache.invalidate(payload.ref);
    }
    _payloadCache.put(payload);
  }

  CachedVodPayload? _cachedPayload(MediaSummary item, CatalogChannel channel) {
    final payload = _payloadCache.get(item.ref);
    if (payload == null || channel.curatedWorks == null) return payload;
    if (payload is _CatalogVodPayload &&
        identical(payload.channel, channel) &&
        channel.categoryIds.contains(payload.categoryId)) {
      return payload;
    }
    _payloadCache.invalidate(item.ref);
    return null;
  }

  bool _looksLikeFullMacCmsVodNode(Map<String, Object?> rawMap) {
    final hasPlayUrl =
        rawMap['vod_play_url']?.toString().trim().isNotEmpty == true;
    final hasDetailFields =
        rawMap.containsKey('vod_content') ||
        rawMap.containsKey('vod_actor') ||
        rawMap.containsKey('vod_director');
    return hasPlayUrl || hasDetailFields;
  }

  SourcePlaylist? _tryParseMacCmsPlaylist(
    MediaSummary item,
    Map<String, Object?> rawMap,
  ) {
    final playUrl = rawMap['vod_play_url']?.toString().trim() ?? '';
    if (playUrl.isEmpty) return null;
    if (plugin.chapterMode != RuleMode.api ||
        plugin.chapterApiConfig.format != ApiChapterFormat.delimited) {
      return null;
    }
    try {
      final playlist = _parseApiPlaylist(item, {
        'list': [rawMap],
      });
      return playlist.roads.isEmpty ? null : playlist;
    } catch (_) {
      return null;
    }
  }

  SourcePlaylist _parseApiPlaylist(
    MediaSummary item,
    Object? document, {
    MediaSeason? season,
  }) {
    final parsed = _apiStrategy.parseChapters(
      jsonEncode(document),
      plugin.chapterApiConfig,
      source: season?.detailSource ?? item.detailSource,
      baseUrl: plugin.baseUrl,
    );
    return _buildPlaylistFromRoads(item, parsed.roads, season: season);
  }

  RichMediaMeta _extractRichMeta({
    required MediaSummary summary,
    required Map<String, Object?> row,
    required Map<String, Object?>? rawMap,
    required bool hasExplicitSeasons,
  }) {
    final doubanId = MediaTextNormalizer.cleanDoubanId(
      rawMap?['vod_douban_id'],
    );
    final doubanScore = MediaTextNormalizer.parseHonestScoreValue(
      rawMap?['vod_douban_score'],
    );
    final directors = MediaTextNormalizer.splitMultiValue(
      rawMap?['vod_director'],
    );
    final aliases = MediaTextNormalizer.splitMultiValue(
      rawMap?['vod_sub'] ?? row['aliases'],
    );
    final actors = MediaTextNormalizer.splitMultiValue(
      rawMap?['vod_actor'] ?? row['cast'],
    );
    final genres = MediaTextNormalizer.splitMultiValue(
      rawMap?['vod_class'] ?? row['genres'],
    );
    final description = MediaTextNormalizer.decodeHtmlRecursive(
      rawMap?['vod_content'] ?? row['description'],
    );
    final updatedAtText = MediaTextNormalizer.decodeHtmlRecursive(
      rawMap?['vod_time'],
    );
    final language = MediaTextNormalizer.decodeHtmlRecursive(
      rawMap?['vod_lang'],
    );
    final playFrom = MediaTextNormalizer.decodeHtmlRecursive(
      rawMap?['vod_play_from'],
    );
    final playUrl = _text(rawMap?['vod_play_url']);
    final dubVariant = MediaTextNormalizer.detectDubVariant(
      title: summary.title,
      statusText: summary.statusText,
      region: summary.region,
      playFrom: playFrom,
      language: language,
    );
    final seasonToken = MediaTextNormalizer.extractExplicitSeasonToken(
      summary.title,
    );
    final completion = MediaTextNormalizer.parseCompletionAndCount(
      summary.statusText,
    );
    final isCamOrTs = MediaTextNormalizer.detectCamOrTs(
      summary.title,
      statusText: summary.statusText,
    );

    return RichMediaMeta(
      doubanId: doubanId,
      doubanScore: doubanScore,
      directors: directors,
      aliases: aliases,
      actors: actors,
      genres: genres,
      description: description,
      updatedAtText: updatedAtText,
      language: language,
      playFrom: playFrom,
      playUrl: playUrl,
      hasExplicitSeasons: hasExplicitSeasons,
      dubVariant: dubVariant,
      seasonToken: seasonToken,
      isCompleted: completion.isCompleted,
      reportedEpisodeCount: completion.episodeCount,
      isCamOrTs: isCamOrTs,
    );
  }

  MediaSummary? _summary(
    Map<String, Object?> row,
    CatalogOperation operation,
    MediaKind kind, {
    Map<String, Object?>? rawMap,
  }) {
    final title = _plainText(row['title']);
    var source = _text(row['source']);
    if (title.isEmpty || source.isEmpty) return null;
    if (operation.mode == RuleMode.xpath) {
      source = _absoluteUrl(source);
      if (source.isEmpty) return null;
    }
    final rawId = _text(row['id']);
    // 无站内编号时保留完整查询参数，仅移除 URL 片段，不以标题猜测身份。
    final id = rawId.isNotEmpty ? rawId : source.split('#').first;

    final ratingPath = operation.fields['rating']?.path.trim() ?? '';
    final isMacCmsVodScore =
        operation.mode == RuleMode.api &&
        (ratingPath == r'$.vod_score' || ratingPath.endsWith('.vod_score'));
    final honestRating = MediaTextNormalizer.parseHonestRating(
      doubanScore: rawMap?['vod_douban_score'],
      rawRating: row['rating'],
      isMacCmsVodScore: isMacCmsVodScore,
    );

    return MediaSummary(
      ref: MediaRef.source(ruleId: ruleId, kind: kind, id: id),
      title: title,
      detailSource: source,
      sourceName: plugin.name,
      posterUrl: _absoluteUrl(_text(row['poster'])),
      year: MediaTextNormalizer.cleanYear(row['year']),
      region: _plainText(row['region']),
      statusText: _plainText(row['status']),
      ratingText: honestRating,
    );
  }

  CatalogChannel _channelForItem(MediaSummary item) {
    if (item.ref.provider != 'rule' || item.ref.ruleId != ruleId) {
      throw const FormatException('作品来源与当前规则不一致');
    }
    final channel = _channel(item.ref.kind);
    final curated = channel.curatedWorks;
    if (curated != null &&
        (!curated.containsKey(item.ref.id) ||
            item.detailSource != item.ref.id)) {
      throw const FormatException('作品编号或详情入口与精选规则不一致');
    }
    return channel;
  }

  @override
  Future<MediaDetail> queryDetail(
    MediaSummary item, {
    CancelToken? cancelToken,
  }) async {
    final channel = _channelForItem(item);
    if (channel.detail.mode == RuleMode.api &&
        channel.detail.seasonsPath.isEmpty) {
      final cached = _cachedPayload(item, channel);
      if (cached?.detail != null) {
        return cached!.detail!;
      }
    }

    final parsed = await _execute(
      channel.detail,
      item.ref.kind,
      phase: '详情',
      source: item.detailSource,
      cancelToken: cancelToken,
    );
    for (var i = 0; i < parsed.rows.length; i++) {
      final row = parsed.rows[i];
      if (!_allowsRow(channel, row)) continue;
      final normalizedRow = channel.detail.mode == RuleMode.xpath
          ? _normalizeDetailSourceAlias(row, item.detailSource)
          : row;
      final rawNode = i < parsed.rawNodes.length ? parsed.rawNodes[i] : null;
      final rawMap = rawNode is Map
          ? Map<String, Object?>.from(rawNode)
          : null;
      final summary = _summary(
        normalizedRow,
        channel.detail,
        item.ref.kind,
        rawMap: rawMap,
      );
      if (summary == null || summary.ref != item.ref) continue;
      final seasons = <MediaSeason>[];
      final seen = <String>{};
      // 精选详情响应可能夹有其它作品，仅从已匹配的节点读取分季入口。
      final seasonRows =
          channel.curatedWorks != null && channel.detail.seasonsPath.isNotEmpty
          ? RestrictedJsonPath.read(
              rawNode,
              channel.detail.seasonsPath,
            ).map((node) => _apiFields(node, channel.detail.seasonFields))
          : parsed.seasons;
      for (final season in seasonRows) {
        final id = _text(season['id']);
        final name = _plainText(season['name']);
        if (id.isEmpty || name.isEmpty || !seen.add(id)) continue;
        var source = _text(season['source']);
        if (source.isNotEmpty && channel.detail.mode == RuleMode.xpath) {
          source = _absoluteUrl(source);
        }
        seasons.add(
          MediaSeason(
            id: id,
            name: name,
            number: int.tryParse(_text(season['number'])),
            detailSource: source.isEmpty ? null : source,
          ),
        );
      }
      final detail = MediaDetail(
        summary: summary,
        description: _plainText(row['description']),
        aliases: _strings(row['aliases']),
        genres: _strings(row['genres']),
        castText: _plainText(row['cast']),
        seasons: seasons,
      );

      // 冷启动从历史/收藏直达详情页时，同样顺带缓存 MacCMS 播放列表与富元数据，省去二次请求。
      if (channel.detail.mode == RuleMode.api &&
          rawMap != null &&
          channel.detail.seasonsPath.isEmpty) {
        final richMeta = _extractRichMeta(
          summary: summary,
          row: normalizedRow,
          rawMap: rawMap,
          hasExplicitSeasons: seasons.isNotEmpty,
        );
        final playlist = _tryParseMacCmsPlaylist(summary, rawMap);
        _putPayload(
          _CatalogVodPayload(
            channel: channel,
            categoryId: _text(row['categoryId']),
            summary: summary,
            richMeta: richMeta,
            detail: detail,
            playlist: playlist,
          ),
        );
      }
      return detail;
    }
    throw CatalogErrorException(plugin.name, '详情', cause: '没有匹配作品编号和频道分类的条目');
  }

  @override
  Future<SourcePlaylist> queryPlaylist(
    MediaSummary item, {
    MediaSeason? season,
    CancelToken? cancelToken,
  }) async {
    final channel = _channelForItem(item);
    // 季缺少独立章节入口时拒绝播放，不能把原作品列表误标成其它季。
    if (season != null && (season.detailSource?.trim().isEmpty ?? true)) {
      throw CatalogErrorException(
        plugin.name,
        '分季播放列表',
        cause: '所选季缺少章节入口，请检查 seasonFields.source 配置与响应',
      );
    }

    if (channel.curatedWorks != null) {
      // 从历史直达播放时没有目录上下文；先校验详情，不能只信任调用方传入的编号/分季。
      final detail = await queryDetail(item, cancelToken: cancelToken);
      if (season != null &&
          !detail.seasons.any(
            (entry) =>
                entry.id == season.id &&
                entry.detailSource == season.detailSource,
          )) {
        throw CatalogErrorException(
          plugin.name,
          '分季播放列表',
          cause: '分季入口与精选作品详情不一致',
        );
      }
    }
    // 仅当无显式分季时允许命中缓存；含 season != null 严格绕过原作品缓存按季独立请求。
    if (season == null) {
      final cached = _cachedPayload(item, channel);
      if (cached?.playlist != null && cached!.playlist!.roads.isNotEmpty) {
        return cached.playlist!;
      }
    }

    final source = season == null
        ? item.detailSource
        : season.detailSource!.trim();
    if (channel.curatedWorks != null) {
      return _queryCuratedChapters(item, channel, source, season, cancelToken);
    }
    final chapters = await _engine.queryChapters(
      plugin.executionConfig,
      source,
      cancelToken: cancelToken,
    );
    final playlist = _buildPlaylistFromRoads(
      item,
      chapters.roads,
      season: season,
    );
    if (playlist.roads.isEmpty) throw ChapterErrorException(plugin.name);
    return playlist;
  }

  Future<SourcePlaylist> _queryCuratedChapters(
    MediaSummary item,
    CatalogChannel channel,
    String source,
    MediaSeason? season,
    CancelToken? cancelToken,
  ) async {
    if (plugin.chapterMode != RuleMode.api) {
      throw ChapterErrorException(plugin.name, cause: '精选作品的独立章节须通过 API 校验编号和分类');
    }
    final operation = CatalogOperation(
      mode: RuleMode.api,
      request: plugin.chapterApiConfig.request,
      listPath: channel.detail.listPath,
      fields: channel.detail.fields,
    );
    late final String raw;
    try {
      raw = await _engine.requestCatalog(
        plugin.executionConfig,
        operation,
        {'source': source},
        phase: '播放列表',
        cancelToken: cancelToken,
      );
    } on CatalogErrorException catch (error) {
      throw ChapterErrorException(plugin.name, cause: error.cause);
    }
    if (cancelToken?.isCancelled == true) {
      throw cancelToken!.cancelError ?? StateError('请求已取消');
    }
    try {
      final document = _apiStrategy.decodeResponse(raw);
      final nodes = operation.listPath.isEmpty
          ? [document]
          : RestrictedJsonPath.read(document, operation.listPath);
      for (final node in nodes.whereType<Map<String, Object?>>()) {
        final row = _apiFields(node, operation.fields);
        if (!_allowsRow(channel, row) || _text(row['id']) != item.ref.id) {
          continue;
        }
        // 源站可能忽略 ids：只保留匹配的作品，同时保留章节模板依赖的外层字段。
        final scoped = _branchToWork(document, node);
        final playlist = _parseApiPlaylist(item, scoped, season: season);
        if (playlist.roads.isNotEmpty) return playlist;
      }
    } catch (error) {
      throw ChapterErrorException(plugin.name, cause: error);
    }
    throw ChapterErrorException(plugin.name, cause: '播放列表缺少匹配作品编号和频道分类的线路');
  }

  Object? _branchToWork(Object? value, Map<String, Object?> work) {
    if (identical(value, work)) return work;
    if (value is Map<String, Object?>) {
      for (final entry in value.entries) {
        final branch = _branchToWork(entry.value, work);
        if (branch != null) return {...value, entry.key: branch};
      }
    } else if (value is List) {
      for (final entry in value) {
        final branch = _branchToWork(entry, work);
        if (branch != null) return [branch];
      }
    }
    return null;
  }

  SourcePlaylist _buildPlaylistFromRoads(
    MediaSummary item,
    List<Road> roads, {
    MediaSeason? season,
  }) {
    final result = <PlaybackRoad>[];
    final seenRoads = <String>{};
    for (var roadIndex = 0; roadIndex < roads.length; roadIndex++) {
      final road = roads[roadIndex];
      final episodes = <PlayableEpisode>[];
      final numbers = [
        for (var i = 0; i < road.identifier.length; i++)
          if (item.ref.kind == MediaKind.sports &&
              road.generatedNameIndices.contains(i))
            null
          else
            _episodeNumber(road.identifier[i]),
      ];
      for (var index = 0; index < road.data.length; index++) {
        final url = _absoluteUrl(road.data[index]);
        if (url.isEmpty) continue;
        final originalTitle = index < road.identifier.length
            ? _plainText(road.identifier[index])
            : '';
        final number = index < numbers.length ? numbers[index] : null;
        final isFeature =
            road.data.length == 1 &&
            (item.ref.kind == MediaKind.movie ||
                (item.ref.kind == MediaKind.sports && number == null));
        final uniqueNumber =
            number != null &&
            numbers.where((candidate) => candidate == number).length == 1;
        episodes.add(
          PlayableEpisode(
            id: isFeature
                ? 'feature'
                : uniqueNumber
                ? 'episode:$number'
                : url,
            title: isFeature
                ? '正片'
                : originalTitle.isNotEmpty
                ? originalTitle
                : '播放项 ${index + 1}',
            url: url,
            number: isFeature ? null : number,
            seasonId: season?.id,
          ),
        );
      }
      if (episodes.isNotEmpty) {
        final uniqueName =
            road.name.trim().isNotEmpty &&
            !RegExp(r'^播放线路\d+$').hasMatch(road.name) &&
            roads.where((candidate) => candidate.name == road.name).length == 1;
        // 唯一源站线路名不受重排影响；缺少名称或重名时使用入口集合指纹。
        final urls = episodes.map((episode) => episode.url).toList()..sort();
        final stableId = uniqueName
            ? 'name:${road.name}'
            : 'entries:${sha256.convert(utf8.encode(jsonEncode(urls)))}';
        if (!seenRoads.add(stableId)) continue;
        result.add(
          PlaybackRoad(id: stableId, name: road.name, episodes: episodes),
        );
      }
    }
    return SourcePlaylist(roads: result, season: season);
  }

  // 只接受明确集号，避免将 1080P 或 S02E03 中的首个数字识别为集号。
  int? _episodeNumber(String title) =>
      MediaTextNormalizer.parseEpisodeNumber(title);

  Map<String, Object?> _normalizeDetailSourceAlias(
    Map<String, Object?> row,
    String expectedDetailSource,
  ) {
    final rawSource = _text(row['source']);
    if (rawSource.isEmpty) return row;
    // 部分标准 HTML 详情页无 canonical 链接，仅在评分等节点暴露站内数字 ID；
    // 若该 ID 与请求详情 URL 中的路径编号完全匹配，则沿用原详情入口 URL。
    if (RegExp(r'^\d+$').hasMatch(rawSource) &&
        RegExp(
          '(^|[^\\d])${RegExp.escape(rawSource)}([^\\d]|\$)',
        ).hasMatch(expectedDetailSource)) {
      return {...row, 'source': expectedDetailSource};
    }
    final parsedSource = _absoluteUrl(rawSource);
    if (parsedSource.isEmpty || parsedSource == expectedDetailSource) {
      return row;
    }
    final parsedUri = Uri.tryParse(parsedSource);
    final expectedUri = Uri.tryParse(expectedDetailSource);
    if (parsedUri == null || expectedUri == null) return row;
    final parsedHost = parsedUri.host.toLowerCase();
    final expectedHost = expectedUri.host.toLowerCase();
    final sameWwwAlias =
        parsedHost == expectedHost ||
        'www.$parsedHost' == expectedHost ||
        parsedHost == 'www.$expectedHost';
    String trimSlash(String path) =>
        path.endsWith('/') && path.length > 1
            ? path.substring(0, path.length - 1)
            : path;
    if (sameWwwAlias &&
        parsedUri.scheme == expectedUri.scheme &&
        parsedUri.port == expectedUri.port &&
        trimSlash(parsedUri.path) == trimSlash(expectedUri.path) &&
        parsedUri.query == expectedUri.query) {
      return {...row, 'source': expectedDetailSource};
    }
    return row;
  }

  String _absoluteUrl(String value) {
    if (value.isEmpty) return '';
    final normalized = normalizeEpisodeUrl(plugin.baseUrl, value);
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        !const ['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      return '';
    }
    return normalized;
  }

  String _text(Object? value) => value?.toString().trim() ?? '';
  String _plainText(Object? value) =>
      MediaTextNormalizer.decodeHtmlRecursive(value);
  List<String> _strings(Object? value) =>
      MediaTextNormalizer.splitMultiValue(value);
}

/// 保留生成载荷的规则快照与分类，让精选校验不会信任普通规则或旧配置的缓存。
class _CatalogVodPayload extends CachedVodPayload {
  _CatalogVodPayload({
    required this.channel,
    required this.categoryId,
    required super.summary,
    required super.richMeta,
    super.detail,
    super.playlist,
  }) : super(ref: summary.ref, cachedAt: DateTime.now());

  final CatalogChannel channel;
  final String categoryId;
}
