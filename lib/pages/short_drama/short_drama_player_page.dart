import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/media_error_widget.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_item.dart';
import 'package:kazumi/pages/player/player_proxy_sheet.dart';
import 'package:kazumi/pages/player/player_quality_sheet.dart';
import 'package:kazumi/pages/short_drama/short_drama_playback_session.dart';
import 'package:kazumi/pages/short_drama/short_drama_ui_components.dart';
import 'package:kazumi/pages/video/player_content_tabs.dart';
import 'package:kazumi/pages/video/video_page_layout.dart';
import 'package:kazumi/pages/video/video_side_panel.dart';
import 'package:kazumi/pages/video/video_system_bars.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/player/audio_controller.dart';
import 'package:kazumi/services/player/pip_utils.dart';
import 'package:kazumi/services/player/timed_shutdown_service.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_end_pool.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/television/tv_playback_controls.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/device.dart';
import 'package:mobx/mobx.dart' as mobx;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:window_manager/window_manager.dart';

enum _ShortDramaFocusPhase { player, loading, error }

/// 红果短剧统一播放页：竖屏友好自适应视窗 + 顶/底快捷连播交互栏 + 分段选集与多源热切。
class ShortDramaPlayerPage extends StatefulWidget {
  const ShortDramaPlayerPage({super.key, required this.args});

  final ShortDramaPlaybackArgs args;

  @override
  State<ShortDramaPlayerPage> createState() => _ShortDramaPlayerPageState();
}

