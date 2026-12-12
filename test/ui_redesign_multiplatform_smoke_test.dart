import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/bean/appbar/desktop_window_frame.dart';
import 'package:kazumi/bean/card/bangumi_card.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/connected_tabs.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/bean/widget/tonal_card.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/modules/my/watch_stats.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/about/about_page.dart';
import 'package:kazumi/pages/f1/f1_browse_page.dart';
import 'package:kazumi/pages/live/live_browse_page.dart';
import 'package:kazumi/pages/media/media_home_page.dart';
import 'package:kazumi/pages/media/media_widgets.dart';
import 'package:kazumi/pages/my/my_space_view.dart';
import 'package:kazumi/pages/player/player_transport_bar.dart';
import 'package:kazumi/pages/plugin_editor/plugin_editor_page.dart';
import 'package:kazumi/pages/plugin_editor/plugin_view_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_browse_page.dart';
import 'package:kazumi/pages/sports_live/sports_live_browse_page.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/f1/f1_schedule_service.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/sports_live/sports_live_repository.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

const String _kScreenshotOutputDir = String.fromEnvironment(
  'KAZUMI_SMOKE_SCREENSHOT_DIR',
);

class _SmokeTestPaths extends PathProviderPlatform {
  _SmokeTestPaths(this.path);
  final String path;

  @override
  Future<String> getTemporaryPath() async => path;

  @override
  Future<String> getApplicationSupportPath() async => path;
}

class _OfflineImageCacheManager implements ImageCacheManager {
  @override
  Stream<FileResponse> getImageFile(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
    int? maxHeight,
    int? maxWidth,
  }) => Stream<FileResponse>.error(const SocketException('offline smoke test'));

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => Stream<FileResponse>.error(const SocketException('offline smoke test'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DesktopWindowActions _noopDesktopWindowActions() => DesktopWindowActions(
  isMaximized: () async => false,
  isFullScreen: () async => false,
  isFocused: () async => true,
  minimize: () async {},
  maximize: () async {},
  unmaximize: () async {},
  close: () async {},
  startDragging: () async {},
  popUpWindowMenu: () async {},
  addListener: (_) {},
  removeListener: (_) {},
);

Future<void> _loadRealFontsIfCapturingScreenshots() async {
  if (_kScreenshotOutputDir.isEmpty) return;

  final fontFile = File('assets/fonts/MiSans-Regular.ttf');
  if (await fontFile.exists()) {
    final bytes = await fontFile.readAsBytes();
    final byteData = ByteData.sublistView(bytes);
    for (final family in ['MI_Sans_Regular', 'Roboto']) {
      final loader = FontLoader(family)
        ..addFont(Future<ByteData>.value(byteData));
      await loader.load();
    }
  }

  final iconCandidates = [
    File(
      '.tools/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ),
  ];
  for (final iconFile in iconCandidates) {
    if (await iconFile.exists()) {
      final bytes = await iconFile.readAsBytes();
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
      break;
    }
  }
}

ThemeData _smokeTheme({
  required Brightness brightness,
  bool oledEnhance = false,
}) {
  final base = buildSilverSaltTheme(
    brightness: brightness,
    oledEnhance: oledEnhance,
  );
  if (_kScreenshotOutputDir.isEmpty) return base;
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'MI_Sans_Regular'),
    primaryTextTheme: base.primaryTextTheme.apply(
      fontFamily: 'MI_Sans_Regular',
    ),
    chipTheme: base.chipTheme.copyWith(
      labelStyle:
          (base.chipTheme.labelStyle ?? const TextStyle(fontSize: 13)).copyWith(
            fontFamily: 'MI_Sans_Regular',
          ),
      secondaryLabelStyle:
          (base.chipTheme.secondaryLabelStyle ?? const TextStyle(fontSize: 13))
              .copyWith(fontFamily: 'MI_Sans_Regular'),
    ),
  );
}

Future<void> _exportScreenshotIfEnabled(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String fileName,
) async {
  if (_kScreenshotOutputDir.isEmpty) return;
  final boundary =
      boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null) return;

  await tester.runAsync(() async {
    final dir = Directory(_kScreenshotOutputDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final image = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData != null) {
      final outFile = File(p.join(dir.path, fileName));
      await outFile.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    }
  });
}

