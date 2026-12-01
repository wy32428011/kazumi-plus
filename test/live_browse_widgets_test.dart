import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/pages/live/live_browse_page.dart';
import 'package:kazumi/pages/live/live_search_page.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/storage/storage.dart';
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
    tempDir = await Directory.systemTemp.createTemp('kazumi_live_ui_test_');
    prevPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(tempDir.path);
    prevCacheManager = CachedNetworkImageProvider.defaultCacheManager;
    CachedNetworkImageProvider.defaultCacheManager = _NoTimerImageCacheManager();
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>('setting', bytes: Uint8List(0));
    await GStorage.init();
    sourcesBox = await Hive.openBox<String>(
      'live_ui_sources_test',
      bytes: Uint8List(0),
    );
    stateBox = await Hive.openBox<String>(
      'live_ui_state_test',
      bytes: Uint8List(0),
    );
  });

  tearDownAll(() async {
    CachedNetworkImageProvider.defaultCacheManager = prevCacheManager;
    PathProviderPlatform.instance = prevPathProvider;
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<LiveSourceService> createSeededService() async {
    await sourcesBox.clear();
    await stateBox.clear();
    final repo = LiveRepository(sourcesBox: sourcesBox, stateBox: stateBox);
    await repo.init(forceReinit: true);
    await repo.setEpgEnabled(false);
    // 禁用网络刷新只保留一个本地导入源，保证 Widget 测试纯离线确定性。
    for (final s in repo.subscriptions.toList()) {
      await repo.removeSubscription(s.id);
    }
    final epg = LiveEpgService(repository: repo);
    final service = LiveSourceService(repository: repo, epgService: epg);
    await service.importLocalPlaylist(
      name: '测试本地源',
      format: LivePlaylistFormat.m3u,
      content: '''
#EXTM3U
#EXTINF:-1 group-title="央视频道",CCTV-1 综合
https://example.com/cctv1.m3u8
#EXTINF:-1 group-title="卫视频道",湖南卫视
https://example.com/hunan.m3u8
#EXTINF:-1 group-title="地方频道",钱江都市
https://example.com/qj.m3u8
''',
    );
    service.loadFromCache();
    return service;
  }

  testWidgets('LiveBrowsePage 展示分组芯片、频道卡片并支持收藏分组切换', (tester) async {
    final service = await tester.runAsync(createSeededService);
    addTearDown(service!.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LiveBrowsePage(sourceService: service)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('CCTV-1 综合'), findsOneWidget);
    expect(find.text('湖南卫视'), findsOneWidget);
    expect(find.text('钱江都市'), findsOneWidget);

    // 切换至「卫视频道」分组
    await tester.tap(find.widgetWithText(ChoiceChip, '卫视频道'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('湖南卫视'), findsOneWidget);
    expect(find.text('CCTV-1 综合'), findsNothing);

    // 收藏湖南卫视并切回「收藏 (1)」分组
    await tester.tap(find.byTooltip('收藏频道'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.widgetWithText(ChoiceChip, '收藏 (1)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('湖南卫视'), findsOneWidget);
  });

  testWidgets('LiveSearchPage 支持按简写 cctv1 本地实时检索', (tester) async {
    final service = await tester.runAsync(createSeededService);
    addTearDown(service!.dispose);

    await tester.pumpWidget(
      MaterialApp(home: LiveSearchPage(sourceService: service)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.enterText(find.byType(TextField), 'cctv1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('CCTV-1 综合'), findsOneWidget);
    expect(find.text('湖南卫视'), findsNothing);
  });
}
