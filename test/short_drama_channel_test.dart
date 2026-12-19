import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/download/download_target.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/short_drama/short_drama_browse_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_detail_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_playback_session.dart';
import 'package:kazumi/pages/short_drama/short_drama_search_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_sources_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_ui_components.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:kazumi/services/player/audio_controller.dart';
import 'package:kazumi/services/plugin/plugin_import_parser.dart';
import 'package:kazumi/services/plugin/rule_engine.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_end_pool.dart';
import 'package:kazumi/services/short_drama/short_drama_preheater.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/encoding.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:media_kit/media_kit.dart' show VideoParams;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakeRuleExecutor implements RuleRequestExecutor {
  _FakeRuleExecutor(this.handler);
  final Future<String> Function(
    PreparedRuleRequest request,
    RuleExecutionConfig config,
  )
  handler;

  @override
  Future<String> execute(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    CancelToken? cancelToken,
  }) => handler(request, config);
}

class _FakeVideoSourceService implements IVideoSourceService {
  _FakeVideoSourceService({this.resolver});

  final Future<VideoSource> Function(
    String episodeUrl,
    bool useLegacyParser,
    int offset,
  )?
  resolver;

  final List<({String url, bool useLegacyParser, int offset})> calls = [];
  bool cancelled = false;
  bool disposed = false;

  @override
  Future<VideoSource> resolve(
    String episodeUrl, {
    required bool useLegacyParser,
    int offset = 0,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((
      url: episodeUrl,
      useLegacyParser: useLegacyParser,
      offset: offset,
    ));
    if (resolver != null) {
      return resolver!(episodeUrl, useLegacyParser, offset);
    }
    return VideoSource(
      url: 'https://cdn.sniffed.example.com/stream.m3u8',
      offset: offset,
      type: VideoSourceType.online,
      format: VideoSourceFormat.hls,
    );
  }

  @override
  void cancel() {
    cancelled = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;

  @override
  Future<String> getTemporaryPath() async => path;

  @override
  Future<String> getApplicationSupportPath() async => path;
}

class _NoTimerImageCacheManager implements ImageCacheManager {
  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) => Stream<FileResponse>.error(const SocketException('offline test'));

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => Stream<FileResponse>.error(const SocketException('offline test'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late Box<String> sourcesBox;
  late Box<String> stateBox;
  late PathProviderPlatform prevPathProvider;
  late BaseCacheManager prevCacheManager;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kazumi_short_drama_test_');
    prevPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(tempDir.path);
    prevCacheManager = CachedNetworkImageProvider.defaultCacheManager;
    CachedNetworkImageProvider.defaultCacheManager =
        _NoTimerImageCacheManager();
    Hive.init(tempDir.path);
    sourcesBox = await Hive.openBox<String>(
      'plus_short_drama_sources_test',
      bytes: Uint8List(0),
    );
    stateBox = await Hive.openBox<String>(
      'plus_short_drama_state_test',
      bytes: Uint8List(0),
    );
  });

  setUp(() async {
    await sourcesBox.clear();
    await stateBox.clear();
  });

  tearDownAll(() async {
    CachedNetworkImageProvider.defaultCacheManager = prevCacheManager;
    PathProviderPlatform.instance = prevPathProvider;
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('MediaKind.shortDrama 边界隔离', () {
    test('红果短剧为独立顶层频道，不进入点播四表与离线下载集合', () {
      expect(MediaKind.values, contains(MediaKind.shortDrama));
      expect(MediaKind.shortDrama.label, '红果短剧');
      expect(MediaKind.shortDrama.isShortDrama, isTrue);
      expect(MediaKind.vodValues, isNot(contains(MediaKind.shortDrama)));
      expect(MediaKind.vodNames, isNot(contains('shortDrama')));
      expect(DownloadTarget.supportsSource(MediaKind.shortDrama), isFalse);
      expect(MediaKind.parse('shortDrama'), MediaKind.shortDrama);
    });
  });

  group('ShortDramaRepository 独立存储与增量预置', () {
    test('预置 6 个短剧源（且严格排除擦边分类），尊重用户停用与删除并持久化追剧与续播', () async {
      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      expect(repo.sources, hasLength(6));
      final modu = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.modu',
      );
      final zy360 = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.zy360',
      );
      final hongniu = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.hongniu',
      );
      final jinying = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.jinying',
      );
      final iqiyi = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.iqiyi',
      );
      // 严禁包含擦边短剧 ID（红牛 50、金鹰 47），并补齐 AI 漫剧合法分类
      expect(modu.allAllowedCategoryIds, containsAll([38, 42]));
      expect(modu.isStandardPort, isTrue);
      expect(zy360.isStandardPort, isTrue);
      expect(hongniu.allAllowedCategoryIds, isNot(contains(50)));
      expect(hongniu.allAllowedCategoryIds, contains(51));
      expect(hongniu.isStandardPort, isFalse);
      expect(jinying.allAllowedCategoryIds, isNot(contains(47)));
      expect(jinying.isStandardPort, isFalse);
      expect(iqiyi.allAllowedCategoryIds, containsAll([38, 43]));

      await repo.setSourceEnabled('kazumi-plus.short-drama.iqiyi', false);
      await repo.removeSource('kazumi-plus.short-drama.zy360');

      const drama = ShortDramaItem(
        id: 'hg:7709512254240066584',
        title: '闪婚老公大十岁',
        episodeCount: 90,
      );
      expect(drama.hongguoSeriesId, '7709512254240066584');
      expect(
        drama.hongguoWebUrl,
        'https://hongguoduanju.com/player/7709512254240066584',
      );
      await repo.toggleFavorite(drama);
      await repo.saveWatchProgress(
        item: drama,
        episodeIndex: 4,
        episodeTitle: '第 5 集',
        positionMs: 45000,
        durationMs: 120000,
        preferredSourceId: 'kazumi-plus.short-drama.modu',
      );
      await repo.setPinnedSourceId(drama.id, 'kazumi-plus.short-drama.ruyi');

      final reloaded = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await reloaded.init(forceReinit: true);
      expect(
        reloaded.sources
            .firstWhere((s) => s.id == 'kazumi-plus.short-drama.iqiyi')
            .enabled,
        isFalse,
      );
      expect(
        reloaded.sources.any((s) => s.id == 'kazumi-plus.short-drama.zy360'),
        isFalse,
      );
      expect(reloaded.isFavorite(drama.id), isTrue);
      expect(reloaded.progressFor(drama.id)?.episodeIndex, 4);
      expect(reloaded.progressFor(drama.id)?.positionSeconds, 45);
      expect(
        reloaded.pinnedSourceId(drama.id),
        'kazumi-plus.short-drama.ruyi',
      );
    });

