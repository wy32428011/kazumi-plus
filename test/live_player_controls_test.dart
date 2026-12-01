import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_item_panel.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/player/player_transport_bar.dart';
import 'package:kazumi/pages/video/video_fullscreen_controller.dart';
import 'package:kazumi/services/player/audio_controller.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/television/tv_playback_controls.dart';

class _StubLivePresentationContext extends PlayerPresentationContext {
  @override
  PlayerControlsController get controls => _controls;
  final _controls = PlayerControlsController(
    shaderAssetService: ShaderAssetService(),
    audioController: AudioController(),
  );

  @override
  AnimePlayerFeatures? get animeFeatures => null;

  @override
  MediaKind? get mediaKind => MediaKind.live;

  @override
  String? get liveProgramSummary => '新闻联播';

  @override
  String get title => 'CCTV-1 综合';

  @override
  String get src => 'https://example.com/cctv1.m3u8';

  @override
  List<Road> get roadList => [
    Road(
      name: '央视频道',
      data: ['cctv-1', 'cctv-2'],
      identifier: ['CCTV-1 综合', 'CCTV-2 财经'],
    ),
  ];

  @override
  VideoEpisodeSelection get selectedEpisode =>
      const VideoEpisodeSelection(episode: 1, road: 0);

  @override
  VideoEpisodeSelection? get playingEpisode => selectedEpisode;

  @override
  final VideoFullscreenController fullscreen = VideoFullscreenController(
    applyFullscreen: (_) async {},
  );

  @override
  bool isPip = false;

  @override
  bool get loading => false;

  @override
  String? get errorMessage => null;

  @override
  bool get canInteract => true;

  @override
  String get mediaId => 'live:cctv-1';

  @override
  String get sourceName => '测试源';

  @override
  String? get artworkUrl => null;

  @override
  Future<void> changeEpisode(int episode, {int currentRoad = 0, int offset = 0}) async {}

  @override
  Future<void> retry({bool fromBeginning = false}) async {}

  @override
  void onPlaybackTick() {}

  @override
  Widget buildCollectionButton(
    BuildContext context,
    PlayerPanelHold Function() acquirePlayerPanelHold,
  ) => const SizedBox.shrink();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PlayerTransportBar 在直播模式下隐藏进度条并显示直播状态与刷新按钮', (
    tester,
  ) async {
    var reloaded = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: PlayerTransportBar(
            compact: false,
            isLive: true,
            liveIndicator: const Text('直播中 · 新闻联播'),
            reloadButton: IconButton(
              onPressed: () => reloaded = true,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: '重新加载直播',
            ),
            playPause: const IconButton(
              onPressed: null,
              icon: Icon(Icons.pause),
            ),
            nextEpisode: const IconButton(
              onPressed: null,
              icon: Icon(Icons.skip_next),
            ),
            progressBuilder: (_) => ProgressBar(
              progress: Duration.zero,
              total: const Duration(minutes: 10),
            ),
            timeLabel: const Text('00:00 / 10:00'),
            timePlacement: PlayerTimeLabelPlacement.afterPlaybackButtons,
            controls: const SizedBox.shrink(),
            fullscreen: const SizedBox.shrink(),
          ),
        ),
      ),
    );

    expect(find.byType(ProgressBar), findsNothing);
    expect(find.text('00:00 / 10:00'), findsNothing);
    expect(find.text('直播中 · 新闻联播'), findsOneWidget);
    await tester.tap(find.byTooltip('重新加载直播'));
    expect(reloaded, isTrue);
  });

  testWidgets('PlayerItemPanel 直播模式隐藏快进80s、倍速与进度条，保留下一台与频道列表', (
    tester,
  ) async {
    final ctx = _StubLivePresentationContext();
    addTearDown(ctx.controls.dispose);
    final anim = AnimationController(
      vsync: tester,
      duration: Duration.zero,
      value: 1.0,
    );
    addTearDown(anim.dispose);
    final focus = FocusNode();
    addTearDown(focus.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: SizedBox(
            width: 960,
            height: 540,
            child: PlayerItemPanel(
              playerController: ctx.controls,
              videoPageController: ctx,
              fillsWindow: true,
              onBackPressed: () {},
              setPlaybackSpeed: (_) async {},
              showDanmakuSwitch: () {},
              handleFullscreen: () {},
              enterAndroidPictureInPicture: () async {},
              handleScreenShot: () {},
              showScreenshotCandidates: () {},
              onNextEpisode: () {},
              handleProgressBarDragStart: () {},
              handleProgressBarSeek: (_) async {},
              handleSuperResolutionChange: (_) async {},
              panelVisibilityController: anim,
              onToggleSidePanel: () {},
              keyboardFocus: focus,
              acquirePlayerPanelHold: () => PlayerPanelHold(onRelease: () {}),
              onMenuVisibilityChanged: (_) {},
              handleDanmaku: () {},
              skipOP: () {},
              showVideoInfo: () {},
              showSyncPlayPanel: () {},
              pauseForTimedShutdown: () {},
              onReloadLive: () {},
              disableAnimations: true,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(ProgressBar), findsNothing);
    expect(find.text('倍速'), findsNothing);
    expect(find.text('直播'), findsOneWidget);
    expect(find.textContaining('CCTV-1 综合 · 新闻联播'), findsOneWidget);
    expect(find.byTooltip('下一个频道'), findsOneWidget);
    expect(find.byTooltip('频道列表'), findsOneWidget);
    expect(find.byTooltip('重新加载直播'), findsOneWidget);
  });

  testWidgets('TvPlaybackControls 直播模式隐藏进度条与倍速，支持上下键换台且左右键不寻址', (
    tester,
  ) async {
    final overlay = TvPlaybackOverlayController();
    overlay.hideIfVisible();
    addTearDown(overlay.dispose);
    var seekCount = 0;
    (int, int)? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: TvApplicationScope(
          child: Scaffold(
            body: TvPlaybackControls(
              controller: overlay,
              isLive: true,
              liveSubtitle: '新闻联播',
              title: 'CCTV-1 综合',
              position: Duration.zero,
              duration: Duration.zero,
              playing: true,
              rate: 1.0,
              onToggle: () async {},
              onPlay: () async {},
              onPause: () async {},
              onSeek: (_) async => seekCount++,
              onRate: (_) async {},
              onExit: () {},
              onReload: () {},
              roads: const [
                TvPlaybackRoad(
                  name: '央视频道',
                  episodes: ['CCTV-1 综合', 'CCTV-2 财经'],
                ),
              ],
              roadIndex: 0,
              episodeIndex: 0,
              onEpisodeSelected: (r, e) async => selected = (r, e),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );

    // 触发 post-frame 初始焦点绑定
    await tester.pump();

    // 隐藏 HUD 时按右键不触发寻址（若无抽屉回调则仅唤醒 HUD 或忽略寻址）
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(seekCount, 0);

    // 重新收起 HUD 后测试下键换台
    overlay.hideIfVisible();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump();
    expect(selected, (0, 1));

    // 验证控制层 UI 文案
    expect(find.text('直播中'), findsOneWidget);
    expect(find.text('新闻联播'), findsOneWidget);
    expect(find.text('上一台'), findsOneWidget);
    expect(find.text('下一台'), findsOneWidget);
    expect(find.text('频道列表'), findsOneWidget);
    expect(find.text('速度'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // 推进定时器避免测试结束时残留未完成 Timer
    await tester.pump(const Duration(seconds: 6));
  });
}
