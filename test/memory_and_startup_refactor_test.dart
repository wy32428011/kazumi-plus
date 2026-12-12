import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/bbcode/bbcode_elements.dart';
import 'package:kazumi/bbcode/bbcode_parser.dart';
import 'package:kazumi/bbcode/bbcode_widget.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/f1/f1_schedule_service.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/memory/app_memory_governor.dart';
import 'package:kazumi/services/player/low_memory_mode.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/storage/disk_payload_cache.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/services/video_source/webview_video_source_service.dart';
import 'package:kazumi/webview/video/video_webview_controller.dart';

class _FakeVideoWebviewController extends VideoWebviewController<Object> {
  _FakeVideoWebviewController({
    this.failInit = false,
    this.disposeDelay = Duration.zero,
  });

  static const Duration _autoResolveDelay = Duration(milliseconds: 10);

  final bool failInit;
  final Duration disposeDelay;

  bool initialized = false;
  bool disposed = false;
  int unloadCount = 0;

  @override
  Future<void> init() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (failInit) {
      throw StateError('mock webview init failed');
    }
    initialized = true;
  }

  @override
  Future<void> loadUrl(
    String url,
    bool useLegacyParser, {
    int offset = 0,
  }) async {
    if (!initialized || disposed) {
      throw StateError('webview not ready');
    }
    this.offset = offset;
    unawaited(
      Future<void>.delayed(_autoResolveDelay, () {
        if (!disposed) {
          notifyVideoSourceResolved(
            'https://cdn.example.com/resolved.m3u8?from=${Uri.encodeComponent(url)}',
            format: VideoSourceFormat.hls,
          );
        }
      }),
    );
  }

  @override
  Future<void> unloadPage() async {
    unloadCount++;
  }

  @override
  Future<void> dispose() async {
    if (disposeDelay > Duration.zero) {
      await Future<void>.delayed(disposeDelay);
    }
    disposed = true;
    disposeEventControllers();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DiskPayloadCache 零常驻内存按需磁盘缓存与极端边界', () {
    late Directory tempDir;
    late Box<String> box;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kazumi_disk_payload_');
      Hive.init(tempDir.path);
      box = await Hive.openBox<String>('payload_test_box');
    });

    tearDown(() async {
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('大文本写入独立磁盘文件且 Hive Box 内仅保留 1 字节引用标记', () async {
      final cache = DiskPayloadCache.forBox(box, namespace: 'unit_test');
      expect(cache.isDiskBacked, isTrue);

      final largePayload =
          '#EXTM3U\n${'#EXTINF:-1,CCTV-1\nhttp://a/1.m3u8\n' * 500}';
      await cache.write('cache:sub1', largePayload);

      // Box 中不应保留原始百万字节字符串，仅保留 1 字节引用标记
      expect(box.containsKey('cache:sub1'), isFalse);
      expect(box.get('__disk_ref__:cache:sub1'), '1');
      expect(cache.readSync('cache:sub1'), largePayload);

      // clear() 后引用失效，保持与测试和重置语义一致
      await box.clear();
      expect(cache.readSync('cache:sub1'), isNull);
    });

    test('老版本内联大字符串自动无损迁移至磁盘并清理过期前缀', () async {
      await box.put('epg_cache:20261211', '{"old":true}');
      await box.put('epg_cache:20261212', '{"yesterday":true}');
      await box.put('favorites_v1', '["cctv-1"]');

      final cache = DiskPayloadCache.forBox(box, namespace: 'migration_test');
      final migrated = await cache.evacuateLegacyPayloads(
        prefixes: ['epg_cache:'],
      );

      expect(migrated, 2);
      expect(box.containsKey('epg_cache:20261211'), isFalse);
      expect(box.containsKey('epg_cache:20261212'), isFalse);
      expect(box.get('favorites_v1'), '["cctv-1"]');
      expect(cache.readSync('epg_cache:20261212'), '{"yesterday":true}');

      await cache.deleteByPrefix(
        'epg_cache:',
        keepKeys: {'epg_cache:20261212'},
      );
      expect(cache.readSync('epg_cache:20261211'), isNull);
      expect(cache.readSync('epg_cache:20261212'), '{"yesterday":true}');
    });

    test('跨平台非法命名空间清洗、空字符串载荷与数 MB 大载荷无损读写', () async {
      expect(DiskPayloadCache.sanitizeNamespace('  a:b*c?d"e<f>g|h/i\\j  '),
          'a_b_c_d_e_f_g_h_i_j');
      expect(DiskPayloadCache.sanitizeNamespace('CON'), 'ns_CON');
      expect(DiskPayloadCache.sanitizeNamespace('...'), 'default');

      final cache = DiskPayloadCache.forBox(
        box,
        namespace: 'win:illegal*ns?<>|/\\',
      );
      await cache.write('empty_key', '');
      expect(cache.readSync('empty_key'), '');
      expect(cache.readSync('missing_key'), isNull);

      // 约 2.4 MiB 多字节中文 + Emoji 载荷
      final chunk = '测试4K直播源🎬CCTV-5+体育赛事_line_payload\n' * 1000;
      final huge = chunk * 40;
      await cache.write('huge_key', huge);
      expect(cache.readSync('huge_key'), huge);
    });

    test('崩溃残留 .tmp 文件自动清扫、同键高并发写删竞态与 deleteByPrefix 隔离安全', () async {
      final cache = DiskPayloadCache.forBox(box, namespace: 'race_and_tmp');
      final dir = cache.cacheDirectory!;
      await dir.create(recursive: true);

      // 模拟上次断电残留的损坏 .tmp 文件
      final orphanTmp1 = File('${dir.path}${Platform.pathSeparator}corrupt1.tmp');
      final orphanTmp2 = File('${dir.path}${Platform.pathSeparator}corrupt2.1.tmp');
      await orphanTmp1.writeAsString('partial_corrupted');
      await orphanTmp2.writeAsString('partial_corrupted_2');
      expect(await orphanTmp1.exists(), isTrue);

      // 首次写入自动清扫残留 .tmp
      await cache.write('alpha:1', 'v_alpha');
      expect(await orphanTmp1.exists(), isFalse);
      expect(await orphanTmp2.exists(), isFalse);

      // 同键 20 路并发写入 + 末尾删除，不应因 .tmp 抢占降级或让已删键复活
      final writes = <Future<void>>[
        for (var i = 0; i < 20; i++) cache.write('hot_key', 'payload_$i'),
      ];
      await Future.wait(writes);
      expect(cache.readSync('hot_key'), 'payload_19');
      expect(box.containsKey('hot_key'), isFalse);

      final raceWrite = cache.write('ephemeral_key', 'should_be_deleted');
      final raceDelete = cache.delete('ephemeral_key');
      await Future.wait([raceWrite, raceDelete]);
      expect(cache.readSync('ephemeral_key'), isNull);

      // 验证 deleteByPrefix 传入空前缀或 '_' 时绝不误删业务键与其他前缀的 '__disk_ref__:'
      await box.put('favorites_v1', '["cctv-5"]');
      await cache.write('_temp:a', 'temp_a');
      await cache.deleteByPrefix('');
      expect(box.get('favorites_v1'), '["cctv-5"]');
      expect(cache.readSync('alpha:1'), 'v_alpha');

      await cache.deleteByPrefix('_');
      expect(cache.readSync('_temp:a'), isNull);
      expect(cache.readSync('alpha:1'), 'v_alpha');
      expect(box.get('favorites_v1'), '["cctv-5"]');
    });
  });

  group('频道按需懒初始化、并发重入与非活跃内存释放 (trimMemory)', () {
    late Directory tempDir;
    late Box<String> sourcesBox;
    late Box<String> stateBox;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kazumi_lazy_repo_');
      Hive.init(tempDir.path);
      sourcesBox = await Hive.openBox<String>('lazy_live_sources');
      stateBox = await Hive.openBox<String>('lazy_live_state');
    });

    tearDown(() async {
      await Hive.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('未初始化前读取安全，写入与 Service.ensureReady 自动懒初始化并支持 trimMemory 恢复', () async {
      final repo = LiveRepository(sourcesBox: sourcesBox, stateBox: stateBox);
      expect(repo.isInitialized, isFalse);
      expect(repo.cachedPlaylistText('any'), isNull);
      expect(repo.subscriptions, isEmpty);

      // 写入自动触发懒初始化
      await repo.toggleFavorite('cctv-5');
      expect(repo.isInitialized, isTrue);
      expect(repo.isFavorite('cctv-5'), isTrue);

      final subId = repo.subscriptions.first.id;
      await repo.savePlaylistCache(
        subId,
        '#EXTM3U\n#EXTINF:-1,CCTV-5\nhttps://example.com/cctv5.m3u8\n',
      );

      final epg = LiveEpgService(repository: repo, textFetcher: (_) async => '');
      final service = LiveSourceService(
        repository: repo,
        epgService: epg,
        textFetcher: (_) async =>
            '#EXTM3U\n#EXTINF:-1,CCTV-5\nhttps://example.com/cctv5.m3u8\n',
      );

      service.loadFromCache();
      expect(service.channels, isNotEmpty);

      // 模拟切走频道释放内存
      service.trimMemory();
      expect(service.channels, isEmpty);
      expect(service.cacheLoaded, isFalse);

      // 再次切回时可立即从磁盘按需恢复
      service.loadFromCache();
      expect(service.channels, isNotEmpty);
    });

    test('并发 tryEnsureInitialized / forceReinit 重入与 trimMemory 后活跃监听器自动恢复',
        () async {
      final repo = LiveRepository(sourcesBox: sourcesBox, stateBox: stateBox);

      // 多路并发初始化 + 强制重入初始化 + 紧邻新增与禁用订阅队列一致性
      final customSub = const LiveSubscription(
        id: 'custom.race.1',
        name: '并发测试源',
        url: 'https://example.com/race.m3u',
        enabled: true,
        isPreset: false,
      );
      await Future.wait([
        repo.tryEnsureInitialized(),
        repo.tryEnsureInitialized(),
        repo.init(forceReinit: true),
        repo.upsertSubscription(customSub),
        repo.setSubscriptionEnabled('custom.race.1', false),
      ]);

      expect(repo.isInitialized, isTrue);
      final saved = repo.subscriptions.singleWhere(
        (s) => s.id == 'custom.race.1',
      );
      expect(saved.enabled, isFalse);

      await repo.setSubscriptionEnabled('custom.race.1', true);
      await repo.savePlaylistCache(
        'custom.race.1',
        '#EXTM3U\n#EXTINF:-1,CCTV-1\nhttps://example.com/1.m3u8\n',
      );

      final epg = LiveEpgService(repository: repo, textFetcher: (_) async => '');
      final service = LiveSourceService(repository: repo, epgService: epg);
      service.loadFromCache();
      expect(service.channels, isNotEmpty);

      // 1) 无 UI 监听器时 trimMemory：收到仓库变更维持 0 内存不误唤醒
      service.trimMemory();
      expect(service.cacheLoaded, isFalse);
      await repo.toggleFavorite('cctv-1');
      expect(service.cacheLoaded, isFalse);
      expect(service.channels, isEmpty);

      // 2) 有活跃 UI 监听器时收到仓库变更：自动从磁盘恢复并通知 UI，防止空界面卡死
      var notifyCount = 0;
      void listener() => notifyCount++;
      service.addListener(listener);
      await repo.toggleFavorite('cctv-1');
      expect(service.cacheLoaded, isTrue);
      expect(service.channels, isNotEmpty);
      expect(notifyCount, greaterThan(0));
      service.removeListener(listener);
      service.dispose();
    });

    test('F1 与红果短剧懒初始化、单飞赛历加载及 trimMemory 后分页 hasMore 恢复', () async {
      final f1Sources = await Hive.openBox<String>('lazy_f1_sources');
      final f1State = await Hive.openBox<String>('lazy_f1_state');
      final f1Repo = F1Repository(sourcesBox: f1Sources, stateBox: f1State);

      var scheduleFetchCount = 0;
      final f1Schedule = F1ScheduleService(
        repository: f1Repo,
        textFetcher: (_) async {
          scheduleFetchCount++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return jsonEncode({
            'MRData': {
              'RaceTable': {
                'Races': [
                  {
                    'season': '2026',
                    'round': '1',
                    'raceName': 'Australian Grand Prix',
                    'date': '2026-03-15',
                    'time': '04:00:00Z',
                    'Circuit': {
                      'circuitName': 'Albert Park',
                      'Location': {
                        'locality': 'Melbourne',
                        'country': 'Australia',
                      },
                    },
                  },
                ],
              },
            },
          });
        },
      );

      // 两个并发调用共享同一次网络单飞，且返回时两侧均能读到非空赛历
      await Future.wait([
        f1Schedule.ensureSeasonLoaded(2026),
        f1Schedule.ensureSeasonLoaded(2026),
      ]);
      expect(scheduleFetchCount, 1);
      expect(f1Schedule.racesForSeason(2026), hasLength(1));

      // F1LiveService 直接 refreshAll 自动触发懒初始化
      final f1Live = F1LiveService(
        repository: f1Repo,
        textFetcher: (_) async =>
            '#EXTM3U\n#EXTINF:-1,CCTV-5+\nhttps://example.com/cctv5p.m3u8\n',
      );
      await f1Live.refreshAll();
      expect(f1Repo.isInitialized, isTrue);
      expect(f1Live.broadcasters, isNotEmpty);
      f1Live.dispose();

      // 红果短剧：滑到底部 hasMore=false 后 trimMemory，再从缓存恢复时必须恢复 hasMore=true
      final sdSources = await Hive.openBox<String>('lazy_sd_sources');
      final sdState = await Hive.openBox<String>('lazy_sd_state');
      final sdRepo = ShortDramaRepository(
        sourcesBox: sdSources,
        stateBox: sdState,
      );

      var pageRequests = 0;
      final hongguo = HongguoCatalogService(
        repository: sdRepo,
        textFetcher: (url) async {
          pageRequests++;
          final isFirstPage = url.contains('offset=0');
          return jsonEncode({
            'code': 0,
            'data': {
              'has_more': isFirstPage ? false : false,
              'next_offset': isFirstPage ? 1 : 2,
              'cell_view': {
                'cell_data': [
                  {
                    'video_data': [
                      {
                        'series_id': isFirstPage ? '1001' : '1002',
                        'title': isFirstPage ? '第一页短剧' : '第二页短剧',
                      },
                    ],
                  },
                ],
              },
            },
          });
        },
      );

      await hongguo.ensureBoardLoaded(HongguoBoard.hotPlay);
      expect(hongguo.itemsFor(HongguoBoard.hotPlay), hasLength(1));
      expect(hongguo.hasMore(HongguoBoard.hotPlay), isFalse);

      hongguo.trimMemory();
      expect(hongguo.itemsFor(HongguoBoard.hotPlay), isEmpty);
      expect(hongguo.hasMore(HongguoBoard.hotPlay), isTrue);

      // 缓存未过期切回时从磁盘恢复第一页，且允许继续触发 loadMore 拉取第二页
      await hongguo.ensureBoardLoaded(HongguoBoard.hotPlay);
      expect(pageRequests, 1);
      expect(hongguo.hasMore(HongguoBoard.hotPlay), isTrue);
      await hongguo.loadMore(HongguoBoard.hotPlay);
      expect(pageRequests, 2);
      expect(hongguo.itemsFor(HongguoBoard.hotPlay), hasLength(2));

      // ShortDramaSourceService 未初始化直接调用 searchDramas 自动懒初始化
      final sdSourceService = ShortDramaSourceService(
        repository: ShortDramaRepository(
          sourcesBox: await Hive.openBox<String>('lazy_sd_sources_2'),
          stateBox: await Hive.openBox<String>('lazy_sd_state_2'),
        ),
        textFetcher: (_) async => jsonEncode({
          'list': [
            {
              'vod_id': 88,
              'vod_name': '逆袭归来',
              'type_id': 38,
              'type_name': '都市短剧',
              'vod_play_url': '第1集\$https://example.com/ep1.m3u8',
            },
          ],
        }),
      );
      expect(sdSourceService.repository.isInitialized, isFalse);
      final found = await sdSourceService.searchDramas('逆袭归来');
      expect(sdSourceService.repository.isInitialized, isTrue);
      expect(found, isNotEmpty);
    });
  });

  group('AppMemoryGovernor、LowMemoryMode 与 WebViewVideoSourceService 并发安全', () {
    tearDown(() {
      AppMemoryGovernor.instance.resetForTesting();
    });

    test('Android TV 与 Mobile 分级配额、播放态位图卸荷及系统内存告警联动', () {
      final governor = AppMemoryGovernor.instance;
      final imageCache = PaintingBinding.instance.imageCache;

      governor.configureForPlatform(tierOverride: DeviceMemoryTier.television);
      expect(governor.maxRetainedChannelTabs, 2);
      expect(imageCache.maximumSize, 180);
      expect(imageCache.maximumSizeBytes, 28 * 1024 * 1024);
      expect(LowMemoryMode.auto.isEnabled(isMetered: false), isTrue);

      var trimCount = 0;
      var lastAggressive = false;
      final unregister = governor.registerTrimCallback(({required aggressive}) {
        trimCount++;
        lastAggressive = aggressive;
      });

      // 进入播放器：收紧配额至 TV 播放态 8 MiB 并触发非激进修剪
      governor.enterPlaybackMode();
      expect(governor.isInPlaybackMode, isTrue);
      expect(imageCache.maximumSizeBytes, 8 * 1024 * 1024);
      expect(trimCount, 1);
      expect(lastAggressive, isFalse);

      // 退出播放器：恢复 TV 浏览态 28 MiB
      governor.exitPlaybackMode();
      expect(governor.isInPlaybackMode, isFalse);
      expect(imageCache.maximumSizeBytes, 28 * 1024 * 1024);

      // 系统低内存警告：标记近期内存压力并触发激进内存排空
      governor.handleSystemMemoryPressure();
      expect(governor.isUnderRecentMemoryPressure, isTrue);
      expect(trimCount, 2);
      expect(lastAggressive, isTrue);

      unregister();
    });

    test('acquirePlaybackLease 异常中断幂等释放零泄漏与时钟回拨防护', () {
      final governor = AppMemoryGovernor.instance;
      governor.configureForPlatform(tierOverride: DeviceMemoryTier.desktop);
      expect(LowMemoryMode.auto.isEnabled(isMetered: false), isFalse);

      final release1 = governor.acquirePlaybackLease();
      final release2 = governor.acquirePlaybackLease();
      expect(governor.activePlaybackSessions, 2);

      // 模拟会话 1 异常中断后 catch 与 finally 双重释放：绝不误扣会话 2 的引用计数
      release1();
      release1();
      expect(governor.activePlaybackSessions, 1);
      expect(governor.isInPlaybackMode, isTrue);

      release2();
      release2();
      expect(governor.activePlaybackSessions, 0);
      expect(governor.isInPlaybackMode, isFalse);

      // 时钟回拨（未来时间戳）不会导致永久处于内存压力态
      governor.handleSystemMemoryPressure(
        now: DateTime.now().add(const Duration(hours: 2)),
      );
      expect(governor.isUnderRecentMemoryPressure, isFalse);
    });

    test('WebViewVideoSourceService 空闲计时器与新请求并发零误杀、切直链回收及 init 失败自愈',
        () async {
      AppMemoryGovernor.instance.configureForPlatform(
        tierOverride: DeviceMemoryTier.desktop,
      );

      final created = <_FakeVideoWebviewController>[];
      var failNextInit = true;

      final service = WebViewVideoSourceService(
        idleEvictionDelay: const Duration(milliseconds: 35),
        ensureWebViewAvailable: () async {},
        webviewFactory: () {
          final ctrl = _FakeVideoWebviewController(
            failInit: failNextInit,
            disposeDelay: const Duration(milliseconds: 30),
          );
          created.add(ctrl);
          return ctrl;
        },
      );

      // 1) 首次 init 失败：半初始化实例被立即销毁，不污染 _webview
      await expectLater(
        service.resolve(
          'https://site.example/play/1',
          useLegacyParser: false,
        ),
        throwsStateError,
      );
      expect(service.hasActiveWebView, isFalse);
      expect(created.single.disposed, isTrue);

      // 2) 下一次嗅探自愈成功，随后切到 .m3u8 直链，空闲计时器仍能正常回收后台 WebView
      failNextInit = false;
      final res1 = await service.resolve(
        'https://site.example/play/2',
        useLegacyParser: false,
        offset: 12,
      );
      expect(res1.url, contains('resolved.m3u8'));
      expect(res1.offset, 12);
      expect(service.hasActiveWebView, isTrue);

      final direct = await service.resolve(
        'https://cdn.example/direct_ep3.m3u8',
        useLegacyParser: false,
        offset: 5,
      );
      expect(direct.url, 'https://cdn.example/direct_ep3.m3u8');

      // 等待空闲计时器触发且正在异步 dispose 途中（35ms 触发 + 30ms dispose 延迟）
      await Future<void>.delayed(const Duration(milliseconds: 45));
      // 在旧 WebView 异步 dispose 尚未完成瞬间并发发起新嗅探请求：绝不被误杀！
      final concurrentRes = await service.resolve(
        'https://site.example/play/4',
        useLegacyParser: false,
      );
      expect(concurrentRes.url, contains('play%2F4'));
      expect(service.hasActiveWebView, isTrue);

      // 彻底空闲后自动释放
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(service.hasActiveWebView, isFalse);

      await service.dispose();
    });
  });

  group('纯 Dart 零依赖 BBCodeParserEngine 与 BBCodeWidget', () {
    test('完整解析嵌套样式、链接、用户、防剧透、客户端后缀与全部 Bangumi 表情贴纸', () {
      const sample =
          '[quote][b]用户[/b]说：[s]测试(bgm35)(BGM11)(musume_07)[/s][/quote]'
          '[mask]剧透(=A=)(LOL)[/mask]'
          '[url=https://bangumi.tv/blog/1]文章[/url]'
          '[user=123]昵称[/user]'
          '[img]https://bangumi.tv/a.png[/img]'
          '[color=grey][size=10][来自Bangumi for iOS][/size][/color]';

      final nodes = BBCodeParserEngine.parse(sample);

      expect(nodes.whereType<BBCodeBgm>().map((e) => e.id), [35, 11]);
      expect(nodes.whereType<BBCodeMusume>().map((e) => e.id), [7]);
      expect(nodes.whereType<BBCodeSticker>().map((e) => e.id), [2, 17]);
      expect(
        nodes.whereType<BBCodeImg>().single.imageUrl,
        'https://bangumi.tv/a.png',
      );
      expect(nodes.whereType<Icon>(), hasLength(1));

      final texts = nodes.whereType<BBCodeText>().toList();
      expect(texts.any((t) => t.text == '用户' && t.bold && t.quoted), isTrue);
      expect(texts.any((t) => t.text == '剧透' && t.masked), isTrue);
      expect(
        texts.any(
          (t) => t.text == '文章' && t.link == 'https://bangumi.tv/blog/1',
        ),
        isTrue,
      );
      expect(
        texts.any(
          (t) => t.text == '@昵称' && t.link == 'https://bangumi.tv/user/123',
        ),
        isTrue,
      );
      expect(
        texts.any(
          (t) =>
              t.text.contains('[来自Bangumi for iOS]') &&
              t.color == 'grey' &&
              t.size == 10,
        ),
        isTrue,
      );
    });

    test('畸形交叉嵌套、未闭合标签、空链接/危险协议、无属性/超界字号与特殊图片 URL 容错', () {
      // 1) 畸形交叉嵌套：[b][i]交叉[/b]仅斜[/i]
      final overlapped = BBCodeParserEngine.parse('[b][i]交叉[/b]仅斜[/i]');
      final overlappedTexts = overlapped.whereType<BBCodeText>().toList();
      expect(overlappedTexts, hasLength(2));
      expect(overlappedTexts[0].text, '交叉');
      expect(overlappedTexts[0].bold, isTrue);
      expect(overlappedTexts[0].italic, isTrue);
      expect(overlappedTexts[1].text, '仅斜');
      expect(overlappedTexts[1].bold, isFalse);
      expect(overlappedTexts[1].italic, isTrue);

      // 2) 未闭合开标签与多余闭标签回退为字面普通文本
      final unclosed = BBCodeParserEngine.parse('前置[b]未闭合[/i]尾部');
      final unclosedText = unclosed.whereType<BBCodeText>().single;
      expect(unclosedText.text, '前置[b]未闭合[/i]尾部');
      expect(unclosedText.bold, isFalse);

      // 3) 空链接、javascript 伪协议、空 user、无属性/空属性/超界 size 与 color
      const edgeCases =
          '[url][/url][url=]空链文本[/url][url]   [/url]'
          '[url=javascript:alert(1)]恶意链接[/url]'
          '[user][/user][user=42][/user]'
          '[color=red][color]继承红[/color][color=]仍继承红[/color][/color]'
          '[size][size=999999]超大钳制[/size][size=1]超小钳制[/size][/size]'
          '[img]https://bangumi.tv/pic_(LOL)_[b].png[/img]';
      final nodes = BBCodeParserEngine.parse(edgeCases);
      final texts = nodes.whereType<BBCodeText>().toList();

      expect(
        texts.any((t) => t.text.contains('空链文本') && t.link == null),
        isTrue,
      );
      expect(
        texts.any((t) => t.text.contains('恶意链接') && t.link == null),
        isTrue,
      );
      expect(
        texts.any(
          (t) => t.text == '@42' && t.link == 'https://bangumi.tv/user/42',
        ),
        isTrue,
      );
      expect(
        texts.any((t) => t.text.contains('继承红') && t.color == 'red'),
        isTrue,
      );
      expect(
        texts.any(
          (t) =>
              t.text == '超大钳制' && t.size == BBCodeParserEngine.maxFontSize,
        ),
        isTrue,
      );
      expect(
        texts.any(
          (t) =>
              t.text == '超小钳制' && t.size == BBCodeParserEngine.minFontSize,
        ),
        isTrue,
      );
      expect(
        nodes.whereType<BBCodeImg>().single.imageUrl,
        'https://bangumi.tv/pic_(LOL)_[b].png',
      );
    });

    test('超长连续括号与 3000 层深层嵌套保持 O(N) 线性性能且零栈溢出', () {
      final sw = Stopwatch()..start();

      final manyUnclosed = '${'[b]' * 10000}${'[[[[' * 5000}${'((((' * 5000}尾';
      final r1 = BBCodeParserEngine.parse(manyUnclosed);
      expect(r1.whereType<BBCodeText>().single.text.endsWith('尾'), isTrue);

      final deepNested = '${'[b]' * 3000}核心${'[/b]' * 3000}';
      final r2 = BBCodeParserEngine.parse(deepNested);
      final core = r2.whereType<BBCodeText>().single;
      expect(core.text, '核心');
      expect(core.bold, isTrue);

      sw.stop();
      // 线性实现通常在 5~30ms 内完成；设置宽松 1500ms 阈值防 CI 机器抖动同时拦截 O(N^2) 退化
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    testWidgets('BBCodeWidget 渲染畸形嵌套、空链接、短 Hex/RGB 颜色与遮罩点击零异常',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BBCodeWidget(
              bbcode: '普通文本 [mask]隐藏剧透[/mask] [b][i]交叉[/b][/i] '
                  '[url=]空链[/url] [size=99999]受控大字[/size] '
                  '[color=#369]短Hex[/color] [color=rgb(20, 120, 220)]RGB[/color]',
            ),
          ),
        ),
      );

      expect(find.byType(RichText), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 触发剧透遮罩 TapGestureRecognizer 切换可见性
      final richText = tester.widget<RichText>(find.byType(RichText));
      final rootSpan = richText.text as TextSpan;
      final maskedSpan = rootSpan.children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == '隐藏剧透');
      expect(maskedSpan.style?.color, Colors.transparent);
      (maskedSpan.recognizer as TapGestureRecognizer).onTap!();
      await tester.pump();
      expect(tester.takeException(), isNull);

      final updatedRichText = tester.widget<RichText>(find.byType(RichText));
      final updatedMasked = (updatedRichText.text as TextSpan)
          .children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == '隐藏剧透');
      expect(updatedMasked.style?.color, isNull);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: BBCodeWidget(
              bbcode: '更新后的评论内容 [color=#336699]蓝色[/color]',
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
