import 'dart:async';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:mobx/mobx.dart' as mobx;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:window_manager/window_manager.dart';

import 'package:kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/media_error_widget.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/download/download_episode_sheet.dart';
import 'package:kazumi/pages/download/download_target.dart';
import 'package:kazumi/pages/history/history_controller.dart';
import 'package:kazumi/pages/player/anime_player_presentation.dart';
import 'package:kazumi/pages/player/episode_comments_sheet.dart';
import 'package:kazumi/pages/player/player_controller.dart';
import 'package:kazumi/pages/player/player_item.dart';
import 'package:kazumi/pages/player/player_quality_sheet.dart';
import 'package:kazumi/pages/video/episode_selection_panel.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/video_controller.dart';
import 'package:kazumi/pages/video/video_page_layout.dart';
import 'package:kazumi/pages/video/video_playback_args.dart';
import 'package:kazumi/pages/video/video_side_panel.dart';
import 'package:kazumi/pages/video/video_system_bars.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/player/pip_utils.dart';
import 'package:kazumi/services/player/timed_shutdown_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_playback_controls.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/device.dart';

class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    required this.args,
    required this.playerController,
    required this.videoPageController,
    required this.historyController,
    required this.downloadController,
  });

  final VideoPlaybackArgs args;
  final PlayerController playerController;
  final VideoPageController videoPageController;
  final HistoryController historyController;
  final DownloadController downloadController;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage>
    with SingleTickerProviderStateMixin, WindowListener {
  PlayerController get playerController => widget.playerController;
  VideoPageController get videoPageController => widget.videoPageController;
  late final AnimePlayerPresentation _presentation = AnimePlayerPresentation(
    controller: playerController,
    video: videoPageController,
    changeEpisode: changeEpisode,
  );
  bool _didInitializePlayback = false;
  bool _isExiting = false;
  bool _tvLeaving = false;
  final _tvOverlay = TvPlaybackOverlayController();
  HistoryController get historyController => widget.historyController;
  DownloadController get downloadController => widget.downloadController;
  late bool playResume;
  bool showDebugLog = false;
  List<String> webviewLogLines = [];
  StreamSubscription<String>? _logSubscription;
  final FocusNode keyboardFocus = FocusNode(
    debugLabel: 'Video player shortcut scope',
  );

  final _episodePanelKey = GlobalKey<EpisodeSelectionPanelState>();
  final _sidePanelKey = GlobalKey<VideoSidePanelState>();
  late TabController tabController;

  late final bool disableAnimations;

  StreamSubscription<SyncPlayChatMessage>? _syncChatSubscription;
  late final mobx.ReactionDisposer _pipModeListener;
  LocalHistoryEntry? _desktopPipEntry;

  static const Duration _offlinePlayerInitDelay = Duration(milliseconds: 400);

  @override
  void initState() {
    super.initState();
    videoPageController.applyPlaybackArgs(widget.args);
    windowManager.addListener(this);

    tabController = TabController(length: 2, vsync: this);

    playResume = GStorage.getSetting(SettingsKeys.playResume);
    disableAnimations = GStorage.getSetting(
      SettingsKeys.playerDisableAnimations,
    );
    _pipModeListener = mobx.reaction<bool>(
      (_) => videoPageController.isPip,
      _syncDesktopPipHistory,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInitializePlayback) {
      return;
    }
    _didInitializePlayback = true;
    videoPageController.fullscreen.attach(ModalRoute.of(context)!);
    if (isDesktop()) {
      unawaited(
        videoPageController.fullscreen.initializeDesktop(
          windowManager.isFullScreen,
        ),
      );
    }
    _initializePlayback();
  }

  void _initializePlayback() {
    if (videoPageController.isOfflineMode) {
      _initOfflineMode();
    } else {
      _initOnlineMode();
    }

    _syncChatSubscription = playerController.syncplay.chatStream.listen((
      event,
    ) {
      final localUsername =
          playerController.syncplay.syncplayController?.username ?? '';
      final String displayText = '${event.username}：${event.message}';

      if (playerController.danmaku.danmakuOn &&
          event.username != localUsername &&
          event.fromRemote) {
        playerController.danmaku.canvasController.addDanmaku(
          DanmakuContentItem(
            displayText,
            color: Colors.orange,
            isColorful: true,
            type: DanmakuItemType.bottom,
            extra: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
    });
  }

  void _initOfflineMode() {
    final identity = videoPageController.currentHistoryIdentity;
    videoPageController.historyOffset = identity == null
        ? 0
        : videoPageController.getHistoryOffsetFor(identity);
    _revealCurrentEpisode();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(_offlinePlayerInitDelay);
      if (!mounted) {
        return;
      }

      await changeEpisode(
        videoPageController.selectedEpisode.episode,
        currentRoad: videoPageController.selectedEpisode.road,
        offset: videoPageController.historyOffset,
      );
    });
  }

  void _initOnlineMode() {
    videoPageController.historyOffset = 0;

    var progress = historyController.lastWatching(
      videoPageController.bangumiItem,
      videoPageController.currentPlugin.name,
    );
    if (progress != null) {
      if (videoPageController.roadList.length > progress.road) {
        if (videoPageController.roadList[progress.road].data.length >=
            progress.episode) {
          videoPageController.resetEpisodeState(
            episode: progress.episode,
            road: progress.road,
          );
          if (playResume) {
            videoPageController.historyOffset = progress.progress.inSeconds;
          }
        }
      }
    }
    _revealCurrentEpisode();

    _logSubscription = videoPageController.logStream.listen((log) {
      if (mounted) {
        setState(() {
          webviewLogLines.add(log);
          if (webviewLogLines.length > 100) {
            webviewLogLines.removeAt(0);
          }
        });
      }
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      changeEpisode(
        videoPageController.selectedEpisode.episode,
        currentRoad: videoPageController.selectedEpisode.road,
        offset: videoPageController.historyOffset,
      );
    });
  }

  @override
  void dispose() {
    _tvOverlay.dispose();
    try {
      windowManager.removeListener(this);
    } catch (_) {}
    try {
      _syncChatSubscription?.cancel();
    } catch (_) {}
    try {
      _logSubscription?.cancel();
    } catch (_) {}
    _pipModeListener();
    _desktopPipEntry?.remove();
    _desktopPipEntry = null;
    if (!isDesktop()) {
      try {
        ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
      } catch (_) {}
    }
    unawaited(videoPageController.fullscreen.close());
    _presentation.dispose();
    keyboardFocus.dispose();
    tabController.dispose();
    TimedShutdownService().cancel();
    super.dispose();
  }

  @override
  void onWindowEnterFullScreen() {
    videoPageController.fullscreen.onDesktopFullscreenChanged(true);
  }

  @override
  void onWindowLeaveFullScreen() {
    videoPageController.fullscreen.onDesktopFullscreenChanged(false);
  }

  void _toggleDebugConsole() {
    setState(() {
      showDebugLog = !showDebugLog;
    });
  }

  Future<void> changeEpisode(
    int episode, {
    int currentRoad = 0,
    int offset = 0,
  }) async {
    if (!mounted || _isExiting) {
      return;
    }
    setState(() {
      webviewLogLines.clear();
      showDebugLog = false;
    });
    await videoPageController.changeEpisode(
      episode,
      currentRoad: currentRoad,
      offset: offset,
      playerController: playerController,
    );
  }

  void _revealCurrentEpisode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _episodePanelKey.currentState?.revealCurrentEpisode();
    });
  }

  void _toggleSidePanel() => _sidePanelKey.currentState?.toggle();

  void _closeSidePanel() => _sidePanelKey.currentState?.close();

  // Only desktop PiP participates in local navigation.
  void _syncDesktopPipHistory(bool isPip) {
    if (!isDesktop()) return;
    if (isPip && _desktopPipEntry == null) {
      _desktopPipEntry = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          _desktopPipEntry = null;
          if (videoPageController.isPip) {
            videoPageController.isPip = false;
            unawaited(PipUtils.exitDesktopPIPWindow());
          }
        },
      );
      ModalRoute.of(context)!.addLocalHistoryEntry(_desktopPipEntry!);
    } else if (!isPip) {
      _desktopPipEntry?.remove();
      _desktopPipEntry = null;
    }
  }

  void _onBackPressed() {
    if (PlatformEnvironmentService.isTelevision) {
      unawaited(_exitTelevisionPlayer());
      return;
    }
    unawaited(Navigator.of(context).maybePop());
  }

  Future<void> _exitTelevisionPlayer() async {
    if (_tvLeaving || !mounted) return;
    setState(() => _tvLeaving = true);
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await Navigator.of(context).maybePop();
  }

  void pauseForTimedShutdown() {
    if (playerController.playback.playing) {
      playerController.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !PlatformEnvironmentService.isTelevision || _tvLeaving,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop && PlatformEnvironmentService.isTelevision) {
          if (!_tvOverlay.hideIfVisible()) unawaited(_exitTelevisionPlayer());
          return;
        }
        if (didPop) {
          setState(() => _isExiting = true);
          playerController.beginShutdown();
        }
      },
      child: Observer(
        builder: (context) {
          final bool isPip = videoPageController.isPip;
          return VideoSystemBars(
            fullscreen:
                PlatformEnvironmentService.isTelevision ||
                videoPageController.isFullscreen,
            isPip: isPip,
            child: Scaffold(
              body: VideoPageLayout(
                fullscreen:
                    PlatformEnvironmentService.isTelevision ||
                    videoPageController.isFullscreen,
                isPip: isPip,
                playerBuilder: (context, layout) => ColoredBox(
                  color: Colors.black,
                  child: Focus(
                    focusNode: keyboardFocus,
                    autofocus: true,
                    // Cleanup resets loading while the route is still visible.
                    child: _isExiting
                        ? const SizedBox.expand()
                        : Observer(builder: (_) => _buildPlayerBody(layout)),
                  ),
                ),
                tabs: tabBody,
                sidePanel: PlatformEnvironmentService.isTelevision
                    ? null
                    : VideoSidePanel(
                        key: _sidePanelKey,
                        fullscreen: videoPageController.isFullscreen,
                        disableAnimations: disableAnimations,
                        onOpened: _revealCurrentEpisode,
                        onClosed: keyboardFocus.requestFocus,
                        child: tabBody,
                      ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildOverlayIconButton({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
    bool active = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: active ? const Color(0x2EE5B45B) : const Color(0xCC11151F),
          shape: BoxShape.circle,
          border: Border.all(
            color: active ? const Color(0xFFE5B45B) : const Color(0xFF2A3242),
          ),
        ),
        child: IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: tooltip,
          icon: Icon(
            icon,
            size: 19,
            color: active ? const Color(0xFFE5B45B) : Colors.white,
          ),
          onPressed: onPressed,
        ),
      ),
    );
  }

  Widget _buildPlayerBody(VideoPlayerLayout layout) {
    final bool playerLoading = playerController.playback.loading;
    return Stack(
      children: [
        Positioned.fill(
          child: PlayerItem(
            tvOverlay: _tvOverlay,
            fillsWindow: layout.fillsWindow,
            playerController: playerController.controls,
            videoPageController: _presentation,
            onToggleSidePanel: layout.hasSidePanel ? _toggleSidePanel : null,
            changeEpisode: changeEpisode,
            onBackPressed: _onBackPressed,
            keyboardFocus: keyboardFocus,
            disableAnimations: disableAnimations,
            pauseForTimedShutdown: pauseForTimedShutdown,
          ),
        ),
        if (videoPageController.loading ||
            playerLoading ||
            videoPageController.errorMessage != null)
          Positioned.fill(
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.center,
                        radius: 1.1,
                        colors: [Color(0xFF121620), Color(0xFF06080C)],
                      ),
                    ),
                    child: Observer(
                      builder: (context) {
                        final errorMessage = videoPageController.errorMessage;
                        if (errorMessage != null) {
                          return MediaErrorWidget(
                            title: '暂时无法播放',
                            errMsg: errorMessage,
                            icon: Icons.videocam_off_outlined,
                          );
                        }
                        final sourceName =
                            videoPageController.currentPlugin.name;
                        return Center(
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 320),
                            margin: const EdgeInsets.symmetric(horizontal: 20),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 18,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xE8131722),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: const Color(0xFF283040),
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x78000000),
                                  blurRadius: 24,
                                  offset: Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const LoadingIndicator(
                                  color: Color(0xFFE5B45B),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  videoPageController.loading
                                      ? '视频资源解析中'
                                      : '视频资源解析成功, 播放器加载中',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFF4F6FA),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (sourceName.trim().isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x24E5B45B),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: const Color(0x66E5B45B),
                                      ),
                                    ),
                                    child: Text(
                                      videoPageController.isOfflineMode
                                          ? '离线缓存'
                                          : '线路源 · $sourceName',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFFE5B45B),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Visibility(
                  visible:
                      (videoPageController.loading || playerLoading) &&
                      showDebugLog,
                  child: Positioned.fill(
                    child: ColoredBox(
                      color: const Color(0xF2080A10),
                      child: SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 52, 18, 16),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xFF11151E),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: const Color(0xFF283040),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  decoration: const BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        color: Color(0xFF283040),
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.terminal_rounded,
                                        size: 15,
                                        color: Color(0xFFE5B45B),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '嗅探与解析调试日志（${webviewLogLines.length}）',
                                        style: const TextStyle(
                                          color: Color(0xFFE5B45B),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: webviewLogLines.isEmpty
                                      ? const Center(
                                          child: Text(
                                            '等待解析日志输出…',
                                            style: TextStyle(
                                              color: Color(0xFF6C7585),
                                              fontSize: 12,
                                            ),
                                          ),
                                        )
                                      : ListView.builder(
                                          padding: const EdgeInsets.all(12),
                                          itemCount: webviewLogLines.length,
                                          itemBuilder: (context, index) {
                                            return Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 2,
                                                  ),
                                              child: Text(
                                                webviewLogLines[index],
                                                style: const TextStyle(
                                                  color: Color(0xFFD1D7E2),
                                                  fontSize: 11.5,
                                                  fontFamily: 'monospace',
                                                  height: 1.4,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: EmbeddedNativeControlArea(
                    requireOffset: !videoPageController.isFullscreen,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          _buildOverlayIconButton(
                            icon: Icons.arrow_back_rounded,
                            tooltip: '返回',
                            onPressed: _onBackPressed,
                          ),
                          const Expanded(
                            child: dtb.DragToMoveArea(
                              child: SizedBox(height: 40),
                            ),
                          ),
                          if (_presentation.sourceSwitchingFeatures != null)
                            _buildOverlayIconButton(
                              tooltip: '切换片源与清晰度',
                              icon: Icons.swap_horiz_rounded,
                              onPressed: () => showPlayerQualitySheet(
                                context,
                                playerController.controls.quality,
                                sourceFeatures:
                                    _presentation.sourceSwitchingFeatures,
                                controlsController: playerController.controls,
                              ),
                            ),
                          _buildOverlayIconButton(
                            tooltip: '重新解析',
                            icon: Icons.refresh_rounded,
                            onPressed: () {
                              changeEpisode(
                                videoPageController.selectedEpisode.episode,
                                currentRoad:
                                    videoPageController.selectedEpisode.road,
                              );
                            },
                          ),
                          if (layout.hasSidePanel)
                            _buildOverlayIconButton(
                              tooltip: '选集面板',
                              icon: Icons.menu_open_rounded,
                              onPressed: _toggleSidePanel,
                            ),
                          _buildOverlayIconButton(
                            tooltip: '解析日志',
                            icon: showDebugLog
                                ? Icons.bug_report_rounded
                                : Icons.bug_report_outlined,
                            active: showDebugLog,
                            onPressed: _toggleDebugConsole,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget get episodePanel => Observer(
    builder: (context) {
      final downloads = <String, DownloadEpisode>{};
      if (!videoPageController.isOfflineMode) {
        for (final record in downloadController.records) {
          if (record.bangumiId != videoPageController.bangumiItem.id ||
              record.pluginName != videoPageController.currentPlugin.name) {
            continue;
          }
          for (final episode in record.episodes.values) {
            if (episode.episodePageUrl.isNotEmpty) {
              downloads[episode.episodePageUrl] = episode;
            } else if (episode.road >= 0 &&
                episode.road < videoPageController.roadList.length) {
              // Older records have no URL; only match within their own road.
              final urls = videoPageController.roadList[episode.road].data;
              if (episode.episodeNumber > 0 &&
                  episode.episodeNumber <= urls.length) {
                downloads[urls[episode.episodeNumber - 1]] = episode;
              }
            }
          }
        }
      }
      return EpisodeSelectionPanel(
        key: _episodePanelKey,
        title: videoPageController.title,
        roads: videoPageController.roadList,
        selectedRoad: videoPageController.selectedEpisode.road,
        selectedEpisode: videoPageController.selectedEpisode.episode,
        downloads: downloads,
        isOffline: videoPageController.isOfflineMode,
        isPlaying:
            playerController.playback.playing &&
            !playerController.playback.loading &&
            !videoPageController.loading,
        disableAnimations: disableAnimations,
        onEpisodeSelected: (episode, road) {
          if (episode == videoPageController.selectedEpisode.episode &&
              road == videoPageController.selectedEpisode.road) {
            return;
          }
          _closeSidePanel();
          changeEpisode(episode, currentRoad: road);
        },
        onDownload: (road) => showAdaptiveBottomSheet<void>(
          context: context,
          builder: (context) => DownloadEpisodeSheet(
            road: road,
            target: DownloadTarget.anime(videoPageController),
          ),
        ),
        onDownloadEpisode: (episode, road) {
          unawaited(
            enqueueVisibleEpisodes(
              target: DownloadTarget.anime(videoPageController),
              road: road,
              episodeNumbers: [episode],
            ),
          );
        },
      );
    },
  );

  Widget get tabBody {
    final tokens = KazumiThemeTokens.of(context);
    final int episodeNum = videoPageController.commentsEpisode;

    return ColoredBox(
      color: tokens.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlayerContentTabs(
            controller: tabController,
            onEpisodesSelected: _revealCurrentEpisode,
          ),
          Expanded(
            child: TabBarView(
              controller: tabController,
              children: [
                episodePanel,
                EpisodeCommentsSheet(
                  episode: episodeNum,
                  selection: videoPageController.selectedEpisode,
                  videoPageController: videoPageController,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
