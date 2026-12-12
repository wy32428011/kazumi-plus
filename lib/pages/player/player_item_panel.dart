import 'dart:async';

import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/bean/widget/play_pause_icon.dart';
import 'package:kazumi/pages/player/controller/player_aspect_ratio.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/pages/player/danmaku_destination_sheet.dart';
import 'package:kazumi/pages/player/player_adjustment_hud.dart';
import 'package:kazumi/pages/player/player_audio_track_sheet.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/player/player_quality_sheet.dart';
import 'package:kazumi/pages/player/player_screenshot_controls.dart';
import 'package:kazumi/pages/player/player_super_resolution_sheet.dart';
import 'package:kazumi/pages/player/player_transport_bar.dart';
import 'package:kazumi/pages/settings/danmaku/danmaku_settings_sheet.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/player/pip_utils.dart';
import 'package:kazumi/services/player/playback_quality.dart';
import 'package:kazumi/services/player/remote.dart';
import 'package:kazumi/services/player/timed_shutdown_service.dart';
import 'package:kazumi/utils/constants.dart';
import 'package:kazumi/utils/format.dart';

/// 播放器 HUD 曜石流光（Obsidian Cinema v2）常量。
///
/// 严禁引入 BackdropFilter / ImageFilter.blur。
class _HudColors {
  static const Color capsuleBg = Color(0xD911151F);
  static const Color hairline = Color(0xFF2A3242);
  static const Color amber = Color(0xFFE5B45B);
  static const Color amberBright = Color(0xFFF3C979);
  static const Color amberSoft = Color(0x28E5B45B);
  static const Color amberBorder = Color(0x80E5B45B);
  static const Color onAmber = Color(0xFF110E08);
  static const Color textPrimary = Color(0xFFF4F6FA);
  static const Color textSecondary = Color(0xFFB4BCC9);
  static const Color textMuted = Color(0xFF7D8696);
  static const Color healthy = Color(0xFF4ADE80);
}

class PlayerItemPanel extends StatefulWidget {
  const PlayerItemPanel({
    super.key,
    required this.playerController,
    required this.videoPageController,
    required this.fillsWindow,
    required this.onBackPressed,
    required this.setPlaybackSpeed,
    required this.showDanmakuSwitch,
    required this.handleFullscreen,
    required this.enterAndroidPictureInPicture,
    required this.handleScreenShot,
    required this.showScreenshotCandidates,
    required this.onNextEpisode,
    required this.handleProgressBarDragStart,
    required this.handleProgressBarSeek,
    required this.handleSuperResolutionChange,
    required this.panelVisibilityController,
    this.onToggleSidePanel,
    required this.keyboardFocus,
    required this.acquirePlayerPanelHold,
    required this.onMenuVisibilityChanged,
    required this.handleDanmaku,
    required this.skipOP,
    required this.showVideoInfo,
    this.showProxyQuickSheet,
    required this.showSyncPlayPanel,
    required this.pauseForTimedShutdown,
    this.onOpenSkipSettings,
    this.onReloadLive,
    this.disableAnimations = false,
  });

  final PlayerControlsController playerController;
  final PlayerPresentationContext videoPageController;
  final bool fillsWindow;
  final VoidCallback onBackPressed;
  final Future<void> Function(double) setPlaybackSpeed;
  final VoidCallback showDanmakuSwitch;
  final VoidCallback? onToggleSidePanel;
  final VoidCallback handleFullscreen;
  final Future<void> Function() enterAndroidPictureInPicture;
  final VoidCallback handleScreenShot;
  final VoidCallback showScreenshotCandidates;
  final VoidCallback handleProgressBarDragStart;
  final Future<void> Function(Duration duration) handleProgressBarSeek;
  final Future<void> Function(SuperResolutionMode mode)
  handleSuperResolutionChange;
  final AnimationController panelVisibilityController;
  final FocusNode keyboardFocus;
  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final ValueChanged<bool> onMenuVisibilityChanged;
  final VoidCallback handleDanmaku;
  final VoidCallback onNextEpisode;
  final VoidCallback skipOP;
  final VoidCallback showVideoInfo;
  final VoidCallback? showProxyQuickSheet;
  final VoidCallback showSyncPlayPanel;
  final VoidCallback pauseForTimedShutdown;
  final VoidCallback? onOpenSkipSettings;
  final VoidCallback? onReloadLive;
  final bool disableAnimations;

  @override
  State<PlayerItemPanel> createState() => _PlayerItemPanelState();
}

class _PlayerItemPanelState extends State<PlayerItemPanel> {
  late final Animation<Offset> _topOffsetAnimation;
  late final Animation<Offset> _bottomOffsetAnimation;
  late final Animation<Offset> _rightOffsetAnimation;
  late final PlayerPresentationContext videoPageController =
      widget.videoPageController;
  late final PlayerControlsController playerController;
  AnimePlayerFeatures? get _anime => videoPageController.animeFeatures;
  PlayerDanmakuFeatures? get _danmaku => videoPageController.danmakuFeatures;
  final TextEditingController textController = TextEditingController();
  final FocusNode textFieldFocus = FocusNode();

  String? _cachedDanmakuColorHex;
  late Widget _cachedDanmakuOnIcon;
  late final Widget _cachedDanmakuOffIcon;
  late final Widget _cachedDanmakuSettingsIcon;

  bool get _desktop => switch (defaultTargetPlatform) {
    TargetPlatform.windows ||
    TargetPlatform.linux ||
    TargetPlatform.macOS => true,
    _ => false,
  };