List<BangumiItem> _sampleAnimeItems() => [
  BangumiItem(
    id: 4001,
    type: 2,
    name: 'Sousou no Frieren',
    nameCn: '葬送的芙莉莲',
    summary: '勇者一行打倒魔王之后的故事。',
    airDate: '2023-09-29',
    airWeekday: 5,
    rank: 1,
    images: const {'large': '', 'common': '', 'medium': '', 'grid': ''},
    tags: const [],
    alias: const [],
    ratingScore: 9.1,
    votes: 36000,
    votesCount: const [],
    info: '28话 / 奇幻 冒险',
  ),
  BangumiItem(
    id: 4002,
    type: 2,
    name: 'Dungeon Meshi',
    nameCn: '迷宫饭',
    summary: '地下城魔物料理冒险剧。',
    airDate: '2024-01-04',
    airWeekday: 4,
    rank: 18,
    images: const {'large': '', 'common': '', 'medium': '', 'grid': ''},
    tags: const [],
    alias: const [],
    ratingScore: 8.5,
    votes: 21000,
    votesCount: const [],
    info: '24话 / 美食 奇幻',
  ),
  BangumiItem(
    id: 4003,
    type: 2,
    name: 'Girls Band Cry',
    nameCn: '哭泣少女乐队',
    summary: '少女摇滚乐队的青春呐喊。',
    airDate: '2024-04-06',
    airWeekday: 6,
    rank: 29,
    images: const {'large': '', 'common': '', 'medium': '', 'grid': ''},
    tags: const [],
    alias: const [],
    ratingScore: 8.3,
    votes: 18000,
    votesCount: const [],
    info: '13话 / 音乐 原创',
  ),
];

List<WorkCluster> _sampleWorkClusters() {
  WorkCluster makeCluster({
    required String id,
    required String title,
    required String year,
    required String rating,
    required String status,
    required int sources,
    bool is4K = false,
  }) {
    final candidates = [
      for (var i = 0; i < sources; i++)
        MediaCandidate(
          summary: MediaSummary(
            ref: MediaRef.source(
              kind: MediaKind.movie,
              id: '$id-$i',
              ruleId: 'source-$i',
            ),
            title: title,
            detailSource: '$id-$i',
            sourceName: '线路${i + 1}',
            year: year,
            ratingText: rating,
            statusText: status,
          ),
          probeStatus: CandidateProbeStatus.ready,
          ttfbMs: 68 + i * 25,
          streamProfile: is4K && i == 0
              ? VerifiedStreamProfile(
                  width: 3840,
                  height: 2160,
                  hdrType: 'HDR',
                  provenance: StreamProfileProvenance.mpvTrackList,
                  verifiedAt: DateTime(2026, 12, 1),
                )
              : null,
        ),
    ];
    return WorkCluster(
      clusterKey: id,
      kind: MediaKind.movie,
      dubVariant: AudioDubVariant.original,
      primaryTitle: title,
      year: year,
      region: '中国大陆',
      ratingText: rating,
      statusText: status,
      candidates: candidates,
    );
  }

  return [
    makeCluster(
      id: 'c1',
      title: '沙丘2：瀚海回响',
      year: '2024',
      rating: '8.4',
      status: '正片完结',
      sources: 4,
      is4K: true,
    ),
    makeCluster(
      id: 'c2',
      title: '奥本海默',
      year: '2023',
      rating: '8.8',
      status: 'IMAX版',
      sources: 3,
      is4K: true,
    ),
    makeCluster(
      id: 'c3',
      title: '漫长的季节',
      year: '2023',
      rating: '9.4',
      status: '全12集',
      sources: 5,
    ),
  ];
}

