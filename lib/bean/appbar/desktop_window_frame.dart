import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/services/platform/desktop_window_config.dart';
import 'package:kazumi/services/platform/display_mode_service.dart';
import 'package:kazumi/services/player/pip_utils.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/device.dart';
import 'package:window_manager/window_manager.dart';

/// 桌面端自定义标题栏标准高度（与 Windows 11 标题栏规范一致）。
const double kDesktopWindowTitleBarHeight = 32.0;

/// 桌面端右上角窗口控制按钮标准宽度。
const double kDesktopWindowCaptionButtonWidth = 46.0;

/// 桌面窗口操作适配层，便于在单元测试中替换真实的 [windowManager]。
class DesktopWindowActions {
  const DesktopWindowActions({
    required this.isMaximized,
    required this.isFullScreen,
    required this.isFocused,
    required this.minimize,
    required this.maximize,
    required this.unmaximize,
    required this.close,
    required this.startDragging,
    required this.popUpWindowMenu,
    required this.addListener,
    required this.removeListener,
  });

  static final DesktopWindowActions live = DesktopWindowActions(
    isMaximized: windowManager.isMaximized,
    isFullScreen: windowManager.isFullScreen,
    isFocused: windowManager.isFocused,
    minimize: windowManager.minimize,
    maximize: windowManager.maximize,
    unmaximize: windowManager.unmaximize,
    close: windowManager.close,
    startDragging: windowManager.startDragging,
    popUpWindowMenu: windowManager.popUpWindowMenu,
    addListener: windowManager.addListener,
    removeListener: windowManager.removeListener,
  );

  final Future<bool> Function() isMaximized;
  final Future<bool> Function() isFullScreen;
  final Future<bool> Function() isFocused;
  final Future<void> Function() minimize;
  final Future<void> Function() maximize;
  final Future<void> Function() unmaximize;
  final Future<void> Function() close;
  final Future<void> Function() startDragging;
  final Future<void> Function() popUpWindowMenu;
  final void Function(WindowListener listener) addListener;
  final void Function(WindowListener listener) removeListener;
}

/// 在桌面端隐藏系统标题栏时，为整个应用提供统一的顶部自定义标题栏与窗口控制按钮。
///
/// - 右上角始终提供「最小化」「最大化/向下还原」「关闭」按钮；
/// - 标题栏空白区支持拖拽移动、双击最大化/还原及 Windows 右键系统菜单；
/// - 全屏播放或桌面画中画（PiP）小窗时自动隐藏标题栏，退出后立即恢复。
class DesktopWindowFrame extends StatefulWidget {
  const DesktopWindowFrame({
    super.key,
    required this.child,
    this.title = 'Kazumi Plus',
    this.enabled,
    this.actions,
    this.fullscreenListenable,
    this.pipListenable,
    this.enableSystemMenu,
  });

  final Widget child;
  final String title;
  final bool? enabled;
  final DesktopWindowActions? actions;
  final ValueListenable<bool>? fullscreenListenable;
  final ValueListenable<bool>? pipListenable;
  final bool? enableSystemMenu;

  @override
  State<DesktopWindowFrame> createState() => _DesktopWindowFrameState();
}