  static const double _danmakuIconSize = 23.0;
  static const double _loadingIndicatorStrokeWidth = 2.0;

  @override
  void dispose() {
    textController.dispose();
    textFieldFocus.dispose();
    super.dispose();
  }

  Future<void> _submitDanmakuText(String message) async {
    final danmakuFeatures = _danmaku;
    if (danmakuFeatures == null) return;
    textFieldFocus.unfocus();

    if (message.trim().isEmpty) {
      KazumiDialog.showToast(message: '弹幕内容为空');
      return;
    }
    if (message.length > 100) {
      KazumiDialog.showToast(message: '弹幕内容过长');
      return;
    }

    if (_anime == null) {
      widget.keyboardFocus.requestFocus();
      if (!danmakuFeatures.danmaku.hasCanvasController) return;
      danmakuFeatures.danmaku.canvasController.addDanmaku(
        DanmakuContentItem(message, selfSend: true),
      );
      textController.clear();
      return;
    }

    final destination = await showDanmakuDestinationSheet(context);
    if (!mounted || destination == null) {
      return;
    }

    widget.keyboardFocus.requestFocus();
    if (danmakuFeatures.danmaku.danDanmakus.isEmpty &&
        destination != DanmakuDestination.chatRoom) {
      KazumiDialog.showToast(message: '当前剧集不支持弹幕发送的说');
      return;
    }

    if (destination == DanmakuDestination.chatRoom) {
      if (_anime!.controller.syncplay.syncplayRoom.isEmpty) {
        KazumiDialog.showToast(message: '你还没有加入一起看，无法发送聊天室弹幕');
        return;
      }

      final sender =
          _anime!.controller.syncplay.syncplayController?.username ?? '我';
      if (danmakuFeatures.danmaku.hasCanvasController) {
        danmakuFeatures.danmaku.canvasController.addDanmaku(
          DanmakuContentItem(
            '$sender：$message',
            color: Colors.orange,
            isColorful: true,
            type: DanmakuItemType.bottom,
            extra: DateTime.now().millisecondsSinceEpoch,
          ),
        );
      }
      unawaited(_anime!.controller.sendSyncPlayChatMessage(message));
    } else {
      // This provider has no send API; display a local echo.
      if (danmakuFeatures.danmaku.hasCanvasController) {
        danmakuFeatures.danmaku.canvasController.addDanmaku(
          DanmakuContentItem(message, selfSend: true),
        );
      }
    }
    textController.clear();
  }

