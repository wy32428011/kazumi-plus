import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/pages/f1/f1_browse_page.dart';
import 'package:kazumi/pages/f1/f1_replay_playback_session.dart';
import 'package:kazumi/pages/media/media_home_page.dart';
import 'package:kazumi/services/f1/f1_channel_catalog.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/f1/f1_schedule_service.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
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
    tempDir = await Directory.systemTemp.createTemp('kazumi_f1_channel_test_');
    prevPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(tempDir.path);
    prevCacheManager = CachedNetworkImageProvider.defaultCacheManager;
    CachedNetworkImageProvider.defaultCacheManager =
        _NoTimerImageCacheManager();
    Hive.init(tempDir.path);
    sourcesBox = await Hive.openBox<String>('plus_f1_sources_test');
    stateBox = await Hive.openBox<String>('plus_f1_state_test');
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

  group('MediaKind.f1 边界隔离', () {
    test('F1 为独立顶层频道且不混入点播四频道集合', () {
      expect(MediaKind.values, contains(MediaKind.f1));
      expect(MediaKind.f1.label, 'F1');
      expect(MediaKind.f1.isF1, isTrue);
      expect(MediaKind.f1.isLive, isFalse);
      expect(MediaKind.vodValues, isNot(contains(MediaKind.f1)));
      expect(MediaKind.vodNames, isNot(contains('f1')));
      expect(MediaKind.parse('f1'), MediaKind.f1);
    });
  });

  group('F1Repository 独立存储与增量预置', () {
    test('首次增量安装 5 份预置源，尊重用户停用与删除决定不强制恢复', () async {
      final repo = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await repo.init(forceReinit: true);

      expect(repo.subscriptions, hasLength(5));
      expect(
        repo.subscriptions.any((s) => s.id == 'kazumi-plus.f1.ccsh'),
        isTrue,
      );

      await repo.setSubscriptionEnabled('kazumi-plus.f1.bestfan', false);
      await repo.removeSubscription('kazumi-plus.f1.herberthe');

      final reloaded = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await reloaded.init(forceReinit: true);
      expect(
        reloaded.subscriptions.any((s) => s.id == 'kazumi-plus.f1.herberthe'),
        isFalse,
      );
      expect(
        reloaded.subscriptions
            .firstWhere((s) => s.id == 'kazumi-plus.f1.bestfan')
            .enabled,
        isFalse,
      );
    });

    test('回放进度、收藏、固定线路与 B站开关持久保存且重启不丢失', () async {
      final repo = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await repo.init(forceReinit: true);

      final replay = F1ReplayItem(
        id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, '31969977'),
        source: F1ReplaySource.cctv,
        rawId: '31969977',
        title: '2026 卡塔尔大奖赛 正赛',
        season: 2026,
        grandPrixName: '卡塔尔大奖赛',
        sessionType: F1SessionType.race,
        pageUrl: 'https://sports.cctv.com/2026/11/30/VIDE1.shtml',
        coverUrl: 'https://p1.img.cctvpic.com/cover.jpg',
        durationSeconds: 5455,
        publishedAt: DateTime(2026, 11, 30, 9),
      );

      await repo.saveReplayProgress(
        item: replay,
        positionSeconds: 1840,
        durationSeconds: 5455,
      );
      await repo.toggleReplayFavorite(replay.id);
      await repo.toggleLiveFavorite('f1-wxty');
      await repo.setPinnedLineUrl('f1-cctv5p', 'http://223.112.114.228/live.m3u8');
      await repo.setBilibiliReplayEnabled(false);

      final reloaded = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await reloaded.init(forceReinit: true);

      final saved = reloaded.progressForReplay(replay.id);
      expect(saved, isNotNull);
      expect(saved!.positionSeconds, 1840);
      expect(reloaded.isReplayFavorite(replay.id), isTrue);
      expect(reloaded.isLiveFavorite('f1-wxty'), isTrue);
      expect(
        reloaded.pinnedLineUrl('f1-cctv5p'),
        'http://223.112.114.228/live.m3u8',
      );
      expect(reloaded.bilibiliReplayEnabled, isFalse);
    });
  });

  group('F1ChannelCatalog 频道筛选与高速排优', () {
    test('精准过滤非 F1 电视频道、优先国内高速线路并完整保留用户自定义源', () {
      const presetSub = LiveSubscription(
        id: 'kazumi-plus.f1.ccsh',
        name: 'CCSH',
        url: 'https://example.com/live.m3u',
        isPreset: true,
        priority: 3,
      );
      const customSub = LiveSubscription(
        id: 'f1.custom.1',
        name: '我的 F1 源',
        url: 'https://example.com/my_f1.m3u',
        isPreset: false,
        priority: 1,
      );

      final presetPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1,CCTV-1 综合
http://1.1.1.1/cctv1.m3u8
#EXTINF:-1,湖南卫视
http://1.1.1.1/hnws.m3u8
#EXTINF:-1,五星体育高清
http://38.75.136.137:98/gslb/dsdqpub/wxtyhd.m3u8
#EXTINF:-1,五星体育广播
http://live.xmcdn.com/live/57/64.m3u8
#EXTINF:-1,CCTV5+
http://107.150.60.122/live/cctv5p.m3u8
#EXTINF:-1,CCTV-5+ 体育赛事
http://223.112.114.228:50080/newlive/live/hls/180/live.m3u8
#EXTINF:-1,广东体育
http://218.13.139.26:9901/tsfile/live/1002_1.m3u8
#EXTINF:-1,五星体育[IPv6]
http://[2409:8087::1]/wxty.m3u8
''');
      final customPlaylist = LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1,F1TV World Feed
https://my.private.cdn/f1tv/main.m3u8
''');

      final aggregated = F1ChannelCatalog.aggregate(
        sources: [
          (subscription: presetSub, playlist: presetPlaylist),
          (subscription: customSub, playlist: customPlaylist),
        ],
        isCoolingDown: (_) => false,
        latencyProvider: (_) => null,
        throughputProvider: (_) => null,
        pinnedLineProvider: (_) => null,
      );

      // 不包含 CCTV-1 与湖南卫视，且预置源的 IPv6 地址已被过滤
      expect(aggregated.any((b) => b.channel.name.contains('CCTV-1')), isFalse);
      expect(aggregated.any((b) => b.channel.name.contains('湖南')), isFalse);

      // 包含用户自定义频道 + 五星体育 + CCTV-5+ + 广东体育
      expect(aggregated.first.isCustom, isTrue);
      expect(aggregated.first.channel.name, 'F1TV World Feed');

      final cctv5p = aggregated.firstWhere(
        (b) => b.channel.id == 'f1-cctv5p',
      );
      expect(cctv5p.channel.lines, hasLength(2));
      // 国内直连 /newlive/live/ 必须排在海外代理 IP 前面
      expect(
        cctv5p.channel.lines.first.url,
        'http://223.112.114.228:50080/newlive/live/hls/180/live.m3u8',
      );

      final wxty = aggregated.firstWhere((b) => b.channel.id == 'f1-wxty');
      expect(wxty.channel.lines, hasLength(1));
      expect(wxty.channel.lines.first.isIpv6, isFalse);
    });
  });

  group('F1ReplayService 央视与 B 站回放解析与选流', () {
    test('严格过滤央视非体育/非 F1 节目并准确识别赛季、分站与场次类型', () {
      final rawJson = jsonEncode({
        'list': [
          {
            'id': '31969977',
            'all_title': '[F1]卡塔尔大奖赛 正赛',
            'channel': '体育',
            'urllink': 'https://sports.cctv.com/2026/11/30/VIDE1.shtml',
            'imglink':
                'https://p1.img.cctvpic.com/fmspic/2026/11/30/924ca5912b5d4061a88344b6cee3d9fe-65484223-0.jpg',
            'durations': 5455,
            'TV': 'CCTV-5高清',
            'uploadtime': '2026-11-30 09:04:29',
          },
          {
            'id': '31955746',
            'all_title': '[F1]拉斯维加斯大奖赛 排位赛',
            'channel': '体育',
            'urllink': 'https://sports.cctv.com/2026/11/21/VIDE2.shtml',
            'imglink': 'https://p1.img.cctvpic.com/other.jpg',
            'durations': 3201,
            'uploadtime': '2026-11-21 14:02:22',
          },
          {
            'id': '31924450',
            'all_title': '《天下财经》 20261102',
            'channel': 'CCTV-2财经频道',
            'urllink': 'https://tv.cctv.com/2026/11/02/VIDE3.shtml',
            'durations': 2400,
            'uploadtime': '2026-11-02 13:25:56',
          },
        ],
      });

      final parsed = F1ReplayService.parseCctvSearchJson(rawJson);
      expect(parsed, hasLength(2));
      expect(parsed[0].title, '2026 卡塔尔大奖赛 正赛');
      expect(parsed[0].season, 2026);
      expect(parsed[0].grandPrixName, '卡塔尔大奖赛');
      expect(parsed[0].sessionType, F1SessionType.race);
      expect(parsed[0].hintGuid, '924ca5912b5d4061a88344b6cee3d9fe');
      expect(parsed[0].formattedDuration, '1:30:55');

      expect(parsed[1].sessionType, F1SessionType.qualifying);
      expect(parsed[1].grandPrixName, '拉斯维加斯大奖赛');
    });

    test('精准识别央视加密 HLS 路径且不拦截公开未加密路径', () {
      expect(
        F1ReplayService.isUnsupportedEncryptedCctvHlsUrl(
          'https://dh5qq01.v.cntv.cn/asp/h5e/hls/2000/0303000a/3/default/abc/2000.m3u8',
        ),
        isTrue,
      );
      expect(
        F1ReplayService.isUnsupportedEncryptedCctvHlsUrl(
          'https://dhlswx.cntv.kfcbest.com/asp/enc/hls/main/abc/main.m3u8',
        ),
        isTrue,
      );
      expect(
        F1ReplayService.isUnsupportedEncryptedCctvHlsUrl(
          'https://dhls2.cntv.cdn20.com/asp/enc2/hls/main/abc/main.m3u8',
        ),
        isTrue,
      );
      expect(
        F1ReplayService.isUnsupportedEncryptedCctvHlsUrl(
          'https://newcntv.qcloudcdn.com/asp/hls/850/0303000a/3/default/abc/850.m3u8',
        ),
        isFalse,
      );
    });

    test('拒绝央视 h5e/enc 加密流并自动升级公开未加密 850 双 CDN', () async {
      final repo = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await repo.init(forceReinit: true);

      final service = F1ReplayService(
        repository: repo,
        httpFetcher: (url, {headers = const {}}) async {
          if (url.contains('VIDE_NO_HINT.shtml')) {
            return (
              statusCode: 200,
              body:
                  '<script>var guid = "30bf1c311b294d7cad1d3f8090e29c70";</script>',
              finalUri: Uri.parse(url),
            );
          }
          if (url.contains('getHttpVideoInfo.do')) {
            return (
              statusCode: 200,
              body: jsonEncode({
                'video': {'totalLength': '5441.24'},
                'hls_url':
                    'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/main.m3u8?maxbr=2048',
                'manifest': {
                  'hls_h5e_url':
                      'https://dh5qq01.v.cntv.cn/asp/h5e/hls/main/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/main.m3u8',
                  'hls_enc_url':
                      'https://dhlswx.cntv.kfcbest.com/asp/enc/hls/main/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/main.m3u8',
                },
              }),
              finalUri: Uri.parse(url),
            );
          }
          if (url.contains('/main.m3u8')) {
            return (
              statusCode: 200,
              body: '''
#EXTM3U
#EXT-X-STREAM-INF:PROGRAM-ID=1, BANDWIDTH=460800, RESOLUTION=480x270
/asp/hls/450/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/450.m3u8
''',
              finalUri: Uri.parse(url),
            );
          }
          return (
            statusCode: 200,
            body: '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:10
#EXTINF:10.000000,
0.ts
#EXT-X-ENDLIST
''',
            finalUri: Uri.parse(url),
          );
        },
      );

      final item = F1ReplayItem(
        id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, '31957209'),
        source: F1ReplaySource.cctv,
        rawId: '31957209',
        title: '2026 拉斯维加斯大奖赛 正赛',
        season: 2026,
        grandPrixName: '拉斯维加斯大奖赛',
        sessionType: F1SessionType.race,
        pageUrl: 'https://sports.cctv.com/2026/11/22/VIDE_NO_HINT.shtml',
        coverUrl: '',
        durationSeconds: 5441,
        publishedAt: DateTime(2026, 11, 22),
      );

      final resolved = await service.resolveReplay(item);
      expect(resolved.lines, hasLength(3));
      expect(
        resolved.lines.every(
          (l) => !F1ReplayService.isUnsupportedEncryptedCctvHlsUrl(l.url),
        ),
        isTrue,
      );
      expect(
        resolved.lines[0].url,
        'https://newcntv.qcloudcdn.com/asp/hls/850/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/850.m3u8',
      );
      expect(
        resolved.lines[1].url,
        'https://hls.cntv.lxdns.com/asp/hls/850/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/850.m3u8',
      );
      expect(
        resolved.lines[2].url,
        'https://newcntv.qcloudcdn.com/asp/hls/450/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/450.m3u8',
      );
      expect(resolved.resolvedDurationSeconds, 5441);
    });

    test('央视 850 未加密流不可用时平稳回退至 450 未加密双 CDN', () async {
      final repo = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await repo.init(forceReinit: true);

      final service = F1ReplayService(
        repository: repo,
        httpFetcher: (url, {headers = const {}}) async {
          if (url.contains('getHttpVideoInfo.do')) {
            return (
              statusCode: 200,
              body: jsonEncode({
                'video': {'totalLength': '5441'},
                'hls_url':
                    'https://newcntv.qcloudcdn.com/asp/hls/main/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/main.m3u8',
              }),
              finalUri: Uri.parse(url),
            );
          }
          if (url.contains('/850/')) {
            return (statusCode: 404, body: '', finalUri: Uri.parse(url));
          }
          if (url.contains('/main.m3u8')) {
            return (
              statusCode: 200,
              body: '''
#EXTM3U
#EXT-X-STREAM-INF:PROGRAM-ID=1, BANDWIDTH=460800, RESOLUTION=480x270
/asp/hls/450/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/450.m3u8
''',
              finalUri: Uri.parse(url),
            );
          }
          return (
            statusCode: 200,
            body: '#EXTM3U\n#EXTINF:10.0,\n0.ts\n#EXT-X-ENDLIST\n',
            finalUri: Uri.parse(url),
          );
        },
      );

      final item = F1ReplayItem(
        id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, '31957209'),
        source: F1ReplaySource.cctv,
        rawId: '31957209',
        title: '2026 拉斯维加斯大奖赛 正赛',
        season: 2026,
        grandPrixName: '拉斯维加斯大奖赛',
        sessionType: F1SessionType.race,
        pageUrl: 'https://sports.cctv.com/2026/11/22/VIDE1.shtml',
        coverUrl: '',
        durationSeconds: 5441,
        publishedAt: DateTime(2026, 11, 22),
        hintGuid: '30bf1c311b294d7cad1d3f8090e29c70',
      );

      final resolved = await service.resolveReplay(item);
      expect(resolved.lines, hasLength(2));
      expect(
        resolved.lines[0].url,
        'https://newcntv.qcloudcdn.com/asp/hls/450/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/450.m3u8',
      );
      expect(
        resolved.lines[1].url,
        'https://hls.cntv.lxdns.com/asp/hls/450/0303000a/3/default/30bf1c311b294d7cad1d3f8090e29c70/450.m3u8',
      );
    });

    test('仅存在央视加密流且无公开 hls_url 时明确拒绝并抛出 FormatException', () async {
      final repo = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
      await repo.init(forceReinit: true);

      final service = F1ReplayService(
        repository: repo,
        httpFetcher: (url, {headers = const {}}) async {
          return (
            statusCode: 200,
            body: jsonEncode({
              'manifest': {
                'hls_h5e_url':
                    'https://dh5qq01.v.cntv.cn/asp/h5e/hls/main/abc/main.m3u8',
                'hls_enc_url':
                    'https://dhlswx.cntv.kfcbest.com/asp/enc/hls/main/abc/main.m3u8',
              },
            }),
            finalUri: Uri.parse(url),
          );
        },
      );

      final item = F1ReplayItem(
        id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, 'enc-only'),
        source: F1ReplaySource.cctv,
        rawId: 'enc-only',
        title: '2026 测试大奖赛 正赛',
        season: 2026,
        grandPrixName: '测试大奖赛',
        sessionType: F1SessionType.race,
        pageUrl: 'https://sports.cctv.com/2026/11/22/VIDE_ENC.shtml',
        coverUrl: '',
        durationSeconds: 3600,
        publishedAt: DateTime(2026, 11, 22),
        hintGuid: '30bf1c311b294d7cad1d3f8090e29c70',
      );

      expect(() => service.resolveReplay(item), throwsFormatException);
    });

    test('B 站检索兼容繁体正赛标题并过滤手游及女子学院非 F1 内容', () async {
      final rawBili = jsonEncode({
        'code': 0,
        'data': {
          'result': [
            {
              'bvid': 'BV1XT1gz7EnF',
              'title': 'F1 2026 R22 卡塔尔大奖赛 排位赛(广东体育)',
              'duration': '76:32',
              'pubdate': 1795900000,
              'pic': '//i0.hdslb.com/sample.jpg',
              'author': '赛车搬运',
            },
            {
              'bvid': 'BV1v7yyzyEKh',
              'title': '11.22-2026世界一級方程式錦標賽-拉斯維加斯站-主賽事',
              'duration': '130:53',
              'pubdate': 1795800000,
              'pic': '//i0.hdslb.com/vegas.jpg',
              'author': '赛道直击',
            },
            {
              'bvid': 'BV1XnyyzkExo',
              'title': '2026赛季 女子学院方程式 R6拉斯维加斯站 冲刺赛',
              'duration': '54:06',
              'pubdate': 1795850000,
              'pic': '//i0.hdslb.com/academy.jpg',
            },
            {
              'bvid': 'BV1181vzBExf',
              'title': 'Monoposto F1 2026 阿布达比手游实况',
              'duration': '102:15',
              'pubdate': 1795900000,
              'pic': '//i0.hdslb.com/game.jpg',
            },
          ],
        },
      });
      final items = F1ReplayService.parseBilibiliSearchJson(rawBili);
      expect(items, hasLength(2));
      expect(items[0].rawId, 'BV1XT1gz7EnF');
      expect(items[0].sessionType, F1SessionType.qualifying);
      expect(items[0].broadcasterTag, '广东体育 · B站');
      expect(items[0].coverUrl, startsWith('https://'));

      expect(items[1].rawId, 'BV1v7yyzyEKh');
      expect(items[1].sessionType, F1SessionType.race);
      expect(items[1].season, 2026);
    });
  });

  group('F1DecodeCorruptionTracker 花屏监测', () {
    test('零散错误、非视频解码日志与跨窗口日志均不误触发，短窗高频错误触发一次且可重置', () {
      final tracker = F1DecodeCorruptionTracker(
        window: const Duration(seconds: 4),
        threshold: 12,
      );
      final t0 = DateTime(2026, 12, 2, 23, 0, 0);

      // 非视频解码前缀与 info 等级应忽略
      for (var i = 0; i < 15; i++) {
        expect(
          tracker.recordLog(
            prefix: 'lavf',
            level: 'error',
            text: 'error while decoding MB 3 0',
            now: t0.add(Duration(milliseconds: i * 100)),
          ),
          isFalse,
        );
        expect(
          tracker.recordLog(
            prefix: 'ffmpeg/video',
            level: 'info',
            text: 'corrupt decoded frame',
            now: t0.add(Duration(milliseconds: i * 100)),
          ),
          isFalse,
        );
      }

      // 跨越 4 秒窗口的分散日志（每秒 2 条，共 12 条跨 5.5 秒）应滑出旧窗口不触发
      for (var i = 0; i < 12; i++) {
        expect(
          tracker.recordLog(
            prefix: 'ffmpeg/video',
            level: 'error',
            text: 'top block unavailable for requested intra mode -1',
            now: t0.add(Duration(milliseconds: i * 500)),
          ),
          isFalse,
        );
      }

      // 重置后在 2 秒窗口内连续出现 12 条严重解码错误，第 12 条触发，第 13 条不重复触发
      tracker.reset();
      final burstStart = DateTime(2026, 12, 2, 23, 1, 0);
      for (var i = 0; i < 11; i++) {
        expect(
          tracker.recordLog(
            prefix: 'ffmpeg/video',
            level: i.isEven ? 'error' : 'warn',
            text: i.isEven
                ? 'error while decoding MB 9 0, bytestream 11651'
                : 'corrupt decoded frame',
            now: burstStart.add(Duration(milliseconds: i * 150)),
          ),
          isFalse,
        );
      }
      expect(
        tracker.recordLog(
          prefix: 'vd',
          level: 'error',
          text: 'corrupt decoded frame',
          now: burstStart.add(const Duration(milliseconds: 1700)),
        ),
        isTrue,
      );
      expect(tracker.triggered, isTrue);
      expect(
        tracker.recordLog(
          prefix: 'ffmpeg/video',
          level: 'error',
          text: 'error while decoding MB 1 0',
          now: burstStart.add(const Duration(milliseconds: 1800)),
        ),
        isFalse,
      );

      // 重置后可再次检测
      tracker.reset();
      expect(tracker.triggered, isFalse);
    });
  });

  group('F1ScheduleService Jolpica 赛历解析与译名', () {
    test('解析分站、中文译名与比赛周末状态', () {
      final raw = jsonEncode({
        'MRData': {
          'RaceTable': {
            'season': '2026',
            'Races': [
              {
                'season': '2026',
                'round': '2',
                'raceName': 'Chinese Grand Prix',
                'Circuit': {
                  'circuitName': 'Shanghai International Circuit',
                  'Location': {'locality': 'Shanghai', 'country': 'China'},
                },
                'date': '2026-03-15',
                'time': '07:00:00Z',
                'Qualifying': {'date': '2026-03-14', 'time': '07:00:00Z'},
                'Sprint': {'date': '2026-03-14', 'time': '03:00:00Z'},
              },
            ],
          },
        },
      });

      final races = F1ScheduleService.parseJolpicaSchedule(raw);
      expect(races, hasLength(1));
      expect(races.first.raceNameZh, '中国大奖赛');
      expect(races.first.searchKeyword, '中国');
      expect(races.first.sessions, hasLength(3));
      expect(races.first.isCompleted(DateTime.utc(2026, 3, 16)), isTrue);
      expect(races.first.isLiveWeekend(DateTime.utc(2026, 3, 14, 8)), isTrue);
    });
  });

  group('F1 UI 组件渲染与顶部频道栏集成', () {
    testWidgets('顶部频道栏展示 F1 频道且可切换', (tester) async {
      MediaKind? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: Scaffold(
            body: MediaChannelBar(
              selected: MediaKind.anime,
              onSelected: (k) => selected = k,
              onSearch: () {},
            ),
          ),
        ),
      );
      expect(find.text('F1'), findsOneWidget);
      await tester.tap(find.text('F1'));
      await tester.pump();
      expect(selected, MediaKind.f1);
    });

    testWidgets('F1BrowsePage 正确展示直播、回放与赛历三大视图切换', (tester) async {
      late F1LiveService liveService;
      late F1ReplayService replayService;
      late F1ScheduleService scheduleService;

      await tester.runAsync(() async {
        final repo = F1Repository(sourcesBox: sourcesBox, stateBox: stateBox);
        await repo.init(forceReinit: true);

        for (final sub in repo.subscriptions) {
          await repo.upsertSubscription(
            sub.copyWith(lastUpdatedAt: DateTime.now()),
          );
        }
        await repo.savePlaylistCache(
          'kazumi-plus.f1.bestfan',
          '#EXTM3U\n#EXTINF:-1,CCTV-5+\nhttp://223.112.114.228:50080/newlive/live/hls/180/live.m3u8\n',
        );
        await repo.savePlaylistCache(
          'kazumi-plus.f1.ccsh',
          '#EXTM3U\n#EXTINF:-1,五星体育\nhttp://38.75.136.137:98/gslb/dsdqpub/wxtyhd.m3u8\n',
        );
        await repo.saveCachedReplays([
          F1ReplayItem(
            id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, '31969977'),
            source: F1ReplaySource.cctv,
            rawId: '31969977',
            title: '2026 卡塔尔大奖赛 正赛',
            season: 2026,
            grandPrixName: '卡塔尔大奖赛',
            sessionType: F1SessionType.race,
            pageUrl: 'https://sports.cctv.com/2026/11/30/VIDE1.shtml',
            coverUrl: '',
            durationSeconds: 5455,
            publishedAt: DateTime(2026, 11, 30),
          ),
        ]);
        await repo.saveScheduleCache(
          DateTime.now().year,
          jsonEncode({
            'MRData': {
              'RaceTable': {
                'season': '${DateTime.now().year}',
                'Races': [
                  {
                    'season': '${DateTime.now().year}',
                    'round': '22',
                    'raceName': 'Qatar Grand Prix',
                    'Circuit': {
                      'circuitName': 'Lusail International Circuit',
                      'Location': {'locality': 'Lusail', 'country': 'Qatar'},
                    },
                    'date': '${DateTime.now().year}-11-29',
                    'time': '16:00:00Z',
                  },
                ],
              },
            },
          }),
        );

        liveService = F1LiveService(
          repository: repo,
          textFetcher: (_) async => '',
        )..loadFromCache();
        replayService = F1ReplayService(
          repository: repo,
          httpFetcher: (url, {headers = const {}}) async => (
            statusCode: 200,
            body: '{"list":[]}',
            finalUri: Uri.parse(url),
          ),
        )..loadFromCache();
        scheduleService = F1ScheduleService(
          repository: repo,
          textFetcher: (_) async => '{}',
        );
        await scheduleService.ensureSeasonLoaded(DateTime.now().year);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: const [KazumiThemeTokens.dark],
          ),
          home: Scaffold(
            body: F1BrowsePage(
              liveService: liveService,
              replayService: replayService,
              scheduleService: scheduleService,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 默认处于赛事直播页，应展示五星体育与 CCTV-5+ 体育赛事
      expect(find.text('赛事直播'), findsOneWidget);
      expect(find.text('五星体育'), findsOneWidget);
      expect(find.text('CCTV-5+ 体育赛事'), findsOneWidget);

      // 切换至赛事回放页，应展示 2026 卡塔尔大奖赛正赛回放
      await tester.tap(find.text('赛事回放'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('2026 卡塔尔大奖赛 正赛'), findsOneWidget);

      // 切换至赛季赛历页，应展示卡塔尔大奖赛
      await tester.tap(find.text('赛季赛历'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('卡塔尔大奖赛'), findsOneWidget);
    });
  });
}