class _DesktopWindowFrameState extends State<DesktopWindowFrame>
    with WindowListener {
  bool _isMaximized = false;
  bool _isWindowFullscreen = false;
  bool _isFocused = true;
  bool _togglingMaximize = false;
  bool _listening = false;

  bool get _enabled =>
      widget.enabled ?? (isDesktop() && !DesktopWindowConfig.showWindowButton);

  DesktopWindowActions get _actions =>
      widget.actions ?? DesktopWindowActions.live;

  ValueListenable<bool> get _fullscreenListenable =>
      widget.fullscreenListenable ?? DisplayModeService.desktopFullscreen;

  ValueListenable<bool> get _pipListenable =>
      widget.pipListenable ?? PipUtils.desktopPipActive;

  bool get _enableSystemMenu => widget.enableSystemMenu ?? Platform.isWindows;

  bool get _isTitleBarHidden =>
      _isWindowFullscreen ||
      _fullscreenListenable.value ||
      _pipListenable.value;

  @override
  void initState() {
    super.initState();
    if (_enabled) {
      _attachListeners();
      unawaited(_syncWindowState());
    }
  }

  @override
  void didUpdateWidget(covariant DesktopWindowFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldEnabled =
        oldWidget.enabled ??
        (isDesktop() && !DesktopWindowConfig.showWindowButton);
    final oldActions = oldWidget.actions ?? DesktopWindowActions.live;
    final oldFullscreen =
        oldWidget.fullscreenListenable ?? DisplayModeService.desktopFullscreen;
    final oldPip = oldWidget.pipListenable ?? PipUtils.desktopPipActive;

    final sourcesChanged =
        oldEnabled != _enabled ||
        !identical(oldActions, _actions) ||
        !identical(oldFullscreen, _fullscreenListenable) ||
        !identical(oldPip, _pipListenable);

    if (sourcesChanged) {
      if (_listening) {
        oldActions.removeListener(this);
        oldFullscreen.removeListener(_onModeChanged);
        oldPip.removeListener(_onModeChanged);
        _listening = false;
      }
      if (_enabled) {
        _attachListeners();
        unawaited(_syncWindowState());
      }
    }
  }

  @override
  void dispose() {
    if (_listening) {
      _actions.removeListener(this);
      _fullscreenListenable.removeListener(_onModeChanged);
      _pipListenable.removeListener(_onModeChanged);
      _listening = false;
    }
    super.dispose();
  }

  void _attachListeners() {
    if (_listening) return;
    _actions.addListener(this);
    _fullscreenListenable.addListener(_onModeChanged);
    _pipListenable.addListener(_onModeChanged);
    _listening = true;
  }

  void _onModeChanged() {
    if (!mounted) return;
    if (!_fullscreenListenable.value && _isWindowFullscreen) {
      _isWindowFullscreen = false;
      unawaited(_syncWindowState());
    }
    setState(() {});
  }

  Future<void> _syncWindowState() async {
    final maximized = await _safeQuery(
      _actions.isMaximized,
      fallback: _isMaximized,
    );
    final fullscreen = await _safeQuery(
      _actions.isFullScreen,
      fallback: _isWindowFullscreen,
    );
    final focused = await _safeQuery(_actions.isFocused, fallback: _isFocused);
    if (!mounted) return;
    if (maximized != _isMaximized ||
        fullscreen != _isWindowFullscreen ||
        focused != _isFocused) {
      setState(() {
        _isMaximized = maximized;
        _isWindowFullscreen = fullscreen;
        _isFocused = focused;
      });
    }
  }

  Future<void> _syncMaximizedState() async {
    final maximized = await _safeQuery(
      _actions.isMaximized,
      fallback: _isMaximized,
    );
    if (!mounted || maximized == _isMaximized) return;
    setState(() => _isMaximized = maximized);
  }

  Future<bool> _safeQuery(
    Future<bool> Function() query, {
    required bool fallback,
  }) async {
    try {
      return await query();
    } catch (_) {
      return fallback;
    }
  }

  Future<void> _safeRun(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Ignore platform channel failures in headless/test environments.
    }
  }

  void _setMaximized(bool value) {
    if (!mounted || _isMaximized == value) return;
    setState(() => _isMaximized = value);
  }

  void _setWindowFullscreen(bool value) {
    if (!mounted || _isWindowFullscreen == value) return;
    setState(() => _isWindowFullscreen = value);
  }

  void _setFocused(bool value) {
    if (!mounted || _isFocused == value) return;
    setState(() => _isFocused = value);
  }

  Future<void> _handleMinimize() => _safeRun(_actions.minimize);

  Future<void> _handleToggleMaximize() async {
    if (_togglingMaximize) return;
    _togglingMaximize = true;
    try {
      final maximized = await _safeQuery(
        _actions.isMaximized,
        fallback: _isMaximized,
      );
      if (maximized) {
        await _safeRun(_actions.unmaximize);
        _setMaximized(false);
      } else {
        await _safeRun(_actions.maximize);
        _setMaximized(true);
      }
    } finally {
      _togglingMaximize = false;
    }
  }

  Future<void> _handleClose() => _safeRun(_actions.close);

  void _handleDragStart() => unawaited(_safeRun(_actions.startDragging));

  void _handlePopupMenu() => unawaited(_safeRun(_actions.popUpWindowMenu));

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  @override
  void onWindowRestore() => unawaited(_syncMaximizedState());

  @override
  void onWindowResized() => unawaited(_syncMaximizedState());

  @override
  void onWindowEnterFullScreen() => _setWindowFullscreen(true);

  @override
  void onWindowLeaveFullScreen() {
    _setWindowFullscreen(false);
    unawaited(_syncMaximizedState());
  }

  @override
  void onWindowFocus() => _setFocused(true);

  @override
  void onWindowBlur() => _setFocused(false);

  @override
  Widget build(BuildContext context) {
    if (!_enabled) {
      return widget.child;
    }
    return Overlay.wrap(
      child: Column(
        children: [
          if (!_isTitleBarHidden)
            DesktopWindowTitleBar(
              key: const ValueKey('desktop-window-title-bar'),
              title: widget.title,
              isMaximized: _isMaximized,
              isFocused: _isFocused,
              onDragStart: _handleDragStart,
              onToggleMaximize: _handleToggleMaximize,
              onSecondaryTap: _enableSystemMenu ? _handlePopupMenu : null,
              onMinimize: _handleMinimize,
              onClose: _handleClose,
            ),
          Expanded(
            key: const ValueKey('desktop-window-content'),
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

/// 「曜石流光（Obsidian Cinema v2）」桌面自定义标题栏，右上角集成最小化、最大化/还原与关闭按钮。
class DesktopWindowTitleBar extends StatelessWidget {
  const DesktopWindowTitleBar({
    super.key,
    required this.title,
    required this.isMaximized,
    required this.isFocused,
    required this.onDragStart,
    required this.onToggleMaximize,
    required this.onMinimize,
    required this.onClose,
    this.onSecondaryTap,
  });

  final String title;
  final bool isMaximized;
  final bool isFocused;
  final VoidCallback onDragStart;
  final VoidCallback onToggleMaximize;
  final VoidCallback onMinimize;
  final VoidCallback onClose;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topColor = isFocused
        ? Color.lerp(tokens.surface1, tokens.surface2, isDark ? 0.35 : 0.25)!
        : tokens.surface1;

    return ExcludeFocus(
      child: Material(
        color: tokens.surface1,
        child: Container(
          height: kDesktopWindowTitleBarHeight,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [topColor, tokens.surface1],
            ),
            border: Border(
              bottom: BorderSide(color: tokens.hairline, width: 1),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  key: const ValueKey('desktop-window-drag-area'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => onDragStart(),
                  onDoubleTap: onToggleMaximize,
                  onSecondaryTapDown: onSecondaryTap == null
                      ? null
                      : (_) => onSecondaryTap!(),
                  child: SizedBox(
                    height: double.infinity,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 14, right: 8),
                      child: Row(
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isFocused
                                  ? tokens.accentSoft
                                  : tokens.surface2,
                              border: Border.all(
                                color: isFocused
                                    ? tokens.accentBorder
                                    : tokens.hairline,
                                width: 1,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Container(
                              width: 5.5,
                              height: 5.5,
                              decoration: BoxDecoration(
                                color: isFocused
                                    ? tokens.accent
                                    : tokens.accent.withValues(alpha: 0.42),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.35,
                                color: isFocused
                                    ? tokens.textPrimary.withValues(alpha: 0.90)
                                    : tokens.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _WindowCaptionButton(
                key: const ValueKey('desktop-window-minimize'),
                kind: _CaptionButtonKind.minimize,
                tooltip: '最小化',
                isDark: isDark,
                isFocused: isFocused,
                tokens: tokens,
                onPressed: onMinimize,
              ),
              _WindowCaptionButton(
                key: const ValueKey('desktop-window-maximize'),
                kind: isMaximized
                    ? _CaptionButtonKind.unmaximize
                    : _CaptionButtonKind.maximize,
                tooltip: isMaximized ? '向下还原' : '最大化',
                isDark: isDark,
                isFocused: isFocused,
                tokens: tokens,
                onPressed: onToggleMaximize,
              ),
              _WindowCaptionButton(
                key: const ValueKey('desktop-window-close'),
                kind: _CaptionButtonKind.close,
                tooltip: '关闭',
                isDark: isDark,
                isFocused: isFocused,
                isClose: true,
                tokens: tokens,
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _CaptionButtonKind { minimize, maximize, unmaximize, close }

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    super.key,
    required this.kind,
    required this.tooltip,
    required this.isDark,
    required this.isFocused,
    required this.tokens,
    required this.onPressed,
    this.isClose = false,
  });

  final _CaptionButtonKind kind;
  final String tooltip;
  final bool isDark;
  final bool isFocused;
  final bool isClose;
  final KazumiThemeTokens tokens;
  final VoidCallback onPressed;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  static const Color _closeHoverBg = Color(0xFFD13428);
  static const Color _closePressedBg = Color(0xFFB52A20);

  bool _hovered = false;
  bool _pressed = false;

  Color get _backgroundColor {
    if (widget.isClose) {
      if (_pressed) return _closePressedBg;
      if (_hovered) return _closeHoverBg;
      return Colors.transparent;
    }
    if (_pressed) {
      return widget.isDark
          ? Colors.white.withValues(alpha: 0.06)
          : Colors.black.withValues(alpha: 0.05);
    }
    if (_hovered) {
      return widget.isDark
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.black.withValues(alpha: 0.07);
    }
    return Colors.transparent;
  }

  Color get _iconColor {
    if (widget.isClose && (_hovered || _pressed)) {
      return _pressed ? Colors.white.withValues(alpha: 0.90) : Colors.white;
    }
    if (_hovered || _pressed) {
      return widget.tokens.textPrimary;
    }
    return widget.isFocused
        ? widget.tokens.textSecondary
        : widget.tokens.textMuted;
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      preferBelow: true,
      verticalOffset: 18,
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              width: kDesktopWindowCaptionButtonWidth,
              height: double.infinity,
              color: _backgroundColor,
              alignment: Alignment.center,
              child: CustomPaint(
                size: const Size(10, 10),
                painter: _CaptionIconPainter(
                  kind: widget.kind,
                  color: _iconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptionIconPainter extends CustomPainter {
  const _CaptionIconPainter({required this.kind, required this.color});

  final _CaptionButtonKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    switch (kind) {
      case _CaptionButtonKind.minimize:
        final y = size.height * 0.5;
        canvas.drawLine(Offset(0.5, y), Offset(size.width - 0.5, y), paint);
      case _CaptionButtonKind.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(0.5, 0.5, size.width - 1.0, size.height - 1.0),
            const Radius.circular(1.4),
          ),
          paint,
        );
      case _CaptionButtonKind.unmaximize:
        final frontRect = Rect.fromLTWH(
          0.5,
          2.5,
          size.width - 3.0,
          size.height - 3.0,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(frontRect, const Radius.circular(1.2)),
          paint,
        );
        final backPath = Path()
          ..moveTo(2.5, 2.5)
          ..lineTo(2.5, 1.5)
          ..quadraticBezierTo(2.5, 0.5, 3.5, 0.5)
          ..lineTo(size.width - 1.5, 0.5)
          ..quadraticBezierTo(size.width - 0.5, 0.5, size.width - 0.5, 1.5)
          ..lineTo(size.width - 0.5, size.height - 3.5)
          ..quadraticBezierTo(
            size.width - 0.5,
            size.height - 2.5,
            size.width - 1.5,
            size.height - 2.5,
          )
          ..lineTo(size.width - 2.5, size.height - 2.5);
        canvas.drawPath(backPath, paint);
      case _CaptionButtonKind.close:
        paint.strokeWidth = 1.2;
        canvas.drawLine(
          const Offset(0.8, 0.8),
          Offset(size.width - 0.8, size.height - 0.8),
          paint,
        );
        canvas.drawLine(
          Offset(size.width - 0.8, 0.8),
          Offset(0.8, size.height - 0.8),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _CaptionIconPainter oldDelegate) {
    return oldDelegate.kind != kind || oldDelegate.color != color;
  }
}