  Widget get _danmakuTextField {
    return Observer(
      builder: (context) {
        final danmakuOn = _danmaku?.danmaku.danmakuOn ?? false;
        return PlayerPanelHoldFocusRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          child: Container(
            constraints: _desktop
                ? const BoxConstraints(maxWidth: 460, maxHeight: 35)
                : const BoxConstraints(maxHeight: 34),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: TextField(
              focusNode: textFieldFocus,
              style: TextStyle(
                fontSize: _desktop ? 13.5 : 13,
                color: _HudColors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
              cursorColor: _HudColors.amber,
              controller: textController,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                enabled: danmakuOn,
                filled: true,
                fillColor: danmakuOn
                    ? _HudColors.capsuleBg
                    : const Color(0x990E1117),
                floatingLabelBehavior: FloatingLabelBehavior.never,
                hintText: danmakuOn ? '发个友善的弹幕见证当下' : '已关闭弹幕',
                hintStyle: TextStyle(
                  fontSize: _desktop ? 13 : 12.5,
                  color: danmakuOn
                      ? _HudColors.textSecondary
                      : _HudColors.textMuted,
                ),
                alignLabelWithHint: true,
                contentPadding: const EdgeInsets.symmetric(
                  vertical: 7,
                  horizontal: 14,
                ),
                enabledBorder: const OutlineInputBorder(
                  borderSide: BorderSide(color: _HudColors.hairline, width: 1),
                  borderRadius: BorderRadius.all(Radius.circular(999)),
                ),
                disabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(
                    color: _HudColors.hairline.withValues(alpha: 0.55),
                    width: 1,
                  ),
                  borderRadius: const BorderRadius.all(Radius.circular(999)),
                ),
                focusedBorder: const OutlineInputBorder(
                  borderSide: BorderSide(
                    color: _HudColors.amber,
                    width: 1.2,
                  ),
                  borderRadius: BorderRadius.all(Radius.circular(999)),
                ),
                border: const OutlineInputBorder(
                  borderSide: BorderSide(color: _HudColors.hairline, width: 1),
                  borderRadius: BorderRadius.all(Radius.circular(999)),
                ),
                suffixIconConstraints: const BoxConstraints(minWidth: 0),
                suffixIcon: Padding(
                  padding: const EdgeInsets.only(right: 3, top: 3, bottom: 3),
                  child: TextButton(
                    onPressed: danmakuOn
                        ? () {
                            unawaited(_submitDanmakuText(textController.text));
                          }
                        : null,
                    style: TextButton.styleFrom(
                      foregroundColor: danmakuOn
                          ? _HudColors.onAmber
                          : _HudColors.textMuted,
                      backgroundColor: danmakuOn
                          ? _HudColors.amber
                          : const Color(0x55222836),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 0,
                      ),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    child: const Text(
                      '发送',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              onSubmitted: (msg) {
                unawaited(_submitDanmakuText(msg));
              },
              onTapOutside: (_) {
                textFieldFocus.unfocus();
                widget.keyboardFocus.requestFocus();
              },
            ),
          ),
        );
      },
    );
  }

  void _showForwardChange() {
    KazumiDialog.show(
      builder: (context) {
        var input = '';
        return AlertDialog(
          backgroundColor: const Color(0xFF131720),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: _HudColors.hairline),
          ),
          title: const Text(
            '跳过秒数',
            style: TextStyle(
              color: _HudColors.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: TextField(
            autofocus: true,
            style: const TextStyle(color: _HudColors.textPrimary),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              filled: true,
              fillColor: const Color(0xFF0E1117),
              floatingLabelBehavior: FloatingLabelBehavior.never,
              labelText: playerController.playback.buttonSkipTime.toString(),
              labelStyle: const TextStyle(color: _HudColors.textSecondary),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _HudColors.hairline),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _HudColors.amber),
              ),
            ),
            onChanged: (value) {
              input = value;
            },
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => KazumiDialog.dismiss(),
              child: const Text(
                '取消',
                style: TextStyle(color: _HudColors.textSecondary),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _HudColors.amber,
                foregroundColor: _HudColors.onAmber,
              ),
              onPressed: () {
                if (input.isNotEmpty) {
                  playerController.setButtonForwardTime(int.parse(input));
                }
                KazumiDialog.dismiss();
              },
              child: const Text(
                '确定',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  void initState() {
    super.initState();
    playerController = widget.playerController;
    final visibility = widget.panelVisibilityController.drive(
      CurveTween(curve: Curves.easeInOut),
    );
    _topOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(0, -1), end: Offset.zero),
    );
    _bottomOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero),
    );
    _rightOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero),
    );
    _cachedDanmakuOffIcon = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/danmaku_off.svg',
        height: _danmakuIconSize,
      ),
    );

    _cachedDanmakuSettingsIcon = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/danmaku_setting.svg',
        height: _danmakuIconSize,
      ),
    );
  }

  Widget _danmakuOnIcon() {
    const colorHex = 'E5B45B';
    if (_cachedDanmakuColorHex != colorHex) {
      _cachedDanmakuColorHex = colorHex;
      final svgString = danmakuOnSvg.replaceFirst('00AEEC', colorHex);
      _cachedDanmakuOnIcon = RepaintBoundary(
        child: SvgPicture.string(svgString, height: _danmakuIconSize),
      );
    }
    return _cachedDanmakuOnIcon;
  }

  Widget _buildDanmakuToggleButton(BuildContext context) {
    final danmakuFeatures = _danmaku;
    if (danmakuFeatures == null) return const SizedBox.shrink();
    return Observer(
      builder: (context) {
        final danmakuLoading = danmakuFeatures.danmaku.danmakuLoading;
        final danmakuOn = danmakuFeatures.danmaku.danmakuOn;
        return IconButton(
          color: Colors.white,
          visualDensity: VisualDensity.compact,
          icon: danmakuLoading
              ? const SizedBox(
                  width: _danmakuIconSize,
                  height: _danmakuIconSize,
                  child: CircularProgressIndicator(
                    strokeWidth: _loadingIndicatorStrokeWidth,
                    color: _HudColors.amber,
                  ),
                )
              : (danmakuOn ? _danmakuOnIcon() : _cachedDanmakuOffIcon),
          onPressed: danmakuLoading ? null : widget.handleDanmaku,
          tooltip: danmakuLoading ? '弹幕加载中...' : (danmakuOn ? '关闭弹幕' : '打开弹幕'),
        );
      },
    );
  }

  Widget _forwardButton() {
    return Observer(
      builder: (context) {
        final skipSeconds = playerController.playback.buttonSkipTime;
        return Tooltip(
          message: '快进$skipSeconds秒，长按修改时间',
          child: GestureDetector(
            onLongPress: _showForwardChange,
            child: IconButton(
              visualDensity: VisualDensity.compact,
              icon: Image.asset(
                'assets/images/forward_80.png',
                color: Colors.white,
                height: 22,
              ),
              onPressed: widget.skipOP,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _buildPanel(
      constraints.maxWidth < MediaQuery.textScalerOf(context).scale(600),
    ),
  );

  Widget _buildPanel(bool compact) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _buildScrim(
            height: 92,
            colors: const [
              Color(0xD805070B),
              Color(0x7005070B),
              Colors.transparent,
            ],
            stops: const [0.0, 0.55, 1.0],
            offset: _topOffsetAnimation,
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: _buildScrim(
            height: 136,
            colors: const [
              Colors.transparent,
              Color(0x7D05070B),
              Color(0xE305070B),
            ],
            stops: const [0.0, 0.48, 1.0],
            offset: _bottomOffsetAnimation,
          ),
        ),
        Positioned(
          top: 24,
          child: Observer(
            builder: (context) {
              // Hidden HUDs must not observe playback ticks.
              final visible = playerController.panel.showSeekTime;
              return PlayerSeekHud(
                visible: visible,
                currentPosition: visible
                    ? playerController.playback.currentPosition
                    : Duration.zero,
                playerPosition: visible
                    ? playerController.playback.playerPosition
                    : Duration.zero,
                duration: visible
                    ? playerController.playback.duration
                    : Duration.zero,
                direction: playerController.panel.seekDirection,
                cancelPending: playerController.panel.seekCancelPending,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        Positioned(
          top: 24,
          child: Observer(
            builder: (context) {
              return PlayerSpeedHud(
                visible: playerController.panel.showPlaySpeed,
                speed: playerController.playback.playerSpeed,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        Positioned(
          top: 24,
          child: Observer(
            builder: (context) {
              final showVolume = playerController.panel.showVolume;
              final showBrightness = playerController.panel.showBrightness;
              return PlayerAdjustmentHud(
                visible: showVolume || showBrightness,
                type: showVolume
                    ? PlayerAdjustmentHudType.volume
                    : PlayerAdjustmentHudType.brightness,
                value: showVolume
                    ? playerController.playback.volume
                    : playerController.panel.brightness,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        if (!_desktop)
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: Observer(
              builder: (context) {
                if ((compact || !widget.fillsWindow) &&
                    !playerController.panel.lockPanel) {
                  return const SizedBox.shrink();
                }
                return Visibility(
                  visible: widget.disableAnimations
                      ? playerController.panel.showVideoController
                      : true,
                  child: widget.disableAnimations
                      ? _rightControls
                      : SlideTransition(
                          position: _rightOffsetAnimation,
                          child: _rightControls,
                        ),
                );
              },
            ),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Observer(
            builder: (context) {
              return Visibility(
                visible:
                    !playerController.panel.lockPanel &&
                    (widget.disableAnimations
                        ? playerController.panel.showVideoController
                        : true),
                child: widget.disableAnimations
                    ? _buildTopControls(compact)
                    : SlideTransition(
                        position: _topOffsetAnimation,
                        child: _buildTopControls(compact),
                      ),
              );
            },
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Observer(
            builder: (context) {
              return Visibility(
                visible:
                    !playerController.panel.lockPanel &&
                    (widget.disableAnimations
                        ? playerController.panel.showVideoController
                        : true),
                child: widget.disableAnimations
                    ? _buildBottomControls(compact)
                    : SlideTransition(
                        position: _bottomOffsetAnimation,
                        child: _buildBottomControls(compact),
                      ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildScrim({
    required double height,
    required List<Color> colors,
    required List<double> stops,
    required Animation<Offset> offset,
  }) => Observer(
    builder: (context) {
      final scrim = IgnorePointer(
        child: Container(
          height: height,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: colors,
              stops: stops,
            ),
          ),
        ),
      );
      return Visibility(
        visible:
            !playerController.panel.lockPanel &&
            (!widget.disableAnimations ||
                playerController.panel.showVideoController),
        child: widget.disableAnimations
            ? scrim
            : SlideTransition(position: offset, child: scrim),
      );
    },
  );

  void _showDanmakuSettings() {
    final danmakuFeatures = _danmaku;
    if (danmakuFeatures == null ||
        !danmakuFeatures.danmaku.hasCanvasController) {
      return;
    }
    showDanmakuSettingsSheet(
      context: context,
      danmakuController: danmakuFeatures.danmaku.canvasController,
      onUpdateDanmakuSpeed: danmakuFeatures.updateDanmakuSpeed,
      onTimelineOffsetChanged:
          danmakuFeatures.danmaku.clearAndInvalidateScheduledDanmakus,
    );
  }

  List<Widget> _choiceItems<T>(
    Iterable<T> values, {
    required String Function(T) label,
    required bool Function(T) selected,
    required void Function(T) onSelected,
  }) => [
    for (final value in values)
      KazumiMenuItem(
        onPressed: () => onSelected(value),
        label: label(value),
        selected: selected(value),
      ),
  ];

  Future<void> _showQuality() async {
    final hold = widget.acquirePlayerPanelHold();
    widget.onMenuVisibilityChanged(true);
    try {
      await showPlayerQualitySheet(
        context,
        playerController.quality,
        sourceFeatures: videoPageController.sourceSwitchingFeatures,
        audioFeatures: videoPageController.audioSwitchingFeatures,
        controlsController: playerController,
        onSuperResolutionSelected: widget.handleSuperResolutionChange,
      );
    } finally {
      hold.release();
      if (mounted) widget.onMenuVisibilityChanged(false);
    }
  }

  Future<void> _showAudioTrackSheet() async {
    final hold = widget.acquirePlayerPanelHold();
    widget.onMenuVisibilityChanged(true);
    try {
      await showPlayerAudioTrackSheet(
        context,
        playerController,
        audioFeatures: videoPageController.audioSwitchingFeatures,
      );
    } finally {
      hold.release();
      if (mounted) widget.onMenuVisibilityChanged(false);
    }
  }

  Future<void> _showSuperResolutionSheet() async {
    final hold = widget.acquirePlayerPanelHold();
    widget.onMenuVisibilityChanged(true);
    try {
      await showPlayerSuperResolutionSheet(
        context,
        playerController: playerController,
        onSelectMode: widget.handleSuperResolutionChange,
      );
    } finally {
      hold.release();
      if (mounted) widget.onMenuVisibilityChanged(false);
    }
  }

  ButtonStyle _obsidianPillButtonStyle({
    bool highlighted = false,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 11,
      vertical: 6,
    ),
  }) {
    return TextButton.styleFrom(
      foregroundColor: highlighted
          ? _HudColors.amber
          : _HudColors.textPrimary,
      backgroundColor: highlighted
          ? _HudColors.amberSoft
          : _HudColors.capsuleBg,
      padding: padding,
      minimumSize: const Size(0, 31),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: highlighted ? _HudColors.amberBorder : _HudColors.hairline,
          width: 1,
        ),
      ),
    );
  }

  Widget _buildSuperResolutionPill(
    BuildContext context, {
    required bool compact,
  }) {
    return Observer(
      builder: (context) {
        final mode = playerController.playback.superResolutionMode;
        final isActive = mode != SuperResolutionMode.off;
        final String label = switch (mode) {
          SuperResolutionMode.off => '超分',
          SuperResolutionMode.efficiency => compact ? '效率' : '效率档',
          SuperResolutionMode.quality => compact ? '质量' : '质量档',
        };
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 2 : 3),
          child: Material(
            color: isActive ? _HudColors.amber : _HudColors.capsuleBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
              side: BorderSide(
                color: isActive ? _HudColors.amber : _HudColors.hairline,
              ),
            ),
            child: InkWell(
              onTap: _showSuperResolutionSheet,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 8 : 11,
                  vertical: compact ? 4.5 : 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.four_k_rounded,
                      size: compact ? 14 : 16,
                      color: isActive
                          ? _HudColors.onAmber
                          : _HudColors.amber,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      style: TextStyle(
                        color: isActive
                            ? _HudColors.onAmber
                            : _HudColors.textPrimary,
                        fontSize: compact ? 11 : 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSourceQualityButton() {
    final features = videoPageController.sourceSwitchingFeatures;
    if (features == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: TextButton(
          onPressed: _showQuality,
          style: _obsidianPillButtonStyle(),
          child: const Text(
            '清晰度',
            style: TextStyle(
              color: _HudColors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([
        playerController.quality,
        features.sourceChanges,
      ]),
      builder: (context, _) {
        final label = features.currentSourceLabel;
        final verifiedWidth = playerController.debug.playerWidth;
        final verifiedHeight = playerController.debug.playerHeight;
        final qualityText = verifiedWidth > 0 && verifiedHeight > 0
            ? playerController.quality.currentLabel
            : '';
        final display = [
          if (label.isNotEmpty) label else '片源',
          if (qualityText.isNotEmpty && qualityText != '自动') qualityText,
        ].join(' · ');
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: TextButton(
            onPressed: _showQuality,
            style: _obsidianPillButtonStyle(
              padding: const EdgeInsets.fromLTRB(11, 6, 8, 6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 148),
                  child: Text(
                    display,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: _HudColors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: _HudColors.amber,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAudioTrackButton() {
    final audioFeatures = videoPageController.audioSwitchingFeatures;
    return ListenableBuilder(
      listenable: Listenable.merge([
        playerController.audioTrack,
        if (audioFeatures != null) audioFeatures.audioChanges,
      ]),
      builder: (context, _) {
        final audioTrack = playerController.audioTrack;
        final lang =
            audioTrack.selectedLanguage ??
            audioFeatures?.currentSourceAudioLanguage;
        final hasMultiple =
            audioTrack.hasMultipleTracks ||
            (audioFeatures?.externalAudioOptions.length ?? 0) > 1;
        final label = lang?.label ?? '音轨';
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: TextButton(
            onPressed: _showAudioTrackSheet,
            style: _obsidianPillButtonStyle(
              highlighted: hasMultiple,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.audiotrack_rounded,
                  size: 14,
                  color: hasMultiple
                      ? _HudColors.amber
                      : _HudColors.textSecondary,
                ),
                const SizedBox(width: 4),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 64),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: hasMultiple
                          ? _HudColors.amber
                          : _HudColors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> get _aspectRatioItems => _choiceItems(
    PlayerAspectRatio.values,
    label: (value) => value.label,
    selected: (value) => value == playerController.panel.aspectRatioMode,
    onSelected: (value) => playerController.panel.aspectRatioMode = value,
  );

  List<Widget> get _speedItems => _choiceItems(
    defaultPlaySpeedList,
    label: (value) => '${value}x',
    selected: (value) => value == playerController.playback.playerSpeed,
    onSelected: widget.setPlaybackSpeed,
  );

  Widget _menuButton({
    required Widget child,
    required List<Widget> items,
    String? tooltip,
    ButtonStyle? buttonStyle,
  }) => PlayerPanelHoldMenuAnchor(
    acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
    onVisibilityChanged: widget.onMenuVisibilityChanged,
    builder: (context, toggle) => tooltip == null
        ? TextButton(style: buttonStyle, onPressed: toggle, child: child)
        : IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: toggle,
            icon: child,
            tooltip: tooltip,
          ),
    menuChildren: items,
  );

  Widget get _danmakuSettingsButton => IconButton(
    onPressed: _showDanmakuSettings,
    visualDensity: VisualDensity.compact,
    color: Colors.white,
    icon: _cachedDanmakuSettingsIcon,
    tooltip: '弹幕设置',
  );

  Widget get _desktopDanmakuControls => LayoutBuilder(
    builder: (context, constraints) => Center(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildDanmakuToggleButton(context),
          _danmakuSettingsButton,
          if (constraints.maxWidth > 260)
            Flexible(child: _danmakuTextField),
        ],
      ),
    ),
  );

  Widget get _syncPlayMenuItem =>
      KazumiMenuItem(onPressed: widget.showSyncPlayPanel, label: '一起看');

  Widget get _danmakuSettingsMenuItem =>
      KazumiMenuItem(onPressed: _showDanmakuSettings, label: '弹幕设置');

  Widget get _wideControls {
    final isLive = videoPageController.isLive;
    return Row(
      children: [
        if (_desktop)
          Expanded(
            child: _danmaku == null
                ? const SizedBox.shrink()
                : _desktopDanmakuControls,
          ),
        if (!_desktop && _danmaku != null) ...[
          _buildDanmakuToggleButton(context),
          Expanded(
            child: Observer(
              builder: (context) {
                if (!_danmaku!.danmaku.danmakuOn) {
                  return const SizedBox.shrink();
                }
                return Row(
                  children: [
                    _danmakuSettingsButton,
                    Expanded(child: _danmakuTextField),
                  ],
                );
              },
            ),
          ),
        ],
        if (!_desktop && _danmaku == null) const Spacer(),
        _buildSourceQualityButton(),
        _buildAudioTrackButton(),
        _buildSuperResolutionPill(context, compact: false),
        if (!isLive)
          Observer(
            builder: (context) {
              final speed = playerController.playback.playerSpeed;
              final isCustomSpeed = speed != 1;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _menuButton(
                  buttonStyle: _obsidianPillButtonStyle(
                    highlighted: isCustomSpeed,
                  ),
                  child: Text(
                    speed == 1 ? '倍速' : '${speed}x',
                    style: TextStyle(
                      color: isCustomSpeed
                          ? _HudColors.amber
                          : _HudColors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  items: _speedItems,
                ),
              );
            },
          ),
        const SizedBox(width: 2),
        _menuButton(
          child: const Icon(
            Icons.aspect_ratio_rounded,
            color: Colors.white,
            size: 20,
          ),
          tooltip: '视频比例',
          items: _aspectRatioItems,
        ),
        if (widget.onToggleSidePanel != null)
          IconButton(
            visualDensity: VisualDensity.compact,
            color: Colors.white,
            icon: const Icon(Icons.menu_open_rounded, size: 22),
            tooltip: videoPageController.sidePanelTooltip,
            onPressed: widget.onToggleSidePanel,
          ),
      ],
    );
  }

  Widget _buildLiveStatusIndicator(bool compact) {
    final summary = videoPageController.liveProgramSummary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: _HudColors.capsuleBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _HudColors.amberBorder),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 7, color: _HudColors.healthy),
              SizedBox(width: 5),
              Text(
                '直播',
                style: TextStyle(
                  color: _HudColors.textPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        if (!compact && summary != null && summary.isNotEmpty) ...[
          const SizedBox(width: 10),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _HudColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBottomControls(bool compact) {
    final isLive = videoPageController.isLive;
    return SafeArea(
      top: false,
      bottom: !compact && widget.fillsWindow,
      left: !compact && widget.fillsWindow,
      right: !compact && widget.fillsWindow,
      child: PlayerPanelHoldMouseRegion(
        acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
        cursor:
            (videoPageController.isFullscreen &&
                !playerController.panel.showVideoController)
            ? SystemMouseCursors.none
            : SystemMouseCursors.basic,
        child: PlayerTransportBar(
          compact: compact,
          isLive: isLive,
          liveIndicator: isLive ? _buildLiveStatusIndicator(compact) : null,
          reloadButton: isLive && widget.onReloadLive != null
              ? IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.refresh_rounded, size: 21),
                  tooltip: '重新加载直播',
                  onPressed: widget.onReloadLive,
                )
              : null,
          timePlacement: PlayerTimeLabelPlacement.forViewport(
            MediaQuery.sizeOf(context),
            desktop: _desktop,
          ),
          playPause: IconButton(
            tooltip: playerController.playback.playing ? '暂停' : '播放',
            onPressed: () => playerController.playOrPause(),
            icon: PlayPauseIcon(
              iconColor: Colors.white,
              playing: playerController.playback.playing,
            ),
          ),
          nextEpisode: videoPageController.isMovie
              ? const SizedBox.shrink()
              : IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.skip_next_rounded),
                  tooltip: videoPageController.nextSelectionTooltip,
                  onPressed: widget.onNextEpisode,
                ),
          // Playback ticks only rebuild the progress bar and its time labels.
          progressBuilder: (location) => Observer(
            builder: (context) => ProgressBar(
              barHeight: 4.0,
              thumbRadius: 7.0,
              thumbGlowRadius: 16.0,
              progressBarColor: _HudColors.amber,
              thumbColor: _HudColors.amberBright,
              thumbGlowColor: const Color(0x42E5B45B),
              bufferedBarColor: const Color(0x54FFFFFF),
              baseBarColor: const Color(0x26FFFFFF),
              timeLabelLocation: location,
              timeLabelTextStyle: const TextStyle(
                color: _HudColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              progress: playerController.playback.currentPosition,
              buffered: playerController.playback.buffer,
              total: playerController.playback.duration,
              onSeek: widget.handleProgressBarSeek,
              onDragStart: (_) => widget.handleProgressBarDragStart(),
              onDragUpdate: (details) => playerController.seeking
                  .updateInteractiveSeek(details.timeStamp),
            ),
          ),
          timeLabel: Observer(
            builder: (context) {
              final currentStr = durationToString(
                playerController.playback.currentPosition,
              );
              final totalStr = durationToString(
                playerController.playback.duration,
              );
              final fontSize = !compact && _desktop ? 13.5 : 12.0;
              return Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: currentStr,
                      style: const TextStyle(
                        color: _HudColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const TextSpan(
                      text: ' / ',
                      style: TextStyle(color: _HudColors.textMuted),
                    ),
                    TextSpan(
                      text: totalStr,
                      style: const TextStyle(
                        color: _HudColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
                style: TextStyle(
                  fontSize: fontSize,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              );
            },
          ),
          controls: compact ? const SizedBox.shrink() : _wideControls,
          fullscreen: _buildFullscreenButton(compact),
        ),
      ),
    );
  }

  Widget _buildFullscreenButton(bool compact) {
    if (videoPageController.isPip) {
      return compact ? const SizedBox(width: 8) : const SizedBox.shrink();
    }
    if (!_desktop && widget.fillsWindow && !videoPageController.isFullscreen) {
      return const SizedBox.shrink();
    }
    return IconButton(
      color: Colors.white,
      icon: Icon(
        videoPageController.isFullscreen
            ? Icons.fullscreen_exit_rounded
            : Icons.fullscreen_rounded,
      ),
      tooltip: videoPageController.isFullscreen ? '退出全屏' : '全屏',
      onPressed: widget.handleFullscreen,
    );
  }

  Widget _buildTopTitleArea(bool compact, bool isLive) {
    if (compact) {
      return const SizedBox(height: 40);
    }
    if (isLive) {
      final liveProgram = videoPageController.liveProgramSummary;
      final liveTitle = liveProgram != null && liveProgram.isNotEmpty
          ? '${videoPageController.title} · $liveProgram'
          : videoPageController.title;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Text(
          liveTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: _HudColors.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            shadows: [
              Shadow(
                color: Color(0xAA000000),
                blurRadius: 6,
                offset: Offset(0, 1),
              ),
            ],
          ),
        ),
      );
    }

    final epTitle = videoPageController
        .episodeTitle(videoPageController.selectedEpisode)
        .trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Row(
        children: [
          Flexible(
            child: Text(
              videoPageController.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _HudColors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                shadows: [
                  Shadow(
                    color: Color(0xAA000000),
                    blurRadius: 6,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
          if (epTitle.isNotEmpty && !videoPageController.isMovie) ...[
            const SizedBox(width: 8),
            Container(
              constraints: const BoxConstraints(maxWidth: 168),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: _HudColors.amberSoft,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _HudColors.amber.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                epTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: _HudColors.amber,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          const SizedBox(width: 8),
          Observer(
            builder: (context) {
              final w = playerController.debug.playerWidth;
              final h = playerController.debug.playerHeight;
              if (w <= 0 || h <= 0) {
                return const SizedBox.shrink();
              }
              final shortRes = videoResolutionLabel(w, h).split(' · ').first;
              final bitrate = playerController.debug.playerVideoBitrate.trim();
              final badge = bitrate.isNotEmpty && bitrate != '0 kbps'
                  ? '$shortRes · $bitrate'
                  : shortRes;
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2.5,
                ),
                decoration: BoxDecoration(
                  color: _HudColors.capsuleBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: _HudColors.hairline),
                ),
                child: Text(
                  badge,
                  maxLines: 1,
                  style: const TextStyle(
                    color: _HudColors.textSecondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildTopControls(bool compact) {
    final isLive = videoPageController.isLive;
    return EmbeddedNativeControlArea(
      requireOffset: compact || !videoPageController.isFullscreen,
      child: SafeArea(
        top: false,
        bottom: false,
        left: !compact && widget.fillsWindow,
        right: !compact && widget.fillsWindow,
        child: PlayerPanelHoldMouseRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          cursor:
              (videoPageController.isFullscreen &&
                  !playerController.panel.showVideoController)
              ? SystemMouseCursors.none
              : SystemMouseCursors.basic,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              children: [
                IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: '返回',
                  onPressed: widget.onBackPressed,
                ),
                Expanded(
                  child: dtb.DragToMoveArea(
                    child: _buildTopTitleArea(compact, isLive),
                  ),
                ),
                if (!isLive) _forwardButton(),
                if (_desktop)
                  PlayerScreenshotControls(
                    controller: playerController.screenshots,
                    onCapture: widget.handleScreenShot,
                    onReview: widget.showScreenshotCandidates,
                  ),
                if ((_desktop &&
                        (compact || !videoPageController.isFullscreen)) ||
                    (defaultTargetPlatform == TargetPlatform.android))
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      if (_desktop) {
                        if (videoPageController.isPip) {
                          await PipUtils.exitDesktopPIPWindow();
                        } else {
                          await PipUtils.enterDesktopPIPWindow(
                            width: playerController.debug.playerWidth,
                            height: playerController.debug.playerHeight,
                          );
                        }
                        videoPageController.isPip = !videoPageController.isPip;
                        return;
                      }
                      await widget.enterAndroidPictureInPicture();
                    },
                    tooltip: '画中画',
                    icon: const Icon(
                      Icons.picture_in_picture_alt_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                if (compact) _buildSuperResolutionPill(context, compact: true),
                if (compact && _danmaku != null)
                  _buildDanmakuToggleButton(context),
                videoPageController.buildCollectionButton(
                  context,
                  widget.acquirePlayerPanelHold,
                ),
                PlayerPanelHoldMenuAnchor(
                  acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
                  onVisibilityChanged: widget.onMenuVisibilityChanged,
                  builder: (context, toggle) {
                    return IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: toggle,
                      tooltip: '更多选项',
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        color: Colors.white,
                      ),
                    );
                  },
                  menuChildren: [
                    if (compact) ...[
                      KazumiMenuItem(
                        onPressed: _showQuality,
                        label:
                            videoPageController.sourceSwitchingFeatures != null
                            ? '片源与清晰度'
                            : '清晰度',
                      ),
                      ListenableBuilder(
                        listenable: Listenable.merge([
                          playerController.audioTrack,
                          if (videoPageController.audioSwitchingFeatures !=
                              null)
                            videoPageController
                                .audioSwitchingFeatures!
                                .audioChanges,
                        ]),
                        builder: (context, _) {
                          final langLabel =
                              playerController
                                  .audioTrack
                                  .selectedLanguage
                                  ?.label ??
                              videoPageController
                                  .audioSwitchingFeatures
                                  ?.currentSourceAudioLanguage
                                  ?.label;
                          return KazumiMenuItem(
                            onPressed: _showAudioTrackSheet,
                            label: langLabel != null
                                ? '音轨 · $langLabel'
                                : '音轨',
                          );
                        },
                      ),
                      SubmenuButton(
                        menuChildren: _aspectRatioItems,
                        child: const Text('视频比例'),
                      ),
                      if (!isLive)
                        SubmenuButton(
                          menuChildren: _speedItems,
                          child: const Text('倍速'),
                        ),
                      Observer(
                        builder: (context) => KazumiMenuItem(
                          onPressed: _showSuperResolutionSheet,
                          label:
                              playerController.playback.superResolutionMode ==
                                  SuperResolutionMode.off
                              ? '4K 超分增强'
                              : '4K 超分 · ${playerController.playback.activeEnhancementSummary}',
                        ),
                      ),
                      if (_anime != null) _syncPlayMenuItem,
                    ],
                    if (_danmaku != null)
                      KazumiMenuItem(
                        onPressed: widget.showDanmakuSwitch,
                        label: '弹幕切换',
                      ),
                    if (compact && _danmaku != null) _danmakuSettingsMenuItem,
                    if (!isLive && widget.onOpenSkipSettings != null)
                      KazumiMenuItem(
                        onPressed: widget.onOpenSkipSettings!,
                        label: '跳过片头/片尾',
                      ),
                    if (widget.showProxyQuickSheet != null)
                      ValueListenableBuilder<int>(
                        valueListenable: ProxyRoutingService.changes,
                        builder: (context, _, _) {
                          final activeUrl =
                              playerController.videoUrl.trim().isNotEmpty
                              ? playerController.videoUrl.trim()
                              : videoPageController.src.trim();
                          final decision =
                              ProxyRoutingService.describeRouteForUrl(
                                activeUrl,
                              );
                          return KazumiMenuItem(
                            onPressed: widget.showProxyQuickSheet!,
                            label: decision.usesAnyProxy
                                ? '代理转发 · 已启用'
                                : '代理转发',
                          );
                        },
                      ),
                    KazumiMenuItem(
                      onPressed: widget.showVideoInfo,
                      label: '视频详情',
                    ),
                    KazumiMenuItem(
                      onPressed: () async {
                        if (!playerController.interactionsEnabled) return;
                        final player = playerController.playback.mediaPlayer;
                        if (player == null) return;
                        final url = playerController.videoUrl;
                        final referer = playerController.referer;
                        final needRestart =
                            playerController.playback.playerPlaying;
                        await playerController.pause();
                        if (!mounted ||
                            !playerController.playback.isCurrentPlayer(
                              player,
                            )) {
                          return;
                        }
                        try {
                          await RemotePlay().castVideo(url, referer);
                        } finally {
                          // 投屏弹层关闭后，只恢复打开弹层时的同一播放会话。
                          if (mounted &&
                              needRestart &&
                              playerController.interactionsEnabled &&
                              playerController.playback.isCurrentPlayer(
                                player,
                              )) {
                            await playerController.play();
                          }
                        }
                      },
                      label: '远程投屏',
                    ),
                    KazumiMenuItem(
                      onPressed: playerController.launchExternalPlayer,
                      label: '外部播放',
                    ),
                    SubmenuButton(
                      menuChildren: [
                        KazumiMenuItem(
                          onPressed: TimedShutdownService().cancel,
                          label: '不开启',
                          selected: !TimedShutdownService().isActive,
                        ),
                        for (final int minutes in [15, 30, 60])
                          KazumiMenuItem(
                            onPressed: () {
                              TimedShutdownService().start(
                                minutes,
                                onExpired: widget.pauseForTimedShutdown,
                              );
                              KazumiDialog.showToast(
                                message:
                                    '已设置 ${TimedShutdownService().formatMinutesToDisplay(minutes)} 后定时关闭',
                              );
                            },
                            label: '$minutes 分钟',
                            selected:
                                TimedShutdownService().setMinutes == minutes,
                          ),
                        KazumiMenuItem(
                          onPressed: () {
                            TimedShutdownService.showCustomTimerDialog(
                              onExpired: widget.pauseForTimedShutdown,
                            );
                          },
                          label: '自定义',
                        ),
                      ],
                      child: ValueListenableBuilder<int>(
                        valueListenable:
                            TimedShutdownService().remainingSecondsNotifier,
                        builder: (context, remainingSeconds, _) => Text(
                          remainingSeconds > 0
                              ? '定时关闭 (${TimedShutdownService().formatRemainingTime()})'
                              : '定时关闭',
                        ),
                      ),
                    ),
                    if (!compact && _anime != null) _syncPlayMenuItem,
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget get _rightControls {
    final locked = playerController.panel.lockPanel;
    return SafeArea(
      top: false,
      bottom: false,
      left: widget.fillsWindow,
      right: widget.fillsWindow,
      child: PlayerPanelHoldMouseRegion(
        acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
        cursor: SystemMouseCursors.basic,
        child: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Column(
            children: [
              const Spacer(),
              if (!locked) ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: _HudColors.capsuleBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: _HudColors.hairline),
                  ),
                  child: IconButton(
                    icon: const Icon(
                      Icons.photo_camera_outlined,
                      color: Colors.white,
                      size: 20,
                    ),
                    tooltip: '截图',
                    onPressed: widget.handleScreenShot,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              DecoratedBox(
                decoration: BoxDecoration(
                  color: locked
                      ? _HudColors.amberSoft
                      : _HudColors.capsuleBg,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: locked ? _HudColors.amber : _HudColors.hairline,
                  ),
                ),
                child: IconButton(
                  icon: Icon(
                    locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                    color: locked ? _HudColors.amber : Colors.white,
                    size: 20,
                  ),
                  tooltip: locked ? '解锁面板' : '锁定面板',
                  onPressed: () {
                    playerController.panel.lockPanel =
                        !playerController.panel.lockPanel;
                  },
                ),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
