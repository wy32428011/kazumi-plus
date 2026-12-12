import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/media_error_widget.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/pages/f1/f1_live_playback_session.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_item.dart';
import 'package:kazumi/pages/player/player_proxy_sheet.dart';
import 'package:kazumi/pages/player/player_quality_sheet.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/video_page_layout.dart';
import 'package:kazumi/pages/video/video_side_panel.dart';
import 'package:kazumi/pages/video/video_system_bars.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/player/audio_controller.dart';
import 'package:kazumi/services/player/pip_utils.dart';
import 'package:kazumi/services/player/timed_shutdown_service.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/television/tv_playback_controls.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/device.dart';
import 'package:mobx/mobx.dart' as mobx;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:window_manager/window_manager.dart';

enum _F1LiveFocusPhase { player, loading, error }

/// F1 直播统一播放页：共用 `PlayerItem` 与线路抽屉，支持侧栏快捷切换 F1 转播台与并发竞速线路。
class F1LivePlayerPage extends StatefulWidget {
  const F1LivePlayerPage({super.key, required this.args});

  final F1LivePlaybackArgs args;

  @override
  State<F1LivePlayerPage> createState() => _F1LivePlayerPageState();
}

class _F1LivePlayerPageState extends State<F1LivePlayerPage>
    with SingleTickerProviderStateMixin, WindowListener {
  final _keyboardFocus = FocusNode(debugLabel: 'F1 live player shortcut scope');
  final _sidePanelKey = GlobalKey<VideoSidePanelState>();
  final _tvOverlay = TvPlaybackOverlayController();
  final _statusFocusScope = FocusScopeNode(debugLabel: 'F1 直播播放状态层');
  final _statusRetryFocus = FocusNode(debugLabel: 'F1 直播播放重试');
  final _statusBackFocus = FocusNode(debugLabel: 'F1 直播播放返回');

  late final F1LiveService _liveService;
  late final F1LivePlaybackSession _session;
  late final bool _disableAnimations;
  late final mobx.ReactionDisposer _pipModeListener;
  late final TabController _tabs;

  LocalHistoryEntry? _desktopPipEntry;
  bool _initialized = false;
  bool _leaving = false;
  bool _canPop = false;
  _F1LiveFocusPhase? _tvFocusPhase;
  int _focusRevision = 0;

  bool get _statusVisible => _session.loading || _session.errorMessage != null;

  void _scheduleTelevisionFocus() {
    if (!PlatformEnvironmentService.isTelevision) return;
    final phase = _session.errorMessage != null
        ? _F1LiveFocusPhase.error
        : _session.loading
        ? _F1LiveFocusPhase.loading
        : _F1LiveFocusPhase.player;
    if (_tvFocusPhase == phase) return;
    _tvFocusPhase = phase;
    final revision = ++_focusRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _leaving ||
          revision != _focusRevision ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      switch (phase) {
        case _F1LiveFocusPhase.error:
          _statusRetryFocus.requestFocus();
        case _F1LiveFocusPhase.loading:
          _statusBackFocus.requestFocus();
        case _F1LiveFocusPhase.player:
          _keyboardFocus.requestFocus();
          _tvOverlay.requestFocus();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    if (isDesktop()) windowManager.addListener(this);
    _disableAnimations = GStorage.getSetting(
      SettingsKeys.playerDisableAnimations,
    );
    _liveService = inject<F1LiveService>();
    _session = F1LivePlaybackSession(
      args: widget.args,
      liveService: _liveService,
      controls: PlayerControlsController(
        shaderAssetService: inject<ShaderAssetService>(),
        audioController: inject<AudioController>(),
      ),
    );
    _tabs = TabController(length: 2, vsync: this);
    _pipModeListener = mobx.reaction<bool>(
      (_) => _session.isPip,
      _syncDesktopPipHistory,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _session.fullscreen.attach(ModalRoute.of(context)!);
    if (isDesktop()) {
      unawaited(
        _session.fullscreen.initializeDesktop(windowManager.isFullScreen),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _session.start();
    });
  }

  @override
  void onWindowEnterFullScreen() =>
      _session.fullscreen.onDesktopFullscreenChanged(true);

  @override
  void onWindowLeaveFullScreen() =>
      _session.fullscreen.onDesktopFullscreenChanged(false);

  void _syncDesktopPipHistory(bool isPip) {
    if (!isDesktop() || !mounted) return;
    if (isPip && _desktopPipEntry == null) {
      _desktopPipEntry = LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          _desktopPipEntry = null;
          if (_session.isPip) {
            _session.isPip = false;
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

  Future<void> _changeChannel(
    int episode, {
    int currentRoad = 0,
    int offset = 0,
  }) async {
    _sidePanelKey.currentState?.close();
    await _session.changeEpisode(
      episode,
      currentRoad: currentRoad,
      offset: offset,
    );
  }

  Future<void> _back() async {
    if (_leaving) return;
    if (PlatformEnvironmentService.isTelevision &&
        !_statusVisible &&
        _tvOverlay.hideIfVisible()) {
      return;
    }
    if (isDesktop() && _session.isPip) {
      _desktopPipEntry?.remove();
      return;
    }
    if (_session.isFullscreen) {
      await _session.fullscreen.setFullscreen(false);
      return;
    }
    _leaving = true;
    await _session.close();
    if (!mounted) return;
    setState(() => _canPop = true);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    await Navigator.of(context).maybePop();
  }

  void _pauseForTimedShutdown() => unawaited(_session.controls.pause());

  @override
  void dispose() {
    if (isDesktop()) windowManager.removeListener(this);
    _pipModeListener();
    _desktopPipEntry?.remove();
    _desktopPipEntry = null;
    _tvOverlay.dispose();
    _statusRetryFocus.dispose();
    _statusBackFocus.dispose();
    _statusFocusScope.dispose();
    _keyboardFocus.dispose();
    _tabs.dispose();
    TimedShutdownService().cancel();
    if (!isDesktop()) {
      unawaited(
        ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness(),
      );
    }
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) => Observer(
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        final fullscreen =
            PlatformEnvironmentService.isTelevision || _session.isFullscreen;
        final channelPanel = _F1BroadcasterSwitchPanel(
          session: _session,
          liveService: _liveService,
          onSelectChannel: (episode) => unawaited(_changeChannel(episode)),
        );
        final sourcePanel = PlayerSourceQualityPanel(
          controller: _session.controls.quality,
          sourceFeatures: _session,
          controlsController: _session.controls,
          embedded: true,
        );
        final panel = ColoredBox(
          color: tokens.canvas,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PlayerContentTabs(
                controller: _tabs,
                onEpisodesSelected: () {},
                showComments: false,
                tabLabels: const ['F1 转播台', '线路与清晰度'],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [channelPanel, sourcePanel],
                ),
              ),
            ],
          ),
        );
        return PopScope(
          canPop: _canPop,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) unawaited(_back());
          },
          child: VideoSystemBars(
            fullscreen: fullscreen,
            isPip: _session.isPip,
            child: Scaffold(
              body: VideoPageLayout(
                fullscreen: fullscreen,
                isPip: _session.isPip,
                playerBuilder: (context, layout) => ColoredBox(
                  color: Colors.black,
                  child: Focus(
                    focusNode: _keyboardFocus,
                    autofocus: true,
                    child: _player(layout),
                  ),
                ),
                tabs: panel,
                sidePanel: PlatformEnvironmentService.isTelevision
                    ? null
                    : VideoSidePanel(
                        key: _sidePanelKey,
                        fullscreen: _session.isFullscreen,
                        disableAnimations: _disableAnimations,
                        onClosed: _keyboardFocus.requestFocus,
                        child: panel,
                      ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _player(VideoPlayerLayout layout) {
    _scheduleTelevisionFocus();
    final covered = PlatformEnvironmentService.isTelevision && _statusVisible;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: covered,
          child: ExcludeSemantics(
            excluding: covered,
            child: PlayerItem(
              playerController: _session.controls,
              videoPageController: _session,
              fillsWindow: layout.fillsWindow,
              onToggleSidePanel: layout.hasSidePanel
                  ? () => _sidePanelKey.currentState?.toggle()
                  : null,
              changeEpisode: _changeChannel,
              onBackPressed: () => unawaited(_back()),
              keyboardFocus: _keyboardFocus,
              pauseForTimedShutdown: _pauseForTimedShutdown,
              disableAnimations: _disableAnimations,
              tvOverlay: _tvOverlay,
            ),
          ),
        ),
        if (_session.loading || _session.errorMessage != null)
          _statusOverlay(layout),
      ],
    );
  }

  Widget _statusOverlay(VideoPlayerLayout layout) {
    final tokens = KazumiThemeTokens.dark;
    final current = _session.currentChannel;
    final overlay = ColoredBox(
      color: const Color(0xF2080A0F),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 64, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_session.errorMessage != null) ...[
                    MediaErrorWidget(
                      title: '${current?.name ?? 'F1 直播'} 暂时无法连接',
                      errMsg: _session.errorMessage!,
                      icon: Icons.sports_motorsports_outlined,
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          focusNode: _statusRetryFocus,
                          onPressed: () => unawaited(_session.retry()),
                          icon: const Icon(Icons.refresh),
                          label: const Text('重试'),
                        ),
                        if (_session.sourceOptions.length > 1)
                          OutlinedButton.icon(
                            onPressed: () => unawaited(
                              showPlayerQualitySheet(
                                context,
                                _session.controls.quality,
                                sourceFeatures: _session,
                                controlsController: _session.controls,
                              ),
                            ),
                            icon: const Icon(Icons.swap_horiz_rounded),
                            label: const Text('切换线路'),
                          ),
                        PlayerProxyQuickActionButton(
                          videoUrl: _session.controls.videoUrl.isNotEmpty
                              ? _session.controls.videoUrl
                              : _session.src,
                          sourceName: _session.sourceName,
                          onRetry: () => _session.retry(),
                        ),
                      ],
                    ),
                  ] else ...[
                    LoadingIndicator(color: tokens.accent),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface2,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: tokens.hairline),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.speed_rounded,
                            size: 16,
                            color: tokens.accent,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              '正在测速优选 ${current?.name ?? 'F1 直播信号'} · ${_session.currentSourceLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: EmbeddedNativeControlArea(
              requireOffset: !_session.isFullscreen,
              child: Row(
                children: [
                  IconButton(
                    focusNode: _statusBackFocus,
                    onPressed: () => unawaited(_back()),
                    tooltip: '返回',
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                  ),
                  const Expanded(
                    child: dtb.DragToMoveArea(child: SizedBox(height: 40)),
                  ),
                  IconButton(
                    focusNode: _session.errorMessage == null
                        ? _statusRetryFocus
                        : null,
                    onPressed: () => unawaited(_session.retry()),
                    tooltip: '重试',
                    icon: const Icon(Icons.refresh, color: Colors.white),
                  ),
                  if (layout.hasSidePanel)
                    IconButton(
                      onPressed: () => _sidePanelKey.currentState?.toggle(),
                      tooltip: '频道列表',
                      icon: const Icon(
                        Icons.menu_open_rounded,
                        color: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    return PlatformEnvironmentService.isTelevision
        ? FocusScope(node: _statusFocusScope, child: overlay)
        : overlay;
  }
}

class _F1BroadcasterSwitchPanel extends StatelessWidget {
  const _F1BroadcasterSwitchPanel({
    required this.session,
    required this.liveService,
    required this.onSelectChannel,
  });

  final F1LivePlaybackSession session;
  final F1LiveService liveService;
  final void Function(int episodeOneBased) onSelectChannel;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final roads = session.roadList;
    if (roads.isEmpty || roads.first.data.isEmpty) {
      return Center(
        child: Text(
          '暂无可用 F1 转播频道',
          style: TextStyle(color: tokens.textSecondary),
        ),
      );
    }
    final road = roads.first;
    final selected = session.selectedEpisode;

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      itemCount: road.data.length,
      itemBuilder: (context, index) {
        final channelId = road.data[index];
        final broadcaster = liveService.broadcasterById(channelId);
        final channel = broadcaster?.channel;
        final isPlaying = selected.episode == index + 1;
        final prog = channel != null
            ? liveService.epgService?.currentProgram(channel)
            : null;
        final subtitle = prog != null && prog.title.isNotEmpty
            ? '正在播出：${prog.title}'
            : '${broadcaster?.roleTag ?? 'F1 转播'} · ${channel?.lines.length ?? 1} 条线路';

        return Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: TvFocusFrame(
            radius: 12,
            child: Material(
              color: isPlaying ? tokens.accentSoft : tokens.surface1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: isPlaying
                      ? tokens.accent.withValues(alpha: 0.75)
                      : tokens.hairline,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                dense: true,
                leading: Container(
                  width: 44,
                  height: 30,
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: tokens.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  child: (channel?.logoUrl.isNotEmpty == true)
                      ? NetworkImgLayer(
                          src: channel!.logoUrl,
                          width: 40,
                          height: 26,
                          fit: BoxFit.contain,
                          borderRadius: BorderRadius.zero,
                        )
                      : Text(
                          'F1',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            color: tokens.accent,
                          ),
                        ),
                ),
                title: Text(
                  road.identifier[index],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: isPlaying ? FontWeight.w700 : FontWeight.w600,
                    color: isPlaying ? tokens.accent : tokens.textPrimary,
                  ),
                ),
                subtitle: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                ),
                trailing: isPlaying
                    ? Icon(
                        Icons.graphic_eq_rounded,
                        size: 18,
                        color: tokens.accent,
                      )
                    : null,
                onTap: () => onSelectChannel(index + 1),
              ),
            ),
          ),
        );
      },
    );
  }
}