class _ShortDramaPlayerPageState extends State<ShortDramaPlayerPage>
    with SingleTickerProviderStateMixin, WindowListener, WidgetsBindingObserver {
  final _keyboardFocus = FocusNode(
    debugLabel: 'ShortDrama player shortcut scope',
  );
  final _sidePanelKey = GlobalKey<VideoSidePanelState>();
  final _tvOverlay = TvPlaybackOverlayController();
  final _statusFocusScope = FocusScopeNode(debugLabel: '短剧播放状态层');
  final _statusRetryFocus = FocusNode(debugLabel: '短剧播放重试');
  final _statusBackFocus = FocusNode(debugLabel: '短剧播放返回');

  late final ShortDramaSourceService _sourceService;
  late final HongguoCatalogService? _catalogService;
  late final ShortDramaPlaybackSession _session;
  late final bool _disableAnimations;
  late final mobx.ReactionDisposer _pipModeListener;
  late final TabController _tabs;

  ShortDramaEndPool? _endPool;
  List<ShortDramaItem> _endRecs = const [];
  String _endWrappedHint = '';

  LocalHistoryEntry? _desktopPipEntry;
  bool _initialized = false;
  bool _leaving = false;
  bool _canPop = false;
  _ShortDramaFocusPhase? _tvFocusPhase;
  int _focusRevision = 0;

  bool get _statusVisible => _session.loading || _session.errorMessage != null;
  bool get _coveredByOverlay => _statusVisible || _session.endCardVisible;

  static HongguoCatalogService? _tryInjectCatalog() {
    try {
      return inject<HongguoCatalogService>();
    } catch (_) {
      return null;
    }
  }

  void _ensureEndPoolReady() {
    if (_endPool != null) return;
    final repo = _sourceService.repository;
    final candidates = <ShortDramaItem>[
      if (_catalogService != null) ...[
        ..._catalogService.itemsFor(HongguoBoard.hotPlay),
        ..._catalogService.itemsFor(HongguoBoard.newRank),
        ..._catalogService.itemsFor(HongguoBoard.comicHot),
      ],
      ..._sourceService.latestItemsFor(ShortDramaCategory.all),
    ];
    _endPool = ShortDramaEndPool.build(
      current: _session.item,
      candidates: candidates,
      isBlocked: (item) => repo.blockedTagReason(item.tags) != null,
    );
    final batch = _endPool!.nextBatch();
    _endRecs = batch.items;
    _endWrappedHint = batch.wrapped ? '推荐已轮完一遍，从头开始' : '';
  }

  void _refreshEndBatch() {
    _ensureEndPoolReady();
    final batch = _endPool!.nextBatch();
    setState(() {
      _endRecs = batch.items;
      _endWrappedHint = batch.wrapped ? '推荐已轮完一遍，从头开始' : '';
    });
  }

  Future<void> _copyDiagnostics() async {
    final text = _session.buildDiagnosticSummary();
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      KazumiDialog.showToast(message: '已复制脱敏播放诊断信息');
    }
  }

  void _scheduleTelevisionFocus() {
    if (!PlatformEnvironmentService.isTelevision) return;
    final phase = _session.errorMessage != null
        ? _ShortDramaFocusPhase.error
        : _session.loading
        ? _ShortDramaFocusPhase.loading
        : _ShortDramaFocusPhase.player;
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
        case _ShortDramaFocusPhase.error:
          _statusRetryFocus.requestFocus();
        case _ShortDramaFocusPhase.loading:
          _statusBackFocus.requestFocus();
        case _ShortDramaFocusPhase.player:
          _keyboardFocus.requestFocus();
          _tvOverlay.requestFocus();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (isDesktop()) windowManager.addListener(this);
    _disableAnimations = GStorage.getSetting(
      SettingsKeys.playerDisableAnimations,
    );
    _sourceService = inject<ShortDramaSourceService>();
    _catalogService = _tryInjectCatalog();
    _session = ShortDramaPlaybackSession(
      args: widget.args,
      sourceService: _sourceService,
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _session.setPageVisible(state == AppLifecycleState.resumed);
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

  Future<void> _changeEpisode(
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
    if (_session.endCardVisible) {
      _session.dismissEndCard();
      return;
    }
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

  /// 手机竖屏下为 9:16 短剧提供更饱满的视窗高度（最多占可用高度 60%，确保下方选集区不溢出）。
  double _portraitAspectRatioFor(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.width >= size.height || size.height <= 0) {
      return 16 / 9;
    }
    final maxPlayerHeight = size.height * 0.60;
    final desiredRatio = size.width / maxPlayerHeight;
    return desiredRatio.clamp(0.62, 16 / 9);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        final episodePanel = _ShortDramaEpisodePanel(
          session: _session,
          onSelectEpisode: (ep) => unawaited(_changeEpisode(ep)),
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
              _ShortDramaTransportBar(
                session: _session,
                onSelectEpisode: (ep) => unawaited(_changeEpisode(ep)),
              ),
              PlayerContentTabs(
                controller: _tabs,
                onEpisodesSelected: () {},
                showComments: false,
                tabLabels: const ['短剧选集', '短剧源与清晰度'],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [episodePanel, sourcePanel],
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
                playerAspectRatio: _portraitAspectRatioFor(context),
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
    final covered = PlatformEnvironmentService.isTelevision && _coveredByOverlay;
    final upcoming = _session.upcomingNext;
    if (_session.endCardVisible) {
      _ensureEndPoolReady();
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!_session.isPip && _session.item.coverUrl.isNotEmpty)
          ShortDramaCoverAmbientBackdrop(
            coverUrl: _session.item.coverUrl,
            disabled: _disableAnimations,
            intensity: 0.2,
          ),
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
              changeEpisode: _changeEpisode,
              onBackPressed: () => unawaited(_back()),
              keyboardFocus: _keyboardFocus,
              pauseForTimedShutdown: _pauseForTimedShutdown,
              disableAnimations: _disableAnimations,
              tvOverlay: _tvOverlay,
            ),
          ),
        ),
        if (upcoming != null && !_statusVisible && !_session.endCardVisible)
          Positioned(
            left: 16,
            right: 16,
            bottom: 64,
            child: Center(
              child: ShortDramaUpcomingBanner(
                upcoming: upcoming,
                onPlayNow: () => unawaited(_session.playNextEpisodeNow()),
                onCancel: _session.cancelAutoAdvance,
              ),
            ),
          ),
        if (_session.endCardVisible && !_statusVisible)
          ShortDramaEndCard(
            title: _session.title,
            totalEpisodes: _session.currentLine?.episodes.length ?? 1,
            recommendations: _endRecs,
            wrappedHint: _endWrappedHint,
            canRefresh: (_endPool?.items.length ?? 0) >
                ShortDramaEndPool.defaultBatchSize,
            onRefreshBatch: _refreshEndBatch,
            onSelectRecommendation: (rec) async {
              if (_leaving) return;
              _leaving = true;
              await _session.close();
              if (!mounted) return;
              setState(() => _canPop = true);
              await WidgetsBinding.instance.endOfFrame;
              if (!mounted) return;
              unawaited(
                context.replace(
                  '/short-drama/detail',
                  arguments: rec,
                ),
              );
            },
            onReplayFirst: () => unawaited(_session.replayFromFirstEpisode()),
            onClose: _session.dismissEndCard,
          ),
        if (_session.loading || _session.errorMessage != null)
          _statusOverlay(layout),
      ],
    );
  }

  Widget _statusOverlay(VideoPlayerLayout layout) {
    final tokens = KazumiThemeTokens.dark;
    final ep = _session.currentEpisode;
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
                      title: '${_session.title} 暂时无法播放',
                      errMsg: _session.errorMessage!,
                      icon: Icons.ondemand_video_rounded,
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
                            label: const Text('切换短剧源'),
                          ),
                        PlayerProxyQuickActionButton(
                          videoUrl: _session.controls.videoUrl.isNotEmpty
                              ? _session.controls.videoUrl
                              : _session.src,
                          sourceName: _session.sourceName,
                          onRetry: () => _session.retry(),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => unawaited(_copyDiagnostics()),
                          icon: const Icon(Icons.content_copy_rounded, size: 17),
                          label: const Text('复制诊断'),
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
                            _session.resolvingWebview
                                ? Icons.travel_explore_rounded
                                : Icons.theaters_rounded,
                            size: 16,
                            color: tokens.accent,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              _session.resolvingWebview
                                  ? '正在通过网页嗅探解析 ${_session.title}${ep != null ? ' · ${ep.title}' : ''} (${_session.currentSourceLabel})…'
                                  : '正在缓冲 ${_session.title}${ep != null ? ' · ${ep.title}' : ''} (${_session.currentSourceLabel})',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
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
                      tooltip: '短剧选集',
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

/// 竖屏友好的短剧播放伴随顶栏：展示当前在播剧集摘要并提供单手「上一集 / 下一集」快捷切集。
class _ShortDramaTransportBar extends StatelessWidget {
  const _ShortDramaTransportBar({
    required this.session,
    required this.onSelectEpisode,
  });

  final ShortDramaPlaybackSession session;
  final void Function(int episodeOneBased) onSelectEpisode;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final line = session.currentLine;
    final eps = line?.episodes ?? const [];
    final currentOneBased = session.selectedEpisode.episode;
    final hasPrev = currentOneBased > 1;
    final hasNext = currentOneBased < eps.length;
    final epLabel = session.currentEpisode?.title ?? '第$currentOneBased集';

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
      decoration: BoxDecoration(
        color: tokens.surface1,
        border: Border(bottom: BorderSide(color: tokens.hairline)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              epLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: tokens.accent,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              session.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
          ),
          if (eps.length > 1) ...[
            _MiniStepButton(
              tokens: tokens,
              icon: Icons.skip_previous_rounded,
              label: '上集',
              onTap: hasPrev ? () => onSelectEpisode(currentOneBased - 1) : null,
            ),
            const SizedBox(width: 6),
            _MiniStepButton(
              tokens: tokens,
              icon: Icons.skip_next_rounded,
              label: '下集',
              highlight: hasNext,
              onTap: hasNext ? () => onSelectEpisode(currentOneBased + 1) : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStepButton extends StatelessWidget {
  const _MiniStepButton({
    required this.tokens,
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlight = false,
  });

  final KazumiThemeTokens tokens;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: highlight && enabled ? tokens.accentSoft : tokens.surface2,
        shape: StadiumBorder(
          side: BorderSide(
            color: highlight && enabled
                ? tokens.accent.withValues(alpha: 0.6)
                : tokens.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 14,
                  color: !enabled
                      ? tokens.textMuted
                      : highlight
                      ? tokens.accent
                      : tokens.textSecondary,
                ),
                const SizedBox(width: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: !enabled
                        ? tokens.textMuted
                        : highlight
                        ? tokens.accent
                        : tokens.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShortDramaEpisodePanel extends StatefulWidget {
  const _ShortDramaEpisodePanel({
    required this.session,
    required this.onSelectEpisode,
  });

  final ShortDramaPlaybackSession session;
  final void Function(int episodeOneBased) onSelectEpisode;

  @override
  State<_ShortDramaEpisodePanel> createState() =>
      _ShortDramaEpisodePanelState();
}

class _ShortDramaEpisodePanelState extends State<_ShortDramaEpisodePanel> {
  static const int _chunkSize = 30;
  int _chunkIndex = 0;
  int _lastFollowedEp = -1;

  void _syncChunkWithSelectedEpisode(int selectedEp, int totalCount) {
    if (totalCount <= 0) {
      _chunkIndex = 0;
      _lastFollowedEp = selectedEp;
      return;
    }
    final chunkCount = (totalCount / _chunkSize).ceil();
    if (_lastFollowedEp != selectedEp) {
      _lastFollowedEp = selectedEp;
      final clamped = (selectedEp - 1).clamp(0, totalCount - 1);
      _chunkIndex = clamped ~/ _chunkSize;
    } else if (_chunkIndex >= chunkCount) {
      _chunkIndex = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final line = widget.session.currentLine;
    final eps = line?.episodes ?? const [];
    if (eps.isEmpty) {
      return Center(
        child: Text(
          '暂无可用选集',
          style: TextStyle(color: tokens.textSecondary),
        ),
      );
    }

    final selectedEp = widget.session.selectedEpisode.episode;
    final chunkCount = (eps.length / _chunkSize).ceil();
    _syncChunkWithSelectedEpisode(selectedEp, eps.length);

    final start = _chunkIndex * _chunkSize;
    final end = (start + _chunkSize).clamp(0, eps.length);
    final visible = eps.sublist(start, end);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 4),
          child: Row(
            children: [
              Icon(Icons.playlist_play_rounded, size: 15, color: tokens.accent),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  [
                    line!.displayName,
                    line.isMergedCollection
                        ? '全集合集（连续播放）'
                        : '共 ${eps.length} 集 · 自动连播',
                    if (line.requiresWebviewSniff) '网页嗅探',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: tokens.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (chunkCount > 1)
          SizedBox(
            height: 38,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: chunkCount,
              itemBuilder: (context, idx) {
                final s = idx * _chunkSize + 1;
                final e = ((idx + 1) * _chunkSize).clamp(1, eps.length);
                final active = idx == _chunkIndex;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('$s–$e'),
                    selected: active,
                    showCheckmark: false,
                    shape: const StadiumBorder(),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: tokens.surface1,
                    selectedColor: tokens.accentSoft,
                    side: BorderSide(
                      color: active
                          ? tokens.accent.withValues(alpha: 0.7)
                          : tokens.hairline,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? tokens.accent : tokens.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    onSelected: (_) => setState(() => _chunkIndex = idx),
                  ),
                );
              },
            ),
          ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 120,
              mainAxisExtent: 42,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemCount: visible.length,
            itemBuilder: (context, i) {
              final ep = visible[i];
              final isPlaying = ep.index == selectedEp;
              return TvFocusFrame(
                radius: 10,
                child: Material(
                  color: isPlaying ? tokens.accentSoft : tokens.surface1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: isPlaying
                          ? tokens.accent.withValues(alpha: 0.75)
                          : tokens.hairline,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => widget.onSelectEpisode(ep.index),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (isPlaying) ...[
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: 13,
                                color: tokens.accent,
                              ),
                              const SizedBox(width: 3),
                            ],
                            Flexible(
                              child: Text(
                                ep.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: isPlaying
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: isPlaying
                                      ? tokens.accent
                                      : tokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
