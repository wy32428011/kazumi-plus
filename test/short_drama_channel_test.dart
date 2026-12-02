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
import 'package:kazumi/pages/short_drama/short_drama_browse_page.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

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
      final hongniu = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.hongniu',
      );
      final jinying = repo.sources.firstWhere(
        (s) => s.id == 'kazumi-plus.short-drama.jinying',
      );
      // 严禁包含擦边短剧 ID（红牛 50、金鹰 47）
      expect(hongniu.allAllowedCategoryIds, isNot(contains(50)));
      expect(jinying.allAllowedCategoryIds, isNot(contains(47)));

      await repo.setSourceEnabled('kazumi-plus.short-drama.iqiyi', false);
      await repo.removeSource('kazumi-plus.short-drama.zy360');

      const drama = ShortDramaItem(
        id: 'hg:7709512254240066584',
        title: '闪婚老公大十岁',
        episodeCount: 90,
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
}
