import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/pages/download/download_target.dart';
import 'package:kazumi/pages/media/media_home_page.dart';
import 'package:kazumi/pages/sports_live/sports_live_browse_page.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/sports_live/sports_live_catalog.dart';
import 'package:kazumi/services/sports_live/sports_live_repository.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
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
    tempDir = await Directory.systemTemp.createTemp('kazumi_sports_live_test_');
    prevPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(tempDir.path);
    prevCacheManager = CachedNetworkImageProvider.defaultCacheManager;
    CachedNetworkImageProvider.defaultCacheManager =
        _NoTimerImageCacheManager();
    Hive.init(tempDir.path);
    sourcesBox = await Hive.openBox<String>(
      'plus_sports_live_sources_test',
      bytes: Uint8List(0),
    );
    stateBox = await Hive.openBox<String>(
      'plus_sports_live_state_test',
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

  group('MediaKind.sportsLive 边界隔离', () {
    test('赛事直播为独立顶层频道，且不进入点播与离线下载支持集合', () {
      expect(MediaKind.values, contains(MediaKind.sportsLive));
      expect(MediaKind.sportsLive.label, '赛事直播');
      expect(MediaKind.sports.label, '体育纪录');
      expect(MediaKind.sportsLive.isSportsLive, isTrue);
      expect(MediaKind.sportsLive.isLive, isFalse);
      expect(MediaKind.vodValues, isNot(contains(MediaKind.sportsLive)));
      expect(MediaKind.vodNames, isNot(contains('sportsLive')));
      expect(DownloadTarget.supportsSource(MediaKind.sportsLive), isFalse);
      expect(DownloadTarget.supportsSource(MediaKind.sports), isFalse);
      expect(MediaKind.parse('sportsLive'), MediaKind.sportsLive);
    });
  });

  group('SportsLiveRepository 独立存储与增量预置', () {
    test('首次增量安装 8 份预置源（5 启用 + 3 可选默认关闭），尊重停用与删除不自动恢复', () async {
      final repo = SportsLiveRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await repo.init(forceReinit: true);

      expect(repo.subscriptions, hasLength(8));
      expect(repo.subscriptions.where((s) => s.enabled), hasLength(5));
      for (final optionalId in [
        'kazumi-plus.sports-live.vbskycn',
        'kazumi-plus.sports-live.doms9-events',
        'kazumi-plus.sports-live.iptv-org',
      ]) {
        expect(
          repo.subscriptions.firstWhere((s) => s.id == optionalId).enabled,
          isFalse,
        );
      }

      await repo.setSubscriptionEnabled(
        'kazumi-plus.sports-live.bestfan',
        false,
      );
      await repo.removeSubscription('kazumi-plus.sports-live.vbskycn');
      await repo.toggleFavorite('sl-cctv5');
      await repo.recordRecent('sl-fyzq');
      await repo.setPinnedLineUrl('sl-cctv5', 'https://fast.example/c5.m3u8');

      final reloaded = SportsLiveRepository(
        sourcesBox: sourcesBox,
        stateBox: stateBox,
      );
      await reloaded.init(forceReinit: true);
      expect(
        reloaded.subscriptions
            .firstWhere((s) => s.id == 'kazumi-plus.sports-live.bestfan')
            .enabled,
        isFalse,
      );
      expect(
        reloaded.subscriptions.any(
          (s) => s.id == 'kazumi-plus.sports-live.vbskycn',
        ),
        isFalse,
      );
      expect(reloaded.isFavorite('sl-cctv5'), isTrue);
      expect(reloaded.recentChannelIds, ['sl-fyzq']);
      expect(reloaded.pinnedLineUrl('sl-cctv5'), 'https://fast.example/c5.m3u8');
    });
  });

  group('SportsLiveCatalog 全品类聚合与智能匹配', () {
    test('过滤非体育台/坏链/DRM/RTSP，合并单场多路并按固定与国内快速线优先排序', () {
      const domsEventsSub = LiveSubscription(
        id: 'kazumi-plus.sports-live.doms9-events',
        name: '全球单场赛事流',
        url: 'https://example.invalid/events.m3u8',
        isPreset: true,
        priority: 5,
      );
      const ccshSub = LiveSubscription(
        id: 'kazumi-plus.sports-live.ccsh',
        name: '国内体育台',
        url: 'https://example.invalid/ccsh.m3u',
        isPreset: true,
        priority: 3,
      );
      const customSub = LiveSubscription(
        id: 'sl.custom.1',
        name: '自选源',
        url: '',
        isPreset: false,
        isLocalFile: true,
        priority: 10,
      );

      final eventsPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1 group-title="Live Events",[NBA] Atlanta Hawks vs. Miami Heat 1 (SPRTSPASS)
https://live.kinescopecdn.net/s-1.m3u8
#EXTINF:-1 group-title="Live Events",[NBA] Atlanta Hawks vs. Miami Heat 2 (SPRTSPASS)
https://live.kinescopecdn.net/s-2.m3u8
#EXTINF:-1 group-title="Live Events",[Premier League] Arsenal vs. Chelsea 1 (SPRTSPASS)
https://live.kinescopecdn.net/s-3.m3u8
#EXTINF:-1 group-title="Live Events",[NBA] Dead Stream (SPRTSBITE)
https://sportsbite.org/selfhost/cdn/dead.m3u8
#EXTINF:-1 group-title="Other",Bad Dash
https://cdn.example/cenc.mpd
''');

      final ccshPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1,CCTV-1 综合
https://example.com/cctv1.m3u8
#EXTINF:-1,风云足球
http://107.150.60.122/live/fyzq.m3u8
#EXTINF:-1,CCTV风云足球
http://120.76.248.139/live/bfgd/4200000225.m3u8
#EXTINF:-1,风云足球
http://live.xmcdn.com/live/805/64.m3u8
#EXTINF:-1,高尔夫网球
rtsp://115.153.245.70/live.smil
#EXTINF:-1,ESPN
http://85.237.89.160:9590/usa-s/ESPN-HD/index.m3u8
''');

      final customPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1,私人 IPv6 体育专线
http://[2409:8087::1]/live/sport.m3u8
''');

      final aggregated = SportsLiveCatalog.aggregate(
        sources: [
          (subscription: domsEventsSub, playlist: eventsPlaylist),
          (subscription: ccshSub, playlist: ccshPlaylist),
          (subscription: customSub, playlist: customPlaylist),
        ],
        isCoolingDown: (_) => false,
        latencyProvider: (_) => null,
        throughputProvider: (_) => null,
        pinnedLineProvider: (_) => null,
      );

      // 非体育台 CCTV-1、cenc.mpd、喜马拉雅音频与 rtsp 应全部被过滤
      expect(aggregated.any((e) => e.channel.name.contains('CCTV-1')), isFalse);
      expect(aggregated.any((e) => e.channel.name.contains('Bad Dash')), isFalse);
      expect(
        aggregated.any((e) => e.channel.name.contains('高尔夫网球')),
        isFalse,
      );

      // Hawks vs Heat 两路应合并为单张单场赛事流条目
      final nbaEv = aggregated.firstWhere(
        (e) => e.channel.name.contains('Atlanta Hawks vs. Miami Heat'),
      );
      expect(nbaEv.isEventStream, isTrue);
      expect(nbaEv.category, SportCategory.basketball);
      expect(nbaEv.channel.lines, hasLength(2));

      final eplEv = aggregated.firstWhere(
        (e) => e.channel.name.contains('Arsenal vs. Chelsea'),
      );
      expect(eplEv.category, SportCategory.football);

      // 风云足球应剔除喜马拉雅，并将国内 /live/bfgd/ 快速线排第一
      final fyzq = aggregated.firstWhere((e) => e.channel.id == 'sl-fyzq');
      expect(fyzq.channel.lines, hasLength(2));
      expect(fyzq.channel.lines.first.url, contains('/live/bfgd/'));

      // 自定义订阅中的 IPv6 频道应完整保留（名称经去噪规范化，保留 IPv6 线路）
      expect(
        aggregated.any(
          (e) =>
              e.channel.name.contains('私人') &&
              e.channel.lines.any(
                (l) => l.isIpv6 && l.url.contains('2409:8087::1'),
              ),
        ),
        isTrue,
      );

      // 赛程匹配：NBA 热火 vs 老鹰 应优先命中该单场流并带出 ESPN 等篮球台
      const match = SportsMatchItem(
        id: 'espn:nba:1',
        sport: SportCategory.basketball,
        leagueId: 'basketball/nba',
        leagueName: 'NBA 常规赛',
        homeTeam: 'Miami Heat',
        awayTeam: 'Atlanta Hawks',
        status: SportsMatchStatus.live,
      );
      final matched = SportsLiveCatalog.matchChannelsForEvent(
        match,
        aggregated,
      );
      expect(matched.first.channel.id, nbaEv.channel.id);
      expect(matched.any((e) => e.channel.id == 'sl-espn'), isTrue);
      // 屏蔽列表中的失效单场域名（sportsbite.org）不得进入聚合结果
      expect(
        aggregated.any((e) => e.channel.name.contains('Dead Stream')),
        isFalse,
      );
    });

    test('隔离 doms9-tv 重复混入的单场流并过滤伪 200 地区限制与 TLS 坏域', () {
      const domsTvSub = LiveSubscription(
        id: 'kazumi-plus.sports-live.doms9-tv',
        name: '国际一线体育频道 (doms9)',
        url: 'https://example.invalid/TV.m3u8',
        isPreset: true,
        priority: 6,
      );
      const ccshSub = LiveSubscription(
        id: 'kazumi-plus.sports-live.ccsh',
        name: '国内体育台',
        url: 'https://example.invalid/ccsh.m3u',
        isPreset: true,
        priority: 3,
      );

      final tvPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1 group-title="Live Events",[NBA] Leaked Event 1 (FAWA)
https://live.kinescopecdn.net/leaked.m3u8
#EXTINF:-1 group-title="Sports",ESPN
http://85.237.89.160:9590/usa-s/ESPN-HD/index.m3u8
''');
      final ccshPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1,CCTV-5
http://69.30.245.50/live/cctv5.m3u8
#EXTINF:-1,CCTV-5
http://120.40.39.246:352/newlive/live/hls/5/live.m3u8
#EXTINF:-1,纬来体育
https://epg.pw/stream/dead.m3u8
#EXTINF:-1,纬来体育
http://valid.example.com/vlty.m3u8
''');

      final aggregated = SportsLiveCatalog.aggregate(
        sources: [
          (subscription: domsTvSub, playlist: tvPlaylist),
          (subscription: ccshSub, playlist: ccshPlaylist),
        ],
        isCoolingDown: (_) => false,
        latencyProvider: (_) => null,
        throughputProvider: (_) => null,
        pinnedLineProvider: (_) => null,
      );

      expect(aggregated.any((e) => e.isEventStream), isFalse);
      expect(aggregated.any((e) => e.channel.id == 'sl-espn'), isTrue);

      final cctv5 = aggregated.firstWhere((e) => e.channel.id == 'sl-cctv5');
      expect(cctv5.channel.lines, hasLength(1));
      expect(cctv5.channel.lines.single.url, contains('120.40.39.246'));

      final vlty = aggregated.firstWhere((e) => e.channel.id == 'sl-vlty');
      expect(vlty.channel.lines, hasLength(1));
      expect(vlty.channel.lines.single.url, contains('valid.example.com'));
    });
  });

  group('SportsLiveScheduleService 赛程解析与排序', () {
    test('正确解析 ESPN Scoreboard 与央视 CNTV 节目单并按直播中优先排序', () {
      final espnRaw = jsonEncode({
        'events': [
          {
            'id': '401',
            'date': '2026-12-02T12:00Z',
            'competitions': [
              {
                'status': {
                  'type': {'state': 'pre', 'shortDetail': '今晚 20:00'},
                },
                'competitors': [
                  {
                    'homeAway': 'home',
                    'score': '0',
                    'team': {'shortDisplayName': 'Lakers'},
                  },
                  {
                    'homeAway': 'away',
                    'score': '0',
                    'team': {'shortDisplayName': 'Celtics'},
                  },
                ],
              },
            ],
          },
          {
            'id': '402',
            'date': '2026-12-02T02:00Z',
            'competitions': [
              {
                'status': {
                  'type': {'state': 'in', 'shortDetail': 'Q3 04:12'},
                },
                'competitors': [
                  {
                    'homeAway': 'home',
                    'score': '88',
                    'team': {'shortDisplayName': 'Heat'},
                  },
                  {
                    'homeAway': 'away',
                    'score': '85',
                    'team': {'shortDisplayName': 'Hawks'},
                  },
                ],
              },
            ],
          },
        ],
      });

      final now = DateTime.fromMillisecondsSinceEpoch(1796173200 * 1000);
      final cntvRaw = jsonEncode({
        'data': {
          'cctv5': {
            'list': [
              {
                't': '体坛快讯',
                'st': 1796173000,
                'et': 1796175000,
                'showTime': '12:00',
              },
              {
                't': '2026-27赛季英超联赛-第14轮',
                'st': 1796173000,
                'et': 1796176000,
                'showTime': '12:00',
              },
            ],
          },
        },
      });

      final espnItems = SportsLiveScheduleService.parseEspnScoreboardJson(
        espnRaw,
        leagueSlug: 'basketball/nba',
        leagueNameZh: 'NBA 常规赛',
        sport: SportCategory.basketball,
      );
      final cntvItems = SportsLiveScheduleService.parseCntvScheduleJson(
        cntvRaw,
        channelCode: 'cctv5',
        channelId: 'sl-cctv5',
        channelName: 'CCTV-5 体育',
        now: now,
      );

      expect(espnItems, hasLength(2));
      expect(cntvItems, hasLength(1));
      expect(cntvItems.single.sport, SportCategory.football);

      final sorted = SportsLiveScheduleService.sortMatches([
        ...espnItems,
        ...cntvItems,
      ]);
      // 直播中的央视英超应置顶，其次是直播中的 NBA Heat vs Hawks，最后是未开赛 Celtics vs Lakers
      expect(sorted.first.status, SportsMatchStatus.live);
      expect(sorted.first.sourceTag, 'cntv');
      expect(sorted[1].status, SportsMatchStatus.live);
      expect(sorted.last.status, SportsMatchStatus.upcoming);
    });
  });

  group('Widget 回归测试', () {
    testWidgets('MediaChannelBar 在 360px 手机与 1280px 桌面渲染全 8 频道无溢出', (
      tester,
    ) async {
      for (final width in [360.0, 1280.0]) {
        var selected = MediaKind.anime;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: Brightness.dark,
              extensions: const [KazumiThemeTokens.dark],
            ),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: width,
                  child: StatefulBuilder(
                    builder: (context, setState) => MediaChannelBar(
                      selected: selected,
                      onSelected: (k) => setState(() => selected = k),
                      onSearch: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final kind in MediaKind.values) {
          expect(find.text(kind.label), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('SportsLiveBrowsePage 展示赛程、单场流与体育台并支持分类切换', (tester) async {
      late SportsLiveSourceService sourceService;
      late SportsLiveScheduleService scheduleService;

      await tester.runAsync(() async {
        final repo = SportsLiveRepository(
          sourcesBox: sourcesBox,
          stateBox: stateBox,
        );
        await repo.init(forceReinit: true);
        for (final s in repo.subscriptions.toList()) {
          await repo.removeSubscription(s.id);
        }
        sourceService = SportsLiveSourceService(
          repository: repo,
          textFetcher: (_) async => '',
        );
        await sourceService.importLocalPlaylist(
          name: '测试体育源',
          format: LivePlaylistFormat.m3u,
          content: '''
#EXTM3U
#EXTINF:-1 group-title="Live Events",[NBA] Celtics vs. Knicks 1
https://example.com/nba1.m3u8
#EXTINF:-1 group-title="Live Events",[LaLiga] Real Madrid vs. Barcelona 1
https://example.com/laliga1.m3u8
''',
        );
        sourceService.loadFromCache();

        scheduleService = SportsLiveScheduleService(
          repository: repo,
          textFetcher: (url) async {
            if (url.contains('nba/scoreboard')) {
              return jsonEncode({
                'events': [
                  {
                    'id': '99',
                    'date': '2026-12-02T03:00Z',
                    'competitions': [
                      {
                        'status': {
                          'type': {'state': 'in', 'shortDetail': 'Q2 05:00'},
                        },
                        'competitors': [
                          {
                            'homeAway': 'home',
                            'score': '52',
                            'team': {'shortDisplayName': 'Knicks'},
                          },
                          {
                            'homeAway': 'away',
                            'score': '50',
                            'team': {'shortDisplayName': 'Celtics'},
                          },
                        ],
                      },
                    ],
                  },
                ],
              });
            }
            return '{"events":[]}';
          },
        );
        await scheduleService.refreshAll();
      });
      addTearDown(() {
        sourceService.dispose();
        scheduleService.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: Scaffold(
            body: SportsLiveBrowsePage(
              sourceService: sourceService,
              scheduleService: scheduleService,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Celtics 50 : 52 Knicks'), findsOneWidget);
      expect(
        find.textContaining('[LaLiga] Real Madrid vs. Barcelona'),
        findsOneWidget,
      );

      // 切换至「篮球」分类，西甲事件流应被隐藏
      await tester.tap(find.widgetWithText(ChoiceChip, '篮球'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Celtics 50 : 52 Knicks'), findsOneWidget);
      expect(
        find.textContaining('[LaLiga] Real Madrid vs. Barcelona'),
        findsNothing,
      );
    });
  });
}