Widget _buildCinemaShowcaseBody({
  required MediaKind selectedKind,
  required ValueChanged<MediaKind> onSelectKind,
  required bool compact,
}) {
  final animes = _sampleAnimeItems();
  final clusters = _sampleWorkClusters();
  final crossCount = compact ? 2 : 6;

  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MediaChannelBar(
        selected: selectedKind,
        onSelected: onSelectKind,
        onSearch: () {},
      ),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          children: [
            DefaultTabController(
              length: 3,
              child: const ConnectedTabs(
                labels: ['热映推荐', '高分榜单', '最近更新'],
                padding: EdgeInsets.only(bottom: 12),
              ),
            ),
            ContentSection(
              title: '曜石流光 · 八大频道精选放映厅',
              description: '全站零高斯模糊分层渐变 · 多源聚簇 · 实测画质徽章',
              child: GridView.count(
                crossAxisCount: crossCount,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.56,
                children: [
                  for (final anime in animes)
                    BangumiCardV(
                      bangumiItem: anime,
                      canTap: false,
                      enableHero: false,
                    ),
                  for (final cluster in clusters)
                    WorkClusterCard(
                      cluster: cluster,
                      onTap: () {},
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            TonalCard(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: PlayerTransportBar(
                compact: compact,
                playPause: const IconButton(
                  onPressed: null,
                  icon: Icon(Icons.pause_rounded),
                ),
                nextEpisode: const IconButton(
                  onPressed: null,
                  icon: Icon(Icons.skip_next_rounded),
                ),
                progressBuilder: (_) => const ProgressBar(
                  progress: Duration(minutes: 14, seconds: 28),
                  buffered: Duration(minutes: 19),
                  total: Duration(minutes: 24, seconds: 10),
                ),
                timeLabel: const Text('14:28 / 24:10'),
                timePlacement: compact
                    ? PlayerTimeLabelPlacement.aboveProgress
                    : PlayerTimeLabelPlacement.afterPlaybackButtons,
                controls: const Align(
                  alignment: Alignment.centerRight,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('4K 超分 · 均衡优选 · 弹幕开'),
                  ),
                ),
                fullscreen: const IconButton(
                  onPressed: null,
                  icon: Icon(Icons.fullscreen_rounded),
                ),
              ),
            ),
            const SizedBox(height: 8),
            MediaKindFilter(
              selected: selectedKind == MediaKind.anime ? null : selectedKind,
              onChanged: (_) {},
            ),
          ],
        ),
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform prevPathProvider;
  late BaseCacheManager prevCacheManager;

  late Box<String> liveSourcesBox;
  late Box<String> liveStateBox;
  late Box<String> sportsSourcesBox;
  late Box<String> sportsStateBox;
  late Box<String> f1SourcesBox;
  late Box<String> f1StateBox;
  late Box<String> dramaSourcesBox;
  late Box<String> dramaStateBox;

  setUpAll(() async {
    await _loadRealFontsIfCapturingScreenshots();
    tempDir = await Directory.systemTemp.createTemp('kazumi_ui_smoke_test_');
    prevPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SmokeTestPaths(tempDir.path);
    prevCacheManager = CachedNetworkImageProvider.defaultCacheManager;
    CachedNetworkImageProvider.defaultCacheManager =
        _OfflineImageCacheManager();

    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>('setting', bytes: Uint8List(0));
    await GStorage.init();

    liveSourcesBox = await Hive.openBox<String>(
      'smoke_live_sources',
      bytes: Uint8List(0),
    );
    liveStateBox = await Hive.openBox<String>(
      'smoke_live_state',
      bytes: Uint8List(0),
    );
    sportsSourcesBox = await Hive.openBox<String>(
      'smoke_sports_sources',
      bytes: Uint8List(0),
    );
    sportsStateBox = await Hive.openBox<String>(
      'smoke_sports_state',
      bytes: Uint8List(0),
    );
    f1SourcesBox = await Hive.openBox<String>(
      'smoke_f1_sources',
      bytes: Uint8List(0),
    );
    f1StateBox = await Hive.openBox<String>(
      'smoke_f1_state',
      bytes: Uint8List(0),
    );
    dramaSourcesBox = await Hive.openBox<String>(
      'smoke_drama_sources',
      bytes: Uint8List(0),
    );
    dramaStateBox = await Hive.openBox<String>(
      'smoke_drama_state',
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

  void configureViewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  group('曜石流光（Obsidian Cinema v2）三端双主题首页与通用卡片/播控冒烟', () {
    testWidgets('桌面端（1280×860）窗口框、八大频道栏、海报网格与播控条在暗色/浅色下零溢出且零 BackdropFilter', (
      tester,
    ) async {
      final originalForm = PlatformEnvironmentService.formFactor;
      PlatformEnvironmentService.setFormFactorForTesting(
        AppDeviceFormFactor.desktop,
      );
      addTearDown(
        () => PlatformEnvironmentService.setFormFactorForTesting(originalForm),
      );
      configureViewport(tester, const Size(1280, 860));

      final fullscreen = ValueNotifier<bool>(false);
      final pip = ValueNotifier<bool>(false);
      addTearDown(fullscreen.dispose);
      addTearDown(pip.dispose);

      for (final brightness in [Brightness.dark, Brightness.light]) {
        final shotKey = GlobalKey();
        var selected = MediaKind.anime;

        await tester.pumpWidget(
          RepaintBoundary(
            key: shotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _smokeTheme(brightness: brightness),
              builder: (context, child) => DesktopWindowFrame(
                enabled: true,
                actions: _noopDesktopWindowActions(),
                fullscreenListenable: fullscreen,
                pipListenable: pip,
                enableSystemMenu: true,
                child: child ?? const SizedBox.shrink(),
              ),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => _buildCinemaShowcaseBody(
                    selectedKind: selected,
                    onSelectKind: (k) => setState(() => selected = k),
                    compact: false,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);
        for (final kind in MediaKind.values) {
          expect(
            find.descendant(
              of: find.byType(MediaChannelBar),
              matching: find.text(kind.label),
            ),
            findsOneWidget,
          );
        }

        if (brightness == Brightness.dark) {
          await _exportScreenshotIfEnabled(
            tester,
            shotKey,
            'redesign_desktop_dark_home_1280x860.png',
          );
        } else {
          await _exportScreenshotIfEnabled(
            tester,
            shotKey,
            'redesign_desktop_light_home_1280x860.png',
          );
        }
      }
    });

    testWidgets('手机窄屏端（360×800）八大频道紧凑双排、海报双列与播控条在暗色/浅色下零溢出', (
      tester,
    ) async {
      final originalForm = PlatformEnvironmentService.formFactor;
      PlatformEnvironmentService.setFormFactorForTesting(
        AppDeviceFormFactor.handheld,
      );
      addTearDown(
        () => PlatformEnvironmentService.setFormFactorForTesting(originalForm),
      );
      configureViewport(tester, const Size(360, 800));

      for (final brightness in [Brightness.dark, Brightness.light]) {
        final shotKey = GlobalKey();
        var selected = MediaKind.tv;

        await tester.pumpWidget(
          RepaintBoundary(
            key: shotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _smokeTheme(brightness: brightness),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => _buildCinemaShowcaseBody(
                    selectedKind: selected,
                    onSelectKind: (k) => setState(() => selected = k),
                    compact: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);
        for (final kind in MediaKind.values) {
          expect(
            find
                .descendant(
                  of: find.byType(MediaChannelBar),
                  matching: find.text(kind.label),
                )
                .hitTestable(),
            findsOneWidget,
          );
        }

        if (brightness == Brightness.dark) {
          await _exportScreenshotIfEnabled(
            tester,
            shotKey,
            'redesign_mobile_dark_home_360x800.png',
          );
        }
      }
    });

    testWidgets('Android TV 端（960×540）10-foot 大屏遥控焦点光环与八大频道在暗色/浅色下零溢出', (
      tester,
    ) async {
      final originalForm = PlatformEnvironmentService.formFactor;
      PlatformEnvironmentService.setFormFactorForTesting(
        AppDeviceFormFactor.television,
      );
      addTearDown(
        () => PlatformEnvironmentService.setFormFactorForTesting(originalForm),
      );
      configureViewport(tester, const Size(960, 540));

      for (final brightness in [Brightness.dark, Brightness.light]) {
        final shotKey = GlobalKey();
        var selected = MediaKind.movie;

        await tester.pumpWidget(
          RepaintBoundary(
            key: shotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _smokeTheme(brightness: brightness),
              home: TvApplicationScope(
                child: Scaffold(
                  body: StatefulBuilder(
                    builder: (context, setState) => _buildCinemaShowcaseBody(
                      selectedKind: selected,
                      onSelectKind: (k) => setState(() => selected = k),
                      compact: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final movieDetector = find.descendant(
          of: find.widgetWithText(TvAction, '电影'),
          matching: find.byType(FocusableActionDetector),
        );
        tester
            .widget<FocusableActionDetector>(movieDetector)
            .focusNode!
            .requestFocus();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);

        if (brightness == Brightness.dark) {
          await _exportScreenshotIfEnabled(
            tester,
            shotKey,
            'redesign_tv_dark_home_960x540.png',
          );
        }
      }
    });
  });

  group('四大特色频道（直播、赛事直播、F1、红果短剧）三端自适应零溢出冒烟', () {
    testWidgets('电视直播与体育赛事直播在桌面（1280×860）、手机（360×800）与 TV（960×540）渲染零异常', (
      tester,
    ) async {
      late LiveSourceService liveService;
      late SportsLiveSourceService sportsSourceService;
      late SportsLiveScheduleService sportsScheduleService;

      await tester.runAsync(() async {
        await liveSourcesBox.clear();
        await liveStateBox.clear();
        final liveRepo = LiveRepository(
          sourcesBox: liveSourcesBox,
          stateBox: liveStateBox,
        );
        await liveRepo.init(forceReinit: true);
        await liveRepo.setEpgEnabled(false);
        for (final s in liveRepo.subscriptions.toList()) {
          await liveRepo.removeSubscription(s.id);
        }
        liveService = LiveSourceService(
          repository: liveRepo,
          epgService: LiveEpgService(repository: liveRepo),
        );
        await liveService.importLocalPlaylist(
          name: '广播看台源',
          format: LivePlaylistFormat.m3u,
          content: '''
#EXTM3U
#EXTINF:-1 group-title="央视频道",CCTV-1 综合高清
https://example.com/cctv1.m3u8
#EXTINF:-1 group-title="央视频道",CCTV-5+ 体育赛事
https://example.com/cctv5p.m3u8
#EXTINF:-1 group-title="卫视频道",东方卫视 4K
https://example.com/dftv.m3u8
''',
        );
        liveService.loadFromCache();

        await sportsSourcesBox.clear();
        await sportsStateBox.clear();
        final sportsRepo = SportsLiveRepository(
          sourcesBox: sportsSourcesBox,
          stateBox: sportsStateBox,
        );
        await sportsRepo.init(forceReinit: true);
        for (final s in sportsRepo.subscriptions.toList()) {
          await sportsRepo.removeSubscription(s.id);
        }
        sportsSourceService = SportsLiveSourceService(
          repository: sportsRepo,
          textFetcher: (_) async => '',
        );
        await sportsSourceService.importLocalPlaylist(
          name: '赛事转播源',
          format: LivePlaylistFormat.m3u,
          content: '''
#EXTM3U
#EXTINF:-1 group-title="Live Events",[NBA] Celtics vs. Knicks 1
https://example.com/nba.m3u8
#EXTINF:-1 group-title="Sports TV",五星体育 HD
https://example.com/wxty.m3u8
''',
        );
        sportsSourceService.loadFromCache();

        sportsScheduleService = SportsLiveScheduleService(
          repository: sportsRepo,
          textFetcher: (url) async {
            if (url.contains('nba/scoreboard')) {
              return jsonEncode({
                'events': [
                  {
                    'id': '101',
                    'date': '2026-12-12T03:00Z',
                    'competitions': [
                      {
                        'status': {
                          'type': {'state': 'in', 'shortDetail': 'Q4 02:15'},
                        },
                        'competitors': [
                          {
                            'homeAway': 'home',
                            'score': '108',
                            'team': {'shortDisplayName': 'Knicks'},
                          },
                          {
                            'homeAway': 'away',
                            'score': '105',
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
        await sportsScheduleService.refreshAll();
      });

      addTearDown(() {
        liveService.dispose();
        sportsSourceService.dispose();
        sportsScheduleService.dispose();
      });

      for (final spec in [
        (const Size(1280, 860), AppDeviceFormFactor.desktop),
        (const Size(360, 800), AppDeviceFormFactor.handheld),
        (const Size(960, 540), AppDeviceFormFactor.television),
      ]) {
        final prevForm = PlatformEnvironmentService.formFactor;
        PlatformEnvironmentService.setFormFactorForTesting(spec.$2);
        tester.view.physicalSize = spec.$1;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _smokeTheme(brightness: Brightness.dark),
            home: Scaffold(body: LiveBrowsePage(sourceService: liveService)),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);

        final sportsShotKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: sportsShotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _smokeTheme(brightness: Brightness.dark),
              home: Scaffold(
                body: SportsLiveBrowsePage(
                  sourceService: sportsSourceService,
                  scheduleService: sportsScheduleService,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);

        if (spec.$2 == AppDeviceFormFactor.desktop) {
          await _exportScreenshotIfEnabled(
            tester,
            sportsShotKey,
            'redesign_desktop_sports_live_1280x860.png',
          );
        }

        PlatformEnvironmentService.setFormFactorForTesting(prevForm);
      }
      tester.view.reset();
    });

    testWidgets('F1 遥测专区与红果短剧竖屏大厅在三端尺寸下渲染零异常', (tester) async {
      late F1LiveService f1Live;
      late F1ReplayService f1Replay;
      late F1ScheduleService f1Schedule;
      late HongguoCatalogService dramaCatalog;
      late ShortDramaSourceService dramaSource;

      await tester.runAsync(() async {
        await f1SourcesBox.clear();
        await f1StateBox.clear();
        final f1Repo = F1Repository(
          sourcesBox: f1SourcesBox,
          stateBox: f1StateBox,
        );
        await f1Repo.init(forceReinit: true);
        for (final sub in f1Repo.subscriptions) {
          await f1Repo.upsertSubscription(
            sub.copyWith(lastUpdatedAt: DateTime.now()),
          );
        }
        await f1Repo.savePlaylistCache(
          'kazumi-plus.f1.bestfan',
          '#EXTM3U\n#EXTINF:-1,CCTV-5+ 赛事高清\nhttp://example.com/cctv5p.m3u8\n',
        );
        await f1Repo.savePlaylistCache(
          'kazumi-plus.f1.ccsh',
          '#EXTM3U\n#EXTINF:-1,五星体育 F1 专线\nhttp://example.com/wxty.m3u8\n',
        );
        await f1Repo.saveCachedReplays([
          F1ReplayItem(
            id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, '9001'),
            source: F1ReplaySource.cctv,
            rawId: '9001',
            title: '2026 中国大奖赛 正赛全场回放',
            season: 2026,
            grandPrixName: '中国大奖赛',
            sessionType: F1SessionType.race,
            pageUrl: 'https://sports.cctv.com/2026/03/15/VIDE9001.shtml',
            coverUrl: '',
            durationSeconds: 5600,
            publishedAt: DateTime(2026, 3, 15),
          ),
        ]);
        final year = DateTime.now().year;
        await f1Repo.saveScheduleCache(
          year,
          jsonEncode({
            'MRData': {
              'RaceTable': {
                'season': '$year',
                'Races': [
                  {
                    'season': '$year',
                    'round': '2',
                    'raceName': 'Chinese Grand Prix',
                    'Circuit': {
                      'circuitName': 'Shanghai International Circuit',
                      'Location': {'locality': 'Shanghai', 'country': 'China'},
                    },
                    'date': '$year-03-15',
                    'time': '07:00:00Z',
                  },
                ],
              },
            },
          }),
        );

        f1Live = F1LiveService(
          repository: f1Repo,
          textFetcher: (_) async => '',
        )..loadFromCache();
        f1Replay = F1ReplayService(
          repository: f1Repo,
          httpFetcher: (url, {headers = const {}}) async => (
            statusCode: 200,
            body: '{"list":[]}',
            finalUri: Uri.parse(url),
          ),
        )..loadFromCache();
        f1Schedule = F1ScheduleService(
          repository: f1Repo,
          textFetcher: (_) async => '{}',
        );
        await f1Schedule.ensureSeasonLoaded(year);

        await dramaSourcesBox.clear();
        await dramaStateBox.clear();
        final dramaRepo = ShortDramaRepository(
          sourcesBox: dramaSourcesBox,
          stateBox: dramaStateBox,
        );
        await dramaRepo.init(forceReinit: true);
        dramaCatalog = HongguoCatalogService(
          repository: dramaRepo,
          textFetcher: (_) async => jsonEncode({
            'code': 0,
            'data': {
              'has_more': false,
              'cell_view': {
                'cell_data': [
                  {
                    'video_data': [
                      {
                        'series_id': '2001',
                        'title': '星河烬明录',
                        'episode_cnt': 82,
                        'rec_text': '8600万热度',
                      },
                      {
                        'series_id': '2002',
                        'title': '长安风雪夜归人',
                        'episode_cnt': 68,
                        'rec_text': '6400万热度',
                      },
                      {
                        'series_id': '2003',
                        'title': '重回1998黄金年代',
                        'episode_cnt': 95,
                        'rec_text': '5200万热度',
                      },
                    ],
                  },
                ],
              },
            },
          }),
        );
        dramaSource = ShortDramaSourceService(
          repository: dramaRepo,
          textFetcher: (_) async => jsonEncode({'list': const []}),
        );
        await dramaCatalog.ensureBoardLoaded(HongguoBoard.hotPlay);
        await dramaSource.ensureLatestLoaded(ShortDramaCategory.all);
      });

      addTearDown(() {
        f1Live.dispose();
        f1Replay.dispose();
        f1Schedule.dispose();
        dramaCatalog.dispose();
        dramaSource.dispose();
      });

      for (final spec in [
        (const Size(1280, 860), AppDeviceFormFactor.desktop),
        (const Size(360, 800), AppDeviceFormFactor.handheld),
        (const Size(960, 540), AppDeviceFormFactor.television),
      ]) {
        final prevForm = PlatformEnvironmentService.formFactor;
        PlatformEnvironmentService.setFormFactorForTesting(spec.$2);
        tester.view.physicalSize = spec.$1;
        tester.view.devicePixelRatio = 1.0;

        final f1ShotKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: f1ShotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _smokeTheme(brightness: Brightness.dark),
              home: Scaffold(
                body: F1BrowsePage(
                  liveService: f1Live,
                  replayService: f1Replay,
                  scheduleService: f1Schedule,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);

        if (spec.$2 == AppDeviceFormFactor.desktop) {
          await _exportScreenshotIfEnabled(
            tester,
            f1ShotKey,
            'redesign_desktop_f1_telemetry_1280x860.png',
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _smokeTheme(brightness: Brightness.dark),
            home: Scaffold(
              body: ShortDramaBrowsePage(
                catalogService: dramaCatalog,
                sourceService: dramaSource,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);

        PlatformEnvironmentService.setFormFactorForTesting(prevForm);
      }
      tester.view.reset();
    });
  });

  group('个人空间仪表盘、规则管理/编辑器与关于页三端双主题零溢出冒烟', () {
    testWidgets('MySpaceView、PluginViewPage、PluginEditorPage 与 AboutPage 三端零异常', (
      tester,
    ) async {
      final sportsJson = await rootBundle.loadString(
        'assets/plugins/modu-sports.json',
      );
      final sportsRule =
          Plugin.fromJson(jsonDecode(sportsJson) as Map<String, dynamic>)
            ..name = '体育纪录精选源';
      final animeRule = Plugin.fromTemplate()..name = '番剧聚合源';
      final pluginsController = PluginsController(catalogLoader: () async => []);
      pluginsController.pluginList.addAll([sportsRule, animeRule]);

      final histories = [
        SourceHistory(
          media: MediaSummary(
            ref: MediaRef.source(
              kind: MediaKind.movie,
              id: 'm1',
              ruleId: 'source-a',
            ),
            title: '沙丘2：瀚海回响',
            detailSource: 'm1',
          ),
          roadId: 'main',
          episodeId: 'ep:1',
          episodeTitle: 'IMAX 正片',
          positionMs: 3600000,
          durationMs: 7200000,
          updatedAt: DateTime(2026, 12, 10),
        ),
        SourceHistory(
          media: MediaSummary(
            ref: MediaRef.source(
              kind: MediaKind.sports,
              id: 's1',
              ruleId: 'source-b',
            ),
            title: '一级方程式：疾速争胜',
            detailSource: 's1',
          ),
          roadId: 'main',
          episodeId: 'ep:2',
          episodeTitle: '第 2 集',
          positionMs: 1200000,
          durationMs: 2400000,
          updatedAt: DateTime(2026, 12, 12),
        ),
      ];

      for (final spec in [
        (
          const Size(1280, 860),
          AppDeviceFormFactor.desktop,
          Brightness.dark,
        ),
        (
          const Size(360, 800),
          AppDeviceFormFactor.handheld,
          Brightness.light,
        ),
        (
          const Size(960, 540),
          AppDeviceFormFactor.television,
          Brightness.dark,
        ),
      ]) {
        final prevForm = PlatformEnvironmentService.formFactor;
        PlatformEnvironmentService.setFormFactorForTesting(spec.$2);
        tester.view.physicalSize = spec.$1;
        tester.view.devicePixelRatio = 1.0;

        final hubShotKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: hubShotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _smokeTheme(brightness: spec.$3),
              home: Scaffold(
                body: MySpaceView(
                  stats: const WatchStats(
                    watchedBangumiCount: 16,
                    watchedEpisodeCount: 142,
                    downloadTaskCount: 4,
                  ),
                  sourceHistories: histories,
                  onOpen: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(BackdropFilter), findsNothing);

        if (spec.$2 == AppDeviceFormFactor.desktop) {
          await _exportScreenshotIfEnabled(
            tester,
            hubShotKey,
            'redesign_desktop_my_space_1280x860.png',
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _smokeTheme(brightness: spec.$3),
            home: SettingsPaneScope(
              embedded: true,
              showBackButton: false,
              onBack: () {},
              child: PluginViewPage(controller: pluginsController),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _smokeTheme(brightness: spec.$3),
            home: SettingsPaneScope(
              embedded: true,
              showBackButton: false,
              onBack: () {},
              child: PluginEditorPage(
                plugin: sportsRule,
                controller: pluginsController,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _smokeTheme(brightness: spec.$3),
            home: SettingsPaneScope(
              embedded: true,
              showBackButton: false,
              onBack: () {},
              child: AboutPage(onCheckUpdate: () async => false),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        PlatformEnvironmentService.setFormFactorForTesting(prevForm);
      }
      tester.view.reset();
    });
  });
}