    test('老版本升级时同步预置源新分类与端口标记，同时保留用户禁用与删除状态', () async {
      await sourcesBox.put(
        'sd_seeded_preset_ids_v1',
        jsonEncode([
          'kazumi-plus.short-drama.modu',
          'kazumi-plus.short-drama.hongniu',
          'kazumi-plus.short-drama.zy360',
        ]),
      );
      await sourcesBox.put(
        'sd_sources_v1',
        jsonEncode([
          const ShortDramaSourceConfig(
            id: 'kazumi-plus.short-drama.modu',
            name: '魔都短剧',
            apiBaseUrl: 'https://www.mdzyapi.com/api.php/provide/vod/',
            allAllowedCategoryIds: [38],
            enabled: true,
            priority: 1,
            isPreset: true,
            isStandardPort: true,
          ).toJson(),
          const ShortDramaSourceConfig(
            id: 'kazumi-plus.short-drama.hongniu',
            name: '红牛短剧',
            apiBaseUrl:
                'https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8/',
            allAllowedCategoryIds: [43, 44],
            enabled: false,
            priority: 2,
            isPreset: true,
            isStandardPort: true,
          ).toJson(),
        ]),
      );

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      final modu = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.modu',
      );
      final hongniu = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.hongniu',
      );
      expect(modu.allAllowedCategoryIds, containsAll([38, 42]));
      expect(hongniu.enabled, isFalse);
      expect(hongniu.isStandardPort, isFalse);
      expect(hongniu.allAllowedCategoryIds, contains(51));
      expect(hongniu.allAllowedCategoryIds, isNot(contains(50)));
      // zy360 已在 seeded 中但不在 sources 中（代表用户曾删除），绝不自动重装
      expect(
        repo.sources.any((s) => s.id == 'kazumi-plus.short-drama.zy360'),
        isFalse,
      );
    });
  });

  group('HongguoCatalogService 实时榜单解析', () {
    test('准确解析红果热播榜与漫剧榜字段及分页状态', () {
      final raw = jsonEncode({
        'code': 0,
        'data': {
          'has_more': true,
          'next_offset': 15,
          'cell_view': {
            'cell_data': [
              {
                'video_data': [
                  {
                    'series_id': '7709512254240066584',
                    'title': '闪婚老公大十岁',
                    'cover': 'https://p3.example.com/cover.jpg',
                    'video_desc': '先婚后爱甜宠故事',
                    'episode_cnt': 90,
                    'rec_text': '5673万推荐',
                    'sub_title': '爱情·都市爱情',
                    'recommend_info': '{"rank": 2}',
                  },
                ],
              },
            ],
          },
        },
      });

      final parsed = HongguoCatalogService.parseRankResponse(
        raw,
        board: HongguoBoard.hotPlay,
        offset: 0,
      );
      expect(parsed.hasMore, isTrue);
      expect(parsed.nextOffset, 15);
      expect(parsed.items, hasLength(1));
      final item = parsed.items.single;
      expect(item.id, 'hg:7709512254240066584');
      expect(item.title, '闪婚老公大十岁');
      expect(item.episodeCount, 90);
      expect(item.heatText, '5673万推荐');
      expect(item.rank, 2);
      expect(item.tags, ['爱情', '都市爱情']);
    });
  });

  group('ShortDramaSourceService 严格剧名匹配、白名单过滤与线路排序', () {
    test('剧名匹配器严格区分续集序号，不把第 2/3 部错配成第 1 部', () {
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '这个家我罩了2',
          '这个家我罩了 2',
        ),
        isTrue,
      );
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '这个家我罩了2',
          '这个家我罩了',
        ),
        isFalse,
      );
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '母凭子贵后被皇家宠上天3',
          '母凭子贵后被皇家宠上天 第三季',
        ),
        isTrue,
      );
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '母凭子贵后被皇家宠上天3',
          '母凭子贵后被皇家宠上天2',
        ),
        isFalse,
      );
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '闪婚老公大十岁',
          '《闪婚老公大十岁》',
        ),
        isTrue,
      );
    });

    test('过滤擦边短剧分类并按「固定源 > 443 分集 > 443 合全集 > 非标端口」排序', () {
      const cfg = ShortDramaSourceConfig(
        id: 'kazumi-plus.short-drama.hongniu',
        name: '红牛短剧',
        apiBaseUrl: 'https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8/',
        allAllowedCategoryIds: [44, 46],
        isStandardPort: true,
      );

      final raw = jsonEncode({
        'list': [
          {
            'vod_id': '101',
            'vod_name': '擦边违规测试剧',
            'type_id': 50,
            'type_name': '擦边短剧',
            'vod_play_from': 'hnm3u8',
            'vod_play_url': r'全集$https://example.com/bad.m3u8',
          },
          {
            'vod_id': '102',
            'vod_name': '闪婚老公大十岁',
            'type_id': 46,
            'type_name': '言情总裁',
            'vod_remarks': '全集完结',
            'vod_time': '2026-12-02 09:00:00',
            'vod_play_from': 'hnm3u8',
            'vod_play_url': r'全集$https://hn.example.com/102.m3u8',
          },
        ],
      });

      final list = ShortDramaSourceService.parseMacCmsListResponse(
        raw,
        source: cfg,
        strictAllowedOnly: true,
      );
      expect(list, hasLength(1));
      expect(list.single.title, '闪婚老公大十岁');

      final sorted = ShortDramaSourceService.sortResolvedLines(
        const [
          ShortDramaResolvedLine(
            sourceId: 'non_std',
            sourceName: '非标端口源',
            vodId: '1',
            isStandardPort: false,
            isMergedCollection: false,
            episodes: [
              ShortDramaEpisode(index: 1, title: '第1集', url: 'https://a/1.m3u8'),
              ShortDramaEpisode(index: 2, title: '第2集', url: 'https://a/2.m3u8'),
            ],
          ),
          ShortDramaResolvedLine(
            sourceId: 'std_merged',
            sourceName: '443 合全集源',
            vodId: '2',
            isStandardPort: true,
            isMergedCollection: true,
            episodes: [
              ShortDramaEpisode(index: 1, title: '全集', url: 'https://b/all.m3u8'),
            ],
          ),
          ShortDramaResolvedLine(
            sourceId: 'std_split',
            sourceName: '443 分集源',
            vodId: '3',
            isStandardPort: true,
            isMergedCollection: false,
            episodes: [
              ShortDramaEpisode(index: 1, title: '第1集', url: 'https://c/1.m3u8'),
              ShortDramaEpisode(index: 2, title: '第2集', url: 'https://c/2.m3u8'),
            ],
          ),
        ],
        pinnedSourceId: 'std_merged',
      );
      expect(sorted.map((e) => e.sourceId), [
        'std_merged',
        'std_split',
        'non_std',
      ]);
    });

    test('剥离采集站尾部噪音标签、支持冒号副标题受限匹配并拒绝近似误配', () async {
      expect(
        ShortDramaSourceService.stripTitleNoise('灵葫仙缘    Ai'),
        '灵葫仙缘',
      );
      expect(
        ShortDramaSourceService.stripTitleNoise('万妖图录传第十五季       漫剧'),
        '万妖图录传第十五季',
      );
      expect(
        ShortDramaSourceService.extractSequelNumber('万妖图录传第二十一季'),
        21,
      );
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '万妖图录传第十五季',
          '万妖图录传第十五季       漫剧',
        ),
        isTrue,
      );
      expect(
        ShortDramaSourceService.isStrictDramaTitleMatch(
          '万妖图录传第十五季',
          '万妖图录传第十二季',
        ),
        isFalse,
      );
      expect(
        ShortDramaSourceService.isSubtitlePrefixTitleMatch(
          '灵葫仙缘：凡夫问道',
          '灵葫仙缘    Ai',
        ),
        isTrue,
      );
      // 严禁把近似剧名误配为同剧
      expect(
        ShortDramaSourceService.isSubtitlePrefixTitleMatch(
          '锦绣家风：岁月温情',
          '锦绣知夏',
        ),
        isFalse,
      );
      expect(
        ShortDramaSourceService.isSubtitlePrefixTitleMatch(
          '破产当天，亲闺女成了全家靠山',
          '破产当天，亲人撕碎我的体面',
        ),
        isFalse,
      );
      expect(
        ShortDramaSourceService.buildSearchQueries('灵葫仙缘：凡夫问道'),
        ['灵葫仙缘：凡夫问道', '灵葫仙缘'],
      );

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      final queriesSeen = <String>[];
      final service = ShortDramaSourceService(
        repository: repo,
        textFetcher: (url) async {
          final uri = Uri.parse(url);
          final wd = uri.queryParameters['wd'] ?? '';
          queriesSeen.add(wd);
          if (uri.host == '360zy.com' && wd == '灵葫仙缘') {
            return jsonEncode({
              'list': [
                {
                  'vod_id': '999',
                  'vod_name': '灵葫仙缘    Ai',
                  'type_id': 46,
                  'type_name': '爽文短剧',
                  'vod_pic': 'not-a-valid-url',
                  'vod_remarks': '全集',
                  'vod_play_from': '360m3u8',
                  'vod_play_url': r'全集$https://vod1.maowushi.com/demo.m3u8',
                },
              ],
            });
          }
          return jsonEncode({'list': const []});
        },
      );
      addTearDown(service.dispose);

      final lines = await service.resolveLines(
        const ShortDramaItem(
          id: 'hg:7703596559572667454',
          title: '灵葫仙缘：凡夫问道',
        ),
      );
      expect(queriesSeen, contains('灵葫仙缘：凡夫问道'));
      expect(queriesSeen, contains('灵葫仙缘'));
      expect(lines, hasLength(1));
      expect(lines.single.sourceId, 'kazumi-plus.short-drama.zy360');
      expect(lines.single.coverUrl, isEmpty);
    });
  });

  group('ShortDramaPlaybackSession 视频参数解析', () {
    test('支持 dw/dh、w/h、播放器尺寸回退以及 90/270 度旋转校正', () {
      expect(
        ShortDramaPlaybackSession.extractVideoDimensions(
          const VideoParams(dw: 1080, dh: 1920, rotate: 0),
        ),
        (width: 1080, height: 1920),
      );
      expect(
        ShortDramaPlaybackSession.extractVideoDimensions(
          const VideoParams(w: 720, h: 1280),
        ),
        (width: 720, height: 1280),
      );
      expect(
        ShortDramaPlaybackSession.extractVideoDimensions(
          const VideoParams(),
          fallbackWidth: 1080,
          fallbackHeight: 1920,
        ),
        (width: 1080, height: 1920),
      );
      expect(
        ShortDramaPlaybackSession.extractVideoDimensions(
          const VideoParams(dw: 1920, dh: 1080, rotate: 90),
        ),
        (width: 1080, height: 1920),
      );
      expect(
        ShortDramaPlaybackSession.extractVideoDimensions(const VideoParams()),
        isNull,
      );
    });
  });

  group('ShortDramaDetailPage 红果官网外链兜底', () {
    testWidgets('公开源暂未同步时展示红果官网跳转入口并拉起正确链接', (tester) async {
      late ShortDramaSourceService sourceService;
      Uri? launchedUri;

      await tester.runAsync(() async {
        final repo = ShortDramaRepository(
          sourcesBox: sourcesBox,
          stateBox: stateBox,
        );
        await repo.init(forceReinit: true);
        sourceService = ShortDramaSourceService(
          repository: repo,
          textFetcher: (_) async => jsonEncode({'list': const []}),
        );
      });
      addTearDown(sourceService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: ShortDramaDetailPage(
            item: const ShortDramaItem(
              id: 'hg:7710503618658454553',
              title: '初见玫瑰',
              episodeCount: 78,
            ),
            sourceService: sourceService,
            urlLauncher: (uri) async {
              launchedUri = uri;
              return true;
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('公开全集源同步中'), findsOneWidget);
      expect(find.text('浏览器打开红果官网'), findsOneWidget);

      await tester.tap(find.text('浏览器打开红果官网'));
      await tester.pump();

      expect(
        launchedUri,
        Uri.parse('https://hongguoduanju.com/player/7710503618658454553'),
      );
    });
  });

  group('ShortDramaBrowsePage Widget 渲染', () {
    testWidgets('展示红果热榜、支持切换榜单及最新全集三视图', (tester) async {
      late HongguoCatalogService catalog;
      late ShortDramaSourceService sourceService;

      await tester.runAsync(() async {
        final repo = ShortDramaRepository(
          sourcesBox: sourcesBox,
          stateBox: stateBox,
        );
        await repo.init(forceReinit: true);

        catalog = HongguoCatalogService(
          repository: repo,
          textFetcher: (url) async {
            if (url.contains('new_rank')) {
              return jsonEncode({
                'code': 0,
                'data': {
                  'has_more': false,
                  'cell_view': {
                    'cell_data': [
                      {
                        'video_data': [
                          {
                            'series_id': '2001',
                            'title': '新剧榜测试剧',
                            'episode_cnt': 60,
                            'rec_text': '120万热度',
                          },
                        ],
                      },
                    ],
                  },
                },
              });
            }
            return jsonEncode({
              'code': 0,
              'data': {
                'has_more': false,
                'cell_view': {
                  'cell_data': [
                    {
                      'video_data': [
                        {
                          'series_id': '1001',
                          'title': '热播榜测试剧',
                          'episode_cnt': 80,
                          'rec_text': '5000万推荐',
                        },
                      ],
                    },
                  ],
                },
              },
            });
          },
        );
        sourceService = ShortDramaSourceService(
          repository: repo,
          textFetcher: (url) async => jsonEncode({
            'list': [
              {
                'vod_id': '501',
                'vod_name': '最新全集测试剧',
                'type_id': 38,
                'type_name': '短剧',
                'vod_remarks': '全集',
                'vod_time': '2026-12-02 10:00:00',
                'vod_play_from': 'modum3u8',
                'vod_play_url': r'全集$https://example.com/501.m3u8',
              },
            ],
          }),
        );
        await catalog.ensureBoardLoaded(HongguoBoard.hotPlay);
        await sourceService.ensureLatestLoaded(ShortDramaCategory.all);
      });
      addTearDown(() {
        catalog.dispose();
        sourceService.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: Scaffold(
            body: ShortDramaBrowsePage(
              catalogService: catalog,
              sourceService: sourceService,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('热播榜测试剧'), findsOneWidget);

      await tester.tap(find.widgetWithText(ChoiceChip, '新剧榜'));
      await tester.runAsync(() => catalog.ensureBoardLoaded(HongguoBoard.newRank));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('新剧榜测试剧'), findsOneWidget);

      await tester.tap(find.text('最新全集'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('最新全集测试剧'), findsOneWidget);
    });
  });

  group('统一 Plugin 规则体系（方案 A）与 XPath + 网页嗅探播放', () {
    test('规则系统允许 shortDrama 频道且不污染点播四频道，预置 6 份短剧规则可增量安装且尊重删除', () async {
      expect(MediaKind.ruleSupportedNames, contains('shortDrama'));
      expect(MediaKind.vodNames, isNot(contains('shortDrama')));

      final isolatedDir = await Directory.systemTemp.createTemp(
        'kazumi_short_drama_plugins_',
      );
      final prevProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPaths(isolatedDir.path);
      addTearDown(() async {
        PathProviderPlatform.instance = prevProvider;
        if (await isolatedDir.exists()) {
          await isolatedDir.delete(recursive: true);
        }
      });

      final controller = PluginsController(catalogLoader: () async => []);
      await controller.init();

      final sdPlugins = controller.pluginList
          .where(ShortDramaSourceService.isShortDramaPlugin)
          .toList();
      expect(
        sdPlugins.map((p) => p.ruleId),
        unorderedEquals([
          'kazumi-plus.short-drama.modu',
          'kazumi-plus.short-drama.zy360',
          'kazumi-plus.short-drama.ruyi',
          'kazumi-plus.short-drama.hongniu',
          'kazumi-plus.short-drama.jinying',
          'kazumi-plus.short-drama.iqiyi',
          'kazumi-plus.short-drama.dbku',
        ]),
      );

      final dbku = sdPlugins.firstWhere(
        (p) => p.ruleId == 'kazumi-plus.short-drama.dbku',
      );
      expect(dbku.searchMode, 'xpath');
      expect(dbku.chapterMode, 'xpath');
      expect(dbku.useWebview, isTrue);
      expect(
        dbku.catalog!.channels['shortDrama']!.categoryIds,
        ['/vodtype/21.html'],
      );

      // 严禁把擦边分类（红牛 50、金鹰 47）写入预置规则白名单
      final hongniu = sdPlugins.firstWhere(
        (p) => p.ruleId == 'kazumi-plus.short-drama.hongniu',
      );
      final jinying = sdPlugins.firstWhere(
        (p) => p.ruleId == 'kazumi-plus.short-drama.jinying',
      );
      expect(
        hongniu.catalog!.channels['shortDrama']!.categoryIds,
        isNot(contains('50')),
      );
      expect(
        hongniu.catalog!.channels['shortDrama']!.isStandardPort,
        isFalse,
      );
      expect(
        jinying.catalog!.channels['shortDrama']!.categoryIds,
        isNot(contains('47')),
      );
      expect(
        jinying.catalog!.channels['shortDrama']!.isStandardPort,
        isFalse,
      );

      // 短剧预置规则不进入点播四频道（动漫/剧集/电影/体育）
      final mediaCatalog = RuleMediaCatalogService(controller);
      for (final kind in MediaKind.vodValues) {
        expect(
          mediaCatalog.providersFor(kind).any(
            (p) => p.ruleId.startsWith('kazumi-plus.short-drama.'),
          ),
          isFalse,
        );
      }

      // 删除一条预置短剧规则后重启不会自动恢复
      await controller.removePlugin(hongniu);
      final restarted = PluginsController(catalogLoader: () async => []);
      await restarted.init();
      expect(
        restarted.pluginList.any(
          (p) => p.ruleId == 'kazumi-plus.short-drama.hongniu',
        ),
        isFalse,
      );
    });

    test('支持通过 JSON 与 kazumi:// 链接导入极简 XPath 嗅探短剧规则并完成搜索与多线路选集回源', () async {
      final xpathRuleJson = <String, dynamic>{
        'api': '9',
        'type': 'shortDrama',
        'name': '测试XPath短剧网',
        'version': '1.0.0',
        'supportedMediaTypes': ['shortDrama'],
        'useWebview': true,
        'useNativePlayer': true,
        'useLegacyParser': true,
        'adBlocker': true,
        'userAgent': 'CustomShortDramaUA/1.0',
        'baseURL': 'https://drama.example.com',
        'referer': 'https://drama.example.com/play/',
        'searchMode': 'xpath',
        'chapterMode': 'xpath',
        'searchURL': 'https://drama.example.com/search?wd=@keyword',
        'searchList': "//div[@class='drama-card']",
        'searchName': './/h3/a',
        'searchResult': './/h3/a',
        'chapterRoads': "//div[@class='play-road']",
        'chapterRoadName': './/h4',
        'chapterResult': './/ul/li/a',
      };

      // 1. 验证 JSON 导入与 kazumi:// Base64 链接导入均通过校验
      final fromJson = PluginImportParser.parse(jsonEncode(xpathRuleJson));
      expect(fromJson.failures, isEmpty);
      expect(fromJson.plugins, hasLength(1));
      expect(fromJson.plugins.single.supportedMediaTypes, ['shortDrama']);

      final shareLink = jsonToKazumiBase64(jsonEncode(xpathRuleJson));
      final fromLink = PluginImportParser.parse(shareLink);
      expect(fromLink.failures, isEmpty);
      expect(fromLink.plugins, hasLength(1));

      // 2. 验证从模板创建的规则合法
      final template = Plugin.fromShortDramaXPathTemplate()..name = '自建模板';
      expect(() => template.validateCatalog(), returnsNormally);

      // 3. 挂载到 PluginsController + ShortDramaSourceService 执行真实 XPath 解析
      final plugins = PluginsController(
        catalogLoader: () async => [],
        pluginJsonWriter: (_) async {},
      );
      await plugins.updatePlugin(fromJson.plugins.single);

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      final engine = RuleEngine(
        logFailures: false,
        requestExecutor: _FakeRuleExecutor((request, config) async {
          if (request.url.contains('/search?')) {
            return '''
<html><body>
  <div class="drama-card"><h3><a href="/detail/1001.html">闪婚老公大十岁（全集）</a></h3></div>
  <div class="drama-card"><h3><a href="/detail/1002.html">闪婚老公大十岁2</a></h3></div>
  <div class="drama-card"><h3><a href="/detail/9999.html">擦边违规剧</a></h3></div>
</body></html>
''';
          }
          if (request.url == 'https://drama.example.com/detail/1001.html') {
            return '''
<html><body>
  <div class="play-road">
    <h4>高清线路A</h4>
    <ul>
      <li><a href="/vodplay/1001-1-1.html">第1集</a></li>
      <li><a href="/vodplay/1001-1-2.html">第2集</a></li>
    </ul>
  </div>
  <div class="play-road">
    <h4>备用线路B</h4>
    <ul>
      <li><a href="https://cdn.example.com/1001/ep1.m3u8">第1集</a></li>
    </ul>
  </div>
</body></html>
''';
          }
          return '<html><body></body></html>';
        }),
      );

      final service = ShortDramaSourceService(
        repository: repo,
        pluginsController: plugins,
        ruleEngine: engine,
      );
      addTearDown(service.dispose);

      // 聚合搜索页能搜到 XPath 规则结果并过滤擦边条目
      final searchItems = await service.searchDramas('闪婚老公大十岁');
      expect(searchItems.map((e) => e.title), isNot(contains('擦边违规剧')));
      expect(searchItems.map((e) => e.title), contains('闪婚老公大十岁（全集）'));

      // 红果榜单剧目按严格剧名匹配命中 1001（排除第 2 部 1002），并解析出两条线路
      final lines = await service.resolveLines(
        const ShortDramaItem(
          id: 'hg:7709512254240066584',
          title: '闪婚老公大十岁',
        ),
      );
      expect(lines, hasLength(2));

      // 备用线路B 为直链 .m3u8，排在需要网页嗅探的高清线路A 之前
      final directLine = lines.firstWhere((l) => l.roadName == '备用线路B');
      final sniffLine = lines.firstWhere((l) => l.roadName == '高清线路A');
      expect(lines.first.roadName, '备用线路B');
      expect(directLine.requiresWebviewSniff, isFalse);
      expect(sniffLine.requiresWebviewSniff, isTrue);
      expect(sniffLine.isXPathRule, isTrue);
      expect(sniffLine.useLegacyParser, isTrue);
      expect(sniffLine.adBlocker, isTrue);
      expect(sniffLine.userAgent, 'CustomShortDramaUA/1.0');
      expect(sniffLine.referer, 'https://drama.example.com/play/');
      expect(sniffLine.displayName, '测试XPath短剧网 · 高清线路A');
      expect(
        sniffLine.episodes.map((e) => e.url),
        [
          'https://drama.example.com/vodplay/1001-1-1.html',
          'https://drama.example.com/vodplay/1001-1-2.html',
        ],
      );
    });

    test('支持带 catalog.channels.shortDrama 的 XPath 规则拉取「最新全集」目录', () async {
      final xpathCatalogRule = Plugin.fromJson({
        'api': '9',
        'type': 'shortDrama',
        'name': '目录XPath短剧站',
        'version': '1.0.0',
        'ruleId': 'custom.xpath.short-drama',
        'plusSchemaVersion': 1,
        'supportedMediaTypes': ['shortDrama'],
        'useWebview': true,
        'baseURL': 'https://cat.example.com',
        'searchMode': 'xpath',
        'chapterMode': 'xpath',
        'searchURL': 'https://cat.example.com/s?wd=@keyword',
        'searchList': "//li[@class='item']",
        'searchName': './/a',
        'searchResult': './/a',
        'chapterRoads': "//div[@class='road']",
        'chapterResult': './/a',
        'catalog': {
          'channels': {
            'shortDrama': {
              'categoryIds': ['urban', 'ai'],
              'defaultCategoryId': 'urban',
              'categoryGroups': {
                'all': ['urban'],
                'aiComic': ['ai'],
              },
              'categories': {
                'mode': 'xpath',
                'request': {
                  'method': 'GET',
                  'url': 'https://cat.example.com/cats',
                },
                'listPath': '//nav/a',
                'fields': {
                  'id': {'path': '.', 'attribute': 'data-id'},
                  'name': '.',
                },
              },
              'discover': {
                'mode': 'xpath',
                'request': {
                  'method': 'GET',
                  'url': 'https://cat.example.com/list/@categoryId?p=@page',
                },
                'listPath': "//article[@class='card']",
                'fields': {
                  'title': './/h2',
                  'source': {'path': './/a', 'attribute': 'href'},
                  'categoryId': {'path': '.', 'attribute': 'data-cat'},
                  'poster': {'path': './/img', 'attribute': 'src'},
                  'status': './/span',
                },
              },
              'search': {
                'mode': 'xpath',
                'request': {
                  'method': 'GET',
                  'url': 'https://cat.example.com/s?wd=@keyword&p=@page',
                },
                'listPath': "//article[@class='card']",
                'fields': {
                  'title': './/h2',
                  'source': {'path': './/a', 'attribute': 'href'},
                  'categoryId': {'path': '.', 'attribute': 'data-cat'},
                },
              },
              'detail': {
                'mode': 'xpath',
                'request': {'method': 'GET', 'url': '@source'},
                'listPath': '',
                'fields': {
                  'title': '//h1',
                  'source': {'path': '//link', 'attribute': 'href'},
                  'categoryId': {'path': '//body', 'attribute': 'data-cat'},
                },
              },
            },
          },
        },
      });
      expect(() => xpathCatalogRule.validateCatalog(), returnsNormally);

      final plugins = PluginsController(
        catalogLoader: () async => [],
        pluginJsonWriter: (_) async {},
      );
      await plugins.updatePlugin(xpathCatalogRule);

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      final engine = RuleEngine(
        logFailures: false,
        requestExecutor: _FakeRuleExecutor((request, config) async {
          if (request.url.contains('/list/ai')) {
            return '''
<html><body>
  <article class="card" data-cat="ai">
    <a href="/drama/ai-01.html"><img src="/img/1.jpg" /><h2>重生AI漫剧</h2></a>
    <span>全60集</span>
  </article>
  <article class="card" data-cat="blocked">
    <a href="/drama/bad.html"><h2>非白名单剧</h2></a>
  </article>
</body></html>
''';
          }
          return '<html><body></body></html>';
        }),
      );

      final service = ShortDramaSourceService(
        repository: repo,
        pluginsController: plugins,
        ruleEngine: engine,
      );
      addTearDown(service.dispose);

      await service.loadLatestFeed(ShortDramaCategory.aiComic);
      final latest = service.latestItemsFor(ShortDramaCategory.aiComic);
      expect(latest, hasLength(1));
      expect(latest.single.title, '重生AI漫剧');
      expect(latest.single.coverUrl, 'https://cat.example.com/img/1.jpg');
      expect(latest.single.directVodId, 'https://cat.example.com/drama/ai-01.html');
    });

    test('ShortDramaPlaybackSession 对非直链播放页触发 WebView 嗅探并在失败时容灾切源与释放资源', () async {
      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);
      final service = ShortDramaSourceService(
        repository: repo,
        textFetcher: (_) async => jsonEncode({'list': const []}),
      );
      addTearDown(service.dispose);

      final fakeSniffer = _FakeVideoSourceService(
        resolver: (url, useLegacy, offset) async {
          throw const VideoSourceTimeoutException(Duration(seconds: 25));
        },
      );

      final controls = PlayerControlsController(
        shaderAssetService: ShaderAssetService(),
        audioController: AudioController(),
      );
      final session = ShortDramaPlaybackSession(
        args: const ShortDramaPlaybackArgs(
          item: ShortDramaItem(id: 'hg:test1', title: '测试嗅探短剧'),
          lines: [
            ShortDramaResolvedLine(
              sourceId: 'xpath.site',
              sourceName: 'XPath站点',
              roadName: '线路一',
              vodId: '1',
              requiresWebviewSniff: true,
              useLegacyParser: true,
              episodes: [
                ShortDramaEpisode(
                  index: 1,
                  title: '第1集',
                  url: 'https://drama.example.com/vodplay/1-1-1.html',
                ),
              ],
            ),
            ShortDramaResolvedLine(
              sourceId: 'xpath.site',
              sourceName: 'XPath站点',
              roadName: '线路二',
              vodId: '1',
              requiresWebviewSniff: true,
              useLegacyParser: false,
              episodes: [
                ShortDramaEpisode(
                  index: 1,
                  title: '第1集',
                  url: 'https://drama.example.com/vodplay/1-2-1.html',
                ),
              ],
            ),
          ],
        ),
        controls: controls,
        sourceService: service,
        videoSourceService: fakeSniffer,
      );

      await session.start();
      // 等待失败容灾切到同站线路二并完成第二轮嗅探尝试
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(fakeSniffer.calls.length, 2);
      expect(
        fakeSniffer.calls.first.url,
        'https://drama.example.com/vodplay/1-1-1.html',
      );
      expect(fakeSniffer.calls.first.useLegacyParser, isTrue);
      expect(
        fakeSniffer.calls[1].url,
        'https://drama.example.com/vodplay/1-2-1.html',
      );
      expect(fakeSniffer.calls[1].useLegacyParser, isFalse);
      expect(session.failoverBanner?.toSourceName, 'XPath站点 · 线路二');
      expect(session.errorMessage, contains('网页嗅探失败'));

      await session.close();
      expect(fakeSniffer.cancelled, isTrue);
      expect(fakeSniffer.disposed, isTrue);
      controls.dispose();
    });

    testWidgets('ShortDramaSourcesPage 展示统一短剧规则列表及 XPath 嗅探导入入口', (
      tester,
    ) async {
      final plugins = PluginsController(
        catalogLoader: () async => [],
        pluginJsonWriter: (_) async {},
      );
      await tester.runAsync(() async {
        final xpathRule = Plugin.fromShortDramaXPathTemplate()
          ..name = '自定义XPath短剧源'
          ..version = '2.0';
        await plugins.updatePlugin(xpathRule);
      });

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await tester.runAsync(() => repo.init(forceReinit: true));

      final sourceService = ShortDramaSourceService(
        repository: repo,
        pluginsController: plugins,
      );
      addTearDown(sourceService.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: ShortDramaSourcesPage(
            sourceService: sourceService,
            pluginsController: plugins,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('红果短剧规则管理'), findsOneWidget);
      expect(find.text('导入短剧规则'), findsOneWidget);
      expect(find.text('新建 XPath 嗅探规则'), findsOneWidget);
      expect(find.text('自定义XPath短剧源'), findsOneWidget);
      expect(find.textContaining('XPath + 网页嗅探'), findsOneWidget);
    });

    test('内置独播库短剧 XPath 规则能过滤非短剧搜索结果并解析出网页嗅探选集线路', () async {
      final rawJson = File(
        'assets/plugins/dbku-short-drama.json',
      ).readAsStringSync();
      final dbku = Plugin.fromJson(
        Map<String, dynamic>.from(jsonDecode(rawJson) as Map),
      );
      expect(() => dbku.validateCatalog(), returnsNormally);

      final plugins = PluginsController(
        catalogLoader: () async => [],
        pluginJsonWriter: (_) async {},
      );
      await plugins.updatePlugin(dbku);

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      final engine = RuleEngine(
        logFailures: false,
        requestExecutor: _FakeRuleExecutor((request, config) async {
          if (request.url.contains('/vodsearch/')) {
            return '''
<html><body>
  <ul class="item nav-list"><li><a href="/vodtype/21.html">短剧</a></li></ul>
  <ul class="myui-vodlist__media clearfix" id="searchList">
    <li class="clearfix">
      <div class="thumb"><a class="myui-vodlist__thumb" href="/voddetail/151960.html" data-original="https://img.example.com/151960.jpg"><span class="pic-text">更新至15集</span></a></div>
      <div class="detail">
        <h4 class="title"><a class="searchkey" href="/voddetail/151960.html">黑境</a></h4>
        <p><span class="text-muted">分类：</span>短剧</p>
        <p class="hidden-xs">简介内容</p>
      </div>
    </li>
    <li class="clearfix">
      <div class="thumb"><a class="myui-vodlist__thumb" href="/voddetail/199999.html" data-original="https://img.example.com/199999.jpg"><span class="pic-text">HD</span></a></div>
      <div class="detail">
        <h4 class="title"><a class="searchkey" href="/voddetail/199999.html">黑境</a></h4>
        <p><span class="text-muted">分类：</span>电影</p>
      </div>
    </li>
  </ul>
</body></html>
''';
          }
          if (request.url == 'https://dbku.tv/voddetail/151960.html') {
            return '''
<html><body>
  <div id="playlist1"><ul class="myui-content__list">
    <li><a href="/vodplay/151960-1-1.html">第1集</a></li>
    <li><a href="/vodplay/151960-1-2.html">第2集</a></li>
  </ul></div>
</body></html>
''';
          }
          return '<html><body></body></html>';
        }),
      );

      final service = ShortDramaSourceService(
        repository: repo,
        pluginsController: plugins,
        ruleEngine: engine,
      );
      addTearDown(service.dispose);

      final lines = await service.resolveLines(
        const ShortDramaItem(id: 'hg:demo_heijing', title: '黑境'),
      );
      expect(lines, hasLength(1));
      expect(lines.single.sourceId, 'kazumi-plus.short-drama.dbku');
      expect(lines.single.requiresWebviewSniff, isTrue);
      expect(lines.single.isXPathRule, isTrue);
      expect(lines.single.referer, 'https://dbku.tv/');
      expect(lines.single.episodes.map((e) => e.url), [
        'https://dbku.tv/vodplay/151960-1-1.html',
        'https://dbku.tv/vodplay/151960-1-2.html',
      ]);
    });
  });

  group('HGuoX 借鉴优化回归（健康避让 / 预热 / 推荐池 / 偏好 / 结束态）', () {
    test('域名族折叠与标签归一化', () {
      expect(
        shortDramaDomainFamily('https://a.cdn.example.com/v1/list.m3u8'),
        'example.com',
      );
      expect(shortDramaDomainFamily('https://127.0.0.1:8080/a.m3u8'), '127.0.0.1');
      expect(normalizeShortDramaTag('  AI漫剧 '), 'ai漫剧');
    });

    test('搜索历史去重与上限、标签屏蔽暂停恢复、批量取消追剧与清空历史', () async {
      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      for (var i = 1; i <= 18; i++) {
        await repo.addSearchHistory('短剧$i');
      }
      await repo.addSearchHistory('短剧1');
      expect(repo.searchHistory.length, ShortDramaRepository.maxSearchHistoryEntries);
      expect(repo.searchHistory.first, '短剧1');
      await repo.removeSearchHistory('短剧1');
      expect(repo.searchHistory.contains('短剧1'), isFalse);
      await repo.clearSearchHistory();
      expect(repo.searchHistory, isEmpty);

      await repo.blockTag('虐恋');
      await repo.blockTag('  虐恋 ');
      expect(repo.blockedTags, ['虐恋']);
      expect(repo.blockedTagReason(['都市', '虐恋']), '虐恋');
      await repo.setTagFilterPaused(true);
      expect(repo.blockedTagReason(['都市', '虐恋']), isNull);
      await repo.setTagFilterPaused(false);
      expect(repo.blockedTagReason(['虐恋']), '虐恋');
      await repo.unblockTag('虐恋');
      expect(repo.blockedTags, isEmpty);

      const d1 = ShortDramaItem(id: 'hg:1', title: '剧一');
      const d2 = ShortDramaItem(id: 'hg:2', title: '剧二');
      await repo.toggleFavorite(d1);
      await repo.toggleFavorite(d2);
      await repo.removeFavorites(['hg:1']);
      expect(repo.isFavorite('hg:1'), isFalse);
      expect(repo.isFavorite('hg:2'), isTrue);

      await repo.saveWatchProgress(
        item: d2,
        episodeIndex: 3,
        episodeTitle: '第4集',
        positionMs: 12000,
        durationMs: 60000,
      );
      await repo.clearAllProgress();
      expect(repo.recentProgress, isEmpty);
    });

    test('连续失败阈值避让、固定源让位与真实延迟排序', () async {
      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);
      final t0 = DateTime(2026, 12, 19, 10, 0);

      // 偶发 1 次失败不进入来源级冷却，但单集 URL 会进入冷却
      repo.markLineFailed('https://s1.example.com/ep1.m3u8', sourceId: 's1', now: t0);
      expect(repo.sourceFailureStreak('s1'), 1);
      expect(repo.isSourceCoolingDown('s1', now: t0), isFalse);

      // 连续第 2 次失败进入 5 分钟来源级冷却
      repo.markLineFailed('https://s1.example.com/ep2.m3u8', sourceId: 's1', now: t0);
      expect(repo.isSourceCoolingDown('s1', now: t0), isTrue);

      final linePinnedSlow = ShortDramaResolvedLine(
        sourceId: 's1',
        sourceName: '固定源S1',
        vodId: '1',
        episodes: const [
          ShortDramaEpisode(
            index: 1,
            title: '第1集',
            url: 'https://s1.example.com/ep9.m3u8',
          ),
        ],
      );
      final lineFast = ShortDramaResolvedLine(
        sourceId: 's2',
        sourceName: '健康快源S2',
        vodId: '2',
        episodes: const [
          ShortDramaEpisode(
            index: 1,
            title: '第1集',
            url: 'https://s2.example.com/ep1.m3u8',
          ),
        ],
      );
      final lineNormal = ShortDramaResolvedLine(
        sourceId: 's3',
        sourceName: '健康慢源S3',
        vodId: '3',
        episodes: const [
          ShortDramaEpisode(
            index: 1,
            title: '第1集',
            url: 'https://s3.example.com/ep1.m3u8',
          ),
        ],
      );

      repo.markLineSucceeded(
        'https://s2.example.com/ep1.m3u8',
        sourceId: 's2',
        latencyMs: 120,
      );
      repo.markLineSucceeded(
        'https://s3.example.com/ep1.m3u8',
        sourceId: 's3',
        latencyMs: 420,
      );

      // 冷却期内，即使 s1 是固定源也要临时让位给健康源，且 s2(120ms) 排在 s3(420ms) 前
      final sortedCooling = ShortDramaSourceService.sortResolvedLines(
        [linePinnedSlow, lineNormal, lineFast],
        pinnedSourceId: 's1',
        repository: repo,
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(sortedCooling.map((e) => e.sourceId), ['s2', 's3', 's1']);

      // 冷却窗口期满后，s1 自动恢复优先
      final sortedRecovered = ShortDramaSourceService.sortResolvedLines(
        [lineNormal, lineFast, linePinnedSlow],
        pinnedSourceId: 's1',
        repository: repo,
        now: t0.add(const Duration(minutes: 6)),
      );
      expect(sortedRecovered.first.sourceId, 's1');
      expect(
        repo.isSourceCoolingDown(
          's1',
          now: t0.add(const Duration(minutes: 6)),
        ),
        isFalse,
      );
    });

    test('resolveLines 内存缓存命中与 forceRefresh 绕过', () async {
      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);
      var fetchCount = 0;
      final service = ShortDramaSourceService(
        repository: repo,
        textFetcher: (url) async {
          fetchCount++;
          return jsonEncode({
            'list': [
              {
                'vod_id': 88,
                'vod_name': '缓存测试剧',
                'type_id': 38,
                'type_name': '短剧',
                'vod_play_from': 'm3u8',
                'vod_play_url': r'第1集$https://cdn.example.com/88/1.m3u8',
              },
            ],
          });
        },
      );
      addTearDown(service.dispose);

      const item = ShortDramaItem(id: 'hg:cache1', title: '缓存测试剧');
      final first = await service.resolveLines(item);
      final afterFirst = fetchCount;
      expect(first, isNotEmpty);
      expect(afterFirst, greaterThan(0));

      final second = await service.resolveLines(item);
      expect(second, isNotEmpty);
      expect(fetchCount, afterFirst);

      await service.resolveLines(item, forceRefresh: true);
      expect(fetchCount, greaterThan(afterFirst));
    });

    test('ShortDramaEndPool 同标签优先、排除自身/无封面/重复与轮换回绕', () {
      const current = ShortDramaItem(
        id: 'hg:cur',
        title: '闪婚总裁宠上天',
        coverUrl: 'https://img.example.com/cur.jpg',
        tags: ['甜宠', '都市'],
      );
      final pool = ShortDramaEndPool.build(
        current: current,
        candidates: const [
          current,
          ShortDramaItem(id: 'hg:nocover', title: '无封面剧', tags: ['甜宠']),
          ShortDramaItem(
            id: 'hg:other',
            title: '古装探案',
            coverUrl: 'https://img.example.com/other.jpg',
            tags: ['古装'],
            rank: 1,
          ),
          ShortDramaItem(
            id: 'hg:match1',
            title: '先婚后爱',
            coverUrl: 'https://img.example.com/m1.jpg',
            tags: ['甜宠', '都市'],
            rank: 5,
          ),
          ShortDramaItem(
            id: 'hg:match1_dup',
            title: '先婚后爱 AI',
            coverUrl: 'https://img.example.com/m1b.jpg',
            tags: ['甜宠'],
            rank: 2,
          ),
          ShortDramaItem(
            id: 'hg:match2',
            title: '萌宝来袭',
            coverUrl: 'https://img.example.com/m2.jpg',
            tags: ['甜宠'],
            rank: 3,
          ),
          ShortDramaItem(
            id: 'hg:blocked',
            title: '被屏蔽剧',
            coverUrl: 'https://img.example.com/b.jpg',
            tags: ['虐恋'],
          ),
          ShortDramaItem(
            id: 'hg:extra',
            title: '都市逆袭',
            coverUrl: 'https://img.example.com/e.jpg',
            tags: ['都市'],
            rank: 4,
          ),
        ],
        isBlocked: (item) => item.tags.contains('虐恋'),
      );

      expect(pool.items.map((e) => e.id), [
        'hg:match1',
        'hg:match2',
        'hg:extra',
        'hg:other',
      ]);

      final b1 = pool.nextBatch();
      expect(b1.wrapped, isFalse);
      expect(b1.items.map((e) => e.id), ['hg:match1', 'hg:match2', 'hg:extra']);

      final b2 = pool.nextBatch();
      expect(b2.items.length, 3);
      expect(b2.items.first.id, 'hg:other');
      expect(b2.wrapped, isTrue);
    });

    test('ShortDramaEpisodePreheater 遵守片尾窗口、省流/暂停守卫、换剧清账与种子消费', () async {
      var now = DateTime(2026, 12, 19, 12, 0);
      var metered = false;
      final fetchedUrls = <String>[];
      final cancelledTokens = <CancelToken>[];

      final preheater = ShortDramaEpisodePreheater(
        clock: () => now,
        isMetered: () => metered,
        fetcher: (url, {required headers, required cancelToken}) async {
          fetchedUrls.add(url);
          cancelToken.whenCancel.then((_) => cancelledTokens.add(cancelToken));
          return (
            body: '#EXTM3U\n#EXTINF:5.0,\nhttps://cdn.example.com/seg0.ts\n',
            finalUrl: url,
          );
        },
      );
      addTearDown(preheater.dispose);

      // 剩余 > 12s 不触发
      expect(
        preheater.maybeWarm(
          scope: 'd1',
          nextEpisodeUrl: 'https://cdn.example.com/ep2.m3u8',
          headers: const {},
          position: const Duration(seconds: 10),
          duration: const Duration(seconds: 60),
          isPlaying: true,
          isBuffering: false,
        ),
        isFalse,
      );

      // 省流模式不触发
      metered = true;
      expect(
        preheater.maybeWarm(
          scope: 'd1',
          nextEpisodeUrl: 'https://cdn.example.com/ep2.m3u8',
          headers: const {},
          position: const Duration(seconds: 52),
          duration: const Duration(seconds: 60),
          isPlaying: true,
          isBuffering: false,
        ),
        isFalse,
      );

      // 恢复 Wi-Fi 后剩余 8s 触发并产出新鲜种子
      metered = false;
      expect(
        preheater.maybeWarm(
          scope: 'd1',
          nextEpisodeUrl: 'https://cdn.example.com/ep2.m3u8',
          headers: const {},
          position: const Duration(seconds: 52),
          duration: const Duration(seconds: 60),
          isPlaying: true,
          isBuffering: false,
        ),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fetchedUrls, ['https://cdn.example.com/ep2.m3u8']);

      // 同一集不重复热
      expect(
        preheater.maybeWarm(
          scope: 'd1',
          nextEpisodeUrl: 'https://cdn.example.com/ep2.m3u8',
          headers: const {},
          position: const Duration(seconds: 55),
          duration: const Duration(seconds: 60),
          isPlaying: true,
          isBuffering: false,
        ),
        isFalse,
      );

      // 消费新鲜种子
      final seed = preheater.consumeFreshSeed('https://cdn.example.com/ep2.m3u8');
      expect(seed, isNotNull);
      expect(seed!.resolvedCdnGroup, isNotEmpty);

      // 过期种子返回 null
      now = now.add(const Duration(seconds: 20));
      expect(
        preheater.consumeFreshSeed('https://cdn.example.com/ep2.m3u8'),
        isNull,
      );

      // 换剧清账并允许重热
      preheater.maybeWarm(
        scope: 'd2',
        nextEpisodeUrl: 'https://cdn.example.com/ep2.m3u8',
        headers: const {},
        position: const Duration(seconds: 55),
        duration: const Duration(seconds: 60),
        isPlaying: true,
        isBuffering: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fetchedUrls.length, 2);
      expect(preheater.attemptedKeys, ['https://cdn.example.com/ep2.m3u8']);
    });

    test('片尾伪时长守卫与脱敏诊断摘要不含完整链接', () async {
      expect(
        ShortDramaPlaybackSession.isValidCompletion(
          duration: const Duration(milliseconds: 500),
          position: const Duration(milliseconds: 200),
        ),
        isFalse,
      );
      expect(
        ShortDramaPlaybackSession.isValidCompletion(
          duration: const Duration(seconds: 60),
          position: const Duration(seconds: 60),
        ),
        isTrue,
      );

      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);
      final service = ShortDramaSourceService(repository: repo);
      addTearDown(service.dispose);
      final controls = PlayerControlsController(
        shaderAssetService: ShaderAssetService(),
        audioController: AudioController(),
      );
      final session = ShortDramaPlaybackSession(
        args: const ShortDramaPlaybackArgs(
          item: ShortDramaItem(id: 'hg:diag1', title: '诊断测试剧'),
          lines: [
            ShortDramaResolvedLine(
              sourceId: 's1',
              sourceName: '测试源',
              vodId: '1',
              episodes: [
                ShortDramaEpisode(
                  index: 1,
                  title: '第1集',
                  url: 'https://secret.cdn.example.com/path/ep1.m3u8?token=abc123',
                ),
              ],
            ),
          ],
        ),
        controls: controls,
        sourceService: service,
      );
      final summary = session.buildDiagnosticSummary();
      expect(summary, contains('诊断测试剧'));
      expect(summary, contains('example.com'));
      expect(summary, isNot(contains('token=abc123')));
      expect(summary, isNot(contains('/path/ep1.m3u8')));
      await session.close();
      controls.dispose();
    });

    test('HongguoCatalogService 提取真实热搜词并支持静默刷新失败保留旧数据', () async {
      var shouldFail = false;
      final repo = ShortDramaRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);
      final catalog = HongguoCatalogService(
        repository: repo,
        textFetcher: (_) async {
          if (shouldFail) throw const SocketException('offline');
          return jsonEncode({
            'code': 0,
            'data': {
              'has_more': false,
              'cell_view': {
                'cell_data': [
                  {
                    'video_data': [
                      {
                        'series_id': '1',
                        'title': '灵葫仙缘：凡夫问道',
                        'recommend_info': '{"rank": 1}',
                      },
                    ],
                  },
                ],
              },
            },
          });
        },
      );
      addTearDown(catalog.dispose);

      await catalog.refreshBoard(HongguoBoard.hotSearch);
      expect(catalog.hotSearchKeywords, ['灵葫仙缘']);
      shouldFail = true;
      await catalog.refreshBoard(HongguoBoard.hotSearch, silent: true);
      expect(catalog.hotSearchKeywords, ['灵葫仙缘']);
      expect(catalog.errorFor(HongguoBoard.hotSearch), isNull);
    });

    testWidgets('ShortDramaDetailPage 自动定位续播分段并展示真实延迟与冷却状态', (
      tester,
    ) async {
      final repo = await tester.runAsync(() async {
        final r = ShortDramaRepository(
          sourcesBox: sourcesBox,
          stateBox: stateBox,
        );
        await r.init(forceReinit: true);
        const drama = ShortDramaItem(
          id: 'hg:detail_test',
          title: '分段测试剧',
          coverUrl: '',
          tags: ['甜宠'],
        );
        await r.saveWatchProgress(
          item: drama,
          episodeIndex: 64,
          episodeTitle: '第65集',
          positionMs: 30000,
          durationMs: 60000,
          preferredSourceId: 's_fast',
        );
        return r;
      });
      const drama = ShortDramaItem(
        id: 'hg:detail_test',
        title: '分段测试剧',
        coverUrl: '',
        tags: ['甜宠'],
      );
      repo!.markLineSucceeded(
        'https://fast.example.com/1.m3u8',
        sourceId: 's_fast',
        latencyMs: 142,
      );
      repo.markLineFailed('https://cool.example.com/1.m3u8', sourceId: 's_cool');
      repo.markLineFailed('https://cool.example.com/2.m3u8', sourceId: 's_cool');

      final service = ShortDramaSourceService(
        repository: repo,
        textFetcher: (url) async {
          if (url.contains('fast') || url.contains('mdzyapi')) {
            return jsonEncode({
              'list': [
                {
                  'vod_id': 10,
                  'vod_name': '分段测试剧',
                  'type_id': 38,
                  'type_name': '短剧',
                  'vod_play_from': 'm3u8',
                  'vod_play_url': [
                    for (var i = 1; i <= 70; i++)
                      '第$i集\$https://fast.example.com/$i.m3u8',
                  ].join('#'),
                },
              ],
            });
          }
          return jsonEncode({'list': const []});
        },
      );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: ShortDramaDetailPage(
            item: drama,
            sourceService: service,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 自动跳转到第 65 集所在分段（61–90 / 61–70）
      expect(find.text('第65集'), findsOneWidget);
      expect(find.textContaining('继续 · 第65集 (50%)'), findsOneWidget);
      expect(find.text('刷新线路'), findsOneWidget);
    });

    testWidgets('ShortDramaSearchPage 展示红果热搜词与本机搜索历史', (tester) async {
      final repo = (await tester.runAsync(() async {
        final r = ShortDramaRepository(
          sourcesBox: sourcesBox,
          stateBox: stateBox,
        );
        await r.init(forceReinit: true);
        await r.addSearchHistory('重生之逆袭');
        return r;
      }))!;
      final catalog = HongguoCatalogService(
        repository: repo,
        textFetcher: (_) async => jsonEncode({
          'code': 0,
          'data': {
            'has_more': false,
            'cell_view': {
              'cell_data': [
                {
                  'video_data': [
                    {
                      'series_id': '1',
                      'title': '热搜测试剧：番外',
                      'recommend_info': '{"rank": 1}',
                    },
                  ],
                },
              ],
            },
          },
        }),
      );
      addTearDown(catalog.dispose);
      await tester.runAsync(
        () => catalog.refreshBoard(HongguoBoard.hotSearch),
      );
      final service = ShortDramaSourceService(repository: repo);
      addTearDown(service.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: ShortDramaSearchPage(
            sourceService: service,
            catalogService: catalog,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('红果热搜：'), findsOneWidget);
      expect(find.text('热搜测试剧'), findsOneWidget);
      expect(find.text('最近搜索'), findsOneWidget);
      expect(find.text('重生之逆袭'), findsOneWidget);
    });

    testWidgets('ShortDramaEndCard 与 ShortDramaUpcomingBanner 交互正常', (
      tester,
    ) async {
      var replayed = false;
      var refreshed = false;
      var closed = false;
      var playNow = false;
      var cancelled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: Scaffold(
            body: Stack(
              children: [
                ShortDramaEndCard(
                  title: '完结测试剧',
                  totalEpisodes: 80,
                  recommendations: const [
                    ShortDramaItem(id: 'hg:r1', title: '推荐剧一', episodeCount: 60),
                    ShortDramaItem(id: 'hg:r2', title: '推荐剧二', episodeCount: 70),
                  ],
                  canRefresh: true,
                  onRefreshBatch: () => refreshed = true,
                  onSelectRecommendation: (_) {},
                  onReplayFirst: () => replayed = true,
                  onClose: () => closed = true,
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: ShortDramaUpcomingBanner(
                    upcoming: const ShortDramaUpcomingNext(
                      episodeIndex: 1,
                      episodeTitle: '第2集',
                      remainingSeconds: 3,
                    ),
                    onPlayNow: () => playNow = true,
                    onCancel: () => cancelled = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('本剧已看完'), findsOneWidget);
      expect(find.text('推荐剧一'), findsOneWidget);
      await tester.tap(find.text('换一批'));
      await tester.tap(find.text('重新看第 1 集'));
      await tester.tap(find.text('返回继续看'));
      await tester.tap(find.text('立即播放'));
      await tester.tap(find.text('取消'));
      expect(refreshed, isTrue);
      expect(replayed, isTrue);
      expect(closed, isTrue);
      expect(playNow, isTrue);
      expect(cancelled, isTrue);
    });

    testWidgets('ShortDramaBrowsePage 渲染继续追剧条与 TOP 3 领奖台', (tester) async {
      final repo = (await tester.runAsync(() async {
        final r = ShortDramaRepository(
          sourcesBox: sourcesBox,
          stateBox: stateBox,
        );
        await r.init(forceReinit: true);
        await r.saveWatchProgress(
          item: const ShortDramaItem(id: 'hg:hist1', title: '继续观看测试剧'),
          episodeIndex: 5,
          episodeTitle: '第6集',
          positionMs: 20000,
          durationMs: 60000,
        );
        return r;
      }))!;
      final catalog = HongguoCatalogService(
        repository: repo,
        textFetcher: (_) async => jsonEncode({
          'code': 0,
          'data': {
            'has_more': false,
            'cell_view': {
              'cell_data': [
                {
                  'video_data': [
                    for (var i = 1; i <= 5; i++)
                      {
                        'series_id': '$i',
                        'title': '热榜剧$i',
                        'rec_text': '${100 - i}万推荐',
                        'recommend_info': '{"rank": $i}',
                      },
                  ],
                },
              ],
            },
          },
        }),
      );
      addTearDown(catalog.dispose);
      await tester.runAsync(
        () => catalog.refreshBoard(HongguoBoard.hotPlay),
      );
      final service = ShortDramaSourceService(
        repository: repo,
        textFetcher: (_) async => jsonEncode({'list': const []}),
      );
      addTearDown(service.dispose);
      await tester.runAsync(
        () => service.loadLatestFeed(ShortDramaCategory.all),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: Scaffold(
            body: ShortDramaBrowsePage(
              catalogService: catalog,
              sourceService: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('继续追剧'), findsOneWidget);
      expect(find.text('继续观看测试剧'), findsOneWidget);
      expect(find.text('TOP 1'), findsOneWidget);
      expect(find.text('TOP 2'), findsOneWidget);
      expect(find.text('TOP 3'), findsOneWidget);
      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(find.text('热榜剧4'), findsOneWidget);
    });
  });
}
