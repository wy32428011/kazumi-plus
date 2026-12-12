import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 10-Foot TV / 键盘无模糊锐利流光琥珀金焦点主环色值。
const Color kTvFocusRingColor = Color(0xFFF3C66F);

/// 10-Foot TV 焦点外扩高对比护边（在浅色/高饱和海报上依然锐利可辨，零高斯模糊）。
const Color kTvFocusContrastHaloColor = Color(0xD905070B);

/// 10-Foot TV 实线焦点框宽度（2.5dp 锐利边框，无模糊阴影）。
const double kTvFocusBorderWidth = 2.5;

/// Android TV 5% Overscan 安全边距（以 960x540 逻辑画布计：水平 48dp / 垂直 27dp）。
const EdgeInsets kTvOverscanPadding = EdgeInsets.symmetric(
  horizontal: 48,
  vertical: 27,
);

/// 构建零模糊、100% 内部空心（纯 `PaintingStyle.stroke`）的双层高对比琥珀金锐利光环前景装饰。
///
/// 严禁在 `foregroundDecoration` 中使用 `BoxShadow`（实心绘制会遮挡 `child` 内容）。
Decoration buildTvFocusForegroundDecoration({
  required bool focused,
  required double radius,
}) {
  return TvFocusRingDecoration(
    radius: radius,
    opacity: focused ? 1.0 : 0.0,
  );
}

/// 专用于 `foregroundDecoration` 的纯空心描边焦点光环（主琥珀金实线环 + 内外高反差护边 + 微外扩金环）。
@immutable
class TvFocusRingDecoration extends Decoration {
  const TvFocusRingDecoration({
    required this.radius,
    required this.opacity,
    this.ringColor = kTvFocusRingColor,
    this.contrastColor = kTvFocusContrastHaloColor,
    this.outerGlowColor = const Color(0x59E5B45B),
    this.borderWidth = kTvFocusBorderWidth,
  });

  final double radius;
  final double opacity;
  final Color ringColor;
  final Color contrastColor;
  final Color outerGlowColor;
  final double borderWidth;

  @override
  Decoration? lerpFrom(Decoration? a, double t) {
    if (a == null) {
      return TvFocusRingDecoration(
        radius: radius,
        opacity: (opacity * t).clamp(0.0, 1.0),
        ringColor: ringColor,
        contrastColor: contrastColor,
        outerGlowColor: outerGlowColor,
        borderWidth: borderWidth,
      );
    }
    if (a is TvFocusRingDecoration) {
      return TvFocusRingDecoration(
        radius: lerpDouble(a.radius, radius, t) ?? radius,
        opacity: (lerpDouble(a.opacity, opacity, t) ?? opacity).clamp(0.0, 1.0),
        ringColor: Color.lerp(a.ringColor, ringColor, t) ?? ringColor,
        contrastColor:
            Color.lerp(a.contrastColor, contrastColor, t) ?? contrastColor,
        outerGlowColor:
            Color.lerp(a.outerGlowColor, outerGlowColor, t) ?? outerGlowColor,
        borderWidth: lerpDouble(a.borderWidth, borderWidth, t) ?? borderWidth,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  Decoration? lerpTo(Decoration? b, double t) {
    if (b == null) {
      return TvFocusRingDecoration(
        radius: radius,
        opacity: (opacity * (1.0 - t)).clamp(0.0, 1.0),
        ringColor: ringColor,
        contrastColor: contrastColor,
        outerGlowColor: outerGlowColor,
        borderWidth: borderWidth,
      );
    }
    if (b is TvFocusRingDecoration) {
      return b.lerpFrom(this, t);
    }
    return super.lerpTo(b, t);
  }

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _TvFocusRingPainter(this);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TvFocusRingDecoration &&
        other.radius == radius &&
        other.opacity == opacity &&
        other.ringColor == ringColor &&
        other.contrastColor == contrastColor &&
        other.outerGlowColor == outerGlowColor &&
        other.borderWidth == borderWidth;
  }

  @override
  int get hashCode => Object.hash(
    radius,
    opacity,
    ringColor,
    contrastColor,
    outerGlowColor,
    borderWidth,
  );
}

class _TvFocusRingPainter extends BoxPainter {
  _TvFocusRingPainter(this.decoration);

  final TvFocusRingDecoration decoration;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    final alphaScale = decoration.opacity.clamp(0.0, 1.0);
    if (alphaScale <= 0.001 || size == null || size.isEmpty) {
      return;
    }

    final rect = offset & size;
    final baseRadius = decoration.radius;
    final bw = decoration.borderWidth;

    // 1. 外扩流光琥珀金微光空心细环
    final outerGlowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..isAntiAlias = true
      ..color = decoration.outerGlowColor.withValues(
        alpha: (decoration.outerGlowColor.a * alphaScale).clamp(0.0, 1.0),
      );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.inflate(2.2),
        Radius.circular(baseRadius + 2.2),
      ),
      outerGlowPaint,
    );

    // 2. 外侧深曜石高反差空心护边环（1.5dp）
    final contrastPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..isAntiAlias = true
      ..color = decoration.contrastColor.withValues(
        alpha: (decoration.contrastColor.a * alphaScale).clamp(0.0, 1.0),
      );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.inflate(0.9),
        Radius.circular(baseRadius + 0.9),
      ),
      contrastPaint,
    );

    // 3. 内侧微细反差护线（0.9dp，隔离浅色海报内部亮边）
    final innerInset = bw + 0.45;
    if (rect.width > innerInset * 2 && rect.height > innerInset * 2) {
      final innerContrastPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..isAntiAlias = true
        ..color = decoration.contrastColor.withValues(
          alpha: (decoration.contrastColor.a * 0.72 * alphaScale).clamp(
            0.0,
            1.0,
          ),
        );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(innerInset),
          Radius.circular(math.max(0.0, baseRadius - innerInset)),
        ),
        innerContrastPaint,
      );
    }

    // 4. 主琥珀金锐利实线空心环（2.5dp，100% 空心不遮挡 child）
    final mainInset = bw / 2;
    if (rect.width > mainInset * 2 && rect.height > mainInset * 2) {
      final mainPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = bw
        ..isAntiAlias = true
        ..color = decoration.ringColor.withValues(
          alpha: (decoration.ringColor.a * alphaScale).clamp(0.0, 1.0),
        );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect.deflate(mainInset),
          Radius.circular(math.max(0.0, baseRadius - mainInset)),
        ),
        mainPaint,
      );
    }
  }
}

/// 电视输入形态独立于内容频道；手机直接复用原有树与主题。
class TvApplicationScope extends StatefulWidget {
  const TvApplicationScope({super.key, required this.child});
  final Widget child;

  @override
  State<TvApplicationScope> createState() => _TvApplicationScopeState();
}

class _TvApplicationScopeState extends State<TvApplicationScope> {
  FocusNode? _lastFocus;
  FocusHighlightStrategy? _previousStrategy;

  @override
  void initState() {
    super.initState();
    if (PlatformEnvironmentService.isTelevision) {
      _previousStrategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      FocusManager.instance.addListener(_followFocus);
    }
  }

  void _followFocus() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || identical(focus, _lastFocus)) return;
    _lastFocus = focus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final focusedContext = focus.context;
      if (!mounted ||
          !focus.hasPrimaryFocus ||
          focusedContext == null ||
          !focusedContext.mounted) {
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          focusedContext,
          alignment: .5,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        ),
      );
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_followFocus);
    if (_previousStrategy != null) {
      FocusManager.instance.highlightStrategy = _previousStrategy!;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!PlatformEnvironmentService.isTelevision) return widget.child;
    final original = Theme.of(context);
    final baseTheme = original.brightness == Brightness.dark
        ? original
        : buildSilverSaltTheme(brightness: Brightness.dark);
    final tokens =
        baseTheme.extension<KazumiThemeTokens>() ?? KazumiThemeTokens.dark;
    final colors = baseTheme.colorScheme;
    final focusSide = WidgetStateProperty.resolveWith<BorderSide?>(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(
              color: kTvFocusRingColor,
              width: kTvFocusBorderWidth,
            )
          : null,
    );
    final focusOverlay = WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.focused)
          ? kTvFocusRingColor.withValues(alpha: .18)
          : null,
    );
    final buttonStyle = ButtonStyle(
      side: focusSide,
      overlayColor: focusOverlay,
      minimumSize: const WidgetStatePropertyAll(Size(52, 48)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    return Theme(
      data: baseTheme.copyWith(
        brightness: Brightness.dark,
        colorScheme: colors,
        scaffoldBackgroundColor: tokens.canvas,
        canvasColor: tokens.canvas,
        cardColor: tokens.surface1,
        cardTheme: baseTheme.cardTheme.copyWith(color: tokens.surface1),
        appBarTheme: baseTheme.appBarTheme.copyWith(
          backgroundColor: tokens.canvas,
          foregroundColor: tokens.textPrimary,
        ),
        dialogTheme: baseTheme.dialogTheme.copyWith(
          backgroundColor: tokens.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: tokens.hairlineStrong, width: 1),
          ),
        ),
        popupMenuTheme: baseTheme.popupMenuTheme.copyWith(
          color: tokens.surface2,
          textStyle: TextStyle(color: tokens.textPrimary),
        ),
        focusColor: kTvFocusRingColor.withValues(alpha: .22),
        // Theme.of 已按当前语言补齐字号，可直接用于电视缩放。
        textTheme: original.textTheme.apply(
          bodyColor: tokens.textPrimary,
          displayColor: tokens.textPrimary,
          fontSizeFactor: 1.08,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: buttonStyle.merge(baseTheme.filledButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: buttonStyle.merge(baseTheme.outlinedButtonTheme.style),
        ),
        textButtonTheme: TextButtonThemeData(
          style: buttonStyle.merge(baseTheme.textButtonTheme.style),
        ),
        iconButtonTheme: IconButtonThemeData(style: buttonStyle),
        listTileTheme: ListTileThemeData(
          textColor: tokens.textPrimary,
          iconColor: tokens.textSecondary,
          selectedTileColor: tokens.accentSoft,
        ),
      ),
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
            TraversalDirection.up,
          ),
          SingleActivator(LogicalKeyboardKey.arrowDown): DirectionalFocusIntent(
            TraversalDirection.down,
          ),
          SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(
            TraversalDirection.left,
          ),
          SingleActivator(LogicalKeyboardKey.arrowRight):
              DirectionalFocusIntent(TraversalDirection.right),
        },
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: widget.child,
        ),
      ),
    );
  }
}

/// 给已有 Material 控件增加可见双层锐利焦点光环，不额外创建一个可停留的焦点。
class TvFocusFrame extends StatefulWidget {
  const TvFocusFrame({super.key, required this.child, this.radius = 14});
  final Widget child;
  final double radius;

  @override
  State<TvFocusFrame> createState() => _TvFocusFrameState();
}

class _TvFocusFrameState extends State<TvFocusFrame> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (!PlatformEnvironmentService.isTelevision) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (value) => setState(() => _focused = value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          color: _focused
              ? kTvFocusRingColor.withValues(alpha: 0.08)
              : Colors.transparent,
        ),
        foregroundDecoration: buildTvFocusForegroundDecoration(
          focused: _focused,
          radius: widget.radius,
        ),
        child: widget.child,
      ),
    );
  }
}

/// 海报与导航采用单一焦点目标，返回上一页后恢复原条目的焦点。
class TvAction extends StatefulWidget {
  const TvAction({
    super.key,
    required this.child,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.label,
    this.radius = 14,
  });
  final Widget child;
  final FutureOr<void> Function()? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final String? label;
  final double radius;

  @override
  State<TvAction> createState() => _TvActionState();
}

class _TvActionState extends State<TvAction> {
  late final FocusNode _ownedFocus = FocusNode(
    debugLabel: widget.label ?? '电视操作',
  );
  FocusNode get _focus => widget.focusNode ?? _ownedFocus;
  bool _focused = false;

  Future<void> _activate() async {
    if (widget.onPressed == null) return;
    _focus.requestFocus();
    await widget.onPressed!();
    if (mounted &&
        _focus.canRequestFocus &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      _focus.requestFocus();
    }
  }

  @override
  void dispose() {
    _ownedFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!PlatformEnvironmentService.isTelevision) return widget.child;
    final tokens = KazumiThemeTokens.of(context);
    return Semantics(
      button: true,
      label: widget.label,
      selected: widget.selected,
      child: FocusableActionDetector(
        focusNode: _focus,
        autofocus: widget.autofocus,
        enabled: widget.onPressed != null,
        onFocusChange: (value) => setState(() => _focused = value),
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              unawaited(_activate());
              return null;
            },
          ),
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            gradient: _focused
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      kTvFocusRingColor.withValues(alpha: 0.20),
                      kTvFocusRingColor.withValues(alpha: 0.08),
                    ],
                  )
                : null,
            color: _focused
                ? null
                : widget.selected
                ? tokens.surface3
                : Colors.transparent,
            borderRadius: BorderRadius.circular(widget.radius),
            border: !widget.selected || _focused
                ? null
                : Border.all(color: tokens.accentBorder, width: 1),
          ),
          foregroundDecoration: buildTvFocusForegroundDecoration(
            focused: _focused,
            radius: widget.radius,
          ),
          child: ExcludeFocus(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed == null ? null : _activate,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 电视用对话列表代替小型下拉菜单；每个选项都有明确方向焦点。
class TvSelect<T> extends StatelessWidget {
  const TvSelect({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.autofocus = false,
  });
  final String label;
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T>? onChanged;
  final bool autofocus;

  String get _selectedLabel {
    for (final option in options) {
      if (option.$1 == value) return option.$2;
    }
    return '请选择';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return TvFocusFrame(
      radius: 12,
      child: OutlinedButton.icon(
        autofocus: autofocus,
        icon: Icon(Icons.expand_more_rounded, color: tokens.accent, size: 20),
        style: OutlinedButton.styleFrom(
          backgroundColor: tokens.surface2,
          side: BorderSide(color: tokens.hairlineStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
        onPressed: onChanged == null
            ? null
            : () async {
                final selected = await showDialog<T>(
                  context: context,
                  builder: (dialogContext) {
                    final dlgTokens = KazumiThemeTokens.of(dialogContext);
                    return AlertDialog(
                      title: Row(
                        children: [
                          Container(
                            width: 4,
                            height: 18,
                            decoration: BoxDecoration(
                              color: dlgTokens.accent,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Text(label)),
                        ],
                      ),
                      content: SizedBox(
                        width: 520,
                        height: options.length > 7
                            ? 380
                            : options.length * 56.0,
                        child: ListView.builder(
                          itemCount: options.length,
                          itemBuilder: (context, index) {
                            final option = options[index];
                            final isSelected = option.$1 == value;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: TvAction(
                                autofocus:
                                    isSelected ||
                                    (index == 0 &&
                                        !options.any(
                                          (item) => item.$1 == value,
                                        )),
                                selected: isSelected,
                                label: option.$2,
                                radius: 12,
                                onPressed: () => Navigator.of(
                                  dialogContext,
                                ).pop(option.$1),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          option.$2,
                                          style: TextStyle(
                                            color: isSelected
                                                ? dlgTokens.accent
                                                : dlgTokens.textPrimary,
                                            fontWeight: isSelected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                      if (isSelected)
                                        Icon(
                                          Icons.check_circle_rounded,
                                          color: dlgTokens.accent,
                                          size: 20,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: const Text('取消'),
                        ),
                      ],
                    );
                  },
                );
                if (context.mounted && selected != null) {
                  onChanged?.call(selected);
                }
              },
        label: Text(
          '$label：$_selectedLabel',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

/// 电视先聚焦搜索按钮，确认后再打开系统键盘，避免方向移动误唤起输入法。
class TvSearchBox extends StatefulWidget {
  const TvSearchBox({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSubmitted,
    this.enabled = true,
    this.autofocus = false,
  });
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onSubmitted;
  final bool enabled;
  final bool autofocus;

  @override
  State<TvSearchBox> createState() => _TvSearchBoxState();
}

class _TvSearchBoxState extends State<TvSearchBox> {
  final _focus = FocusNode(debugLabel: '电视搜索入口');
  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final hasText = widget.controller.text.isNotEmpty;
    return TvFocusFrame(
      radius: 12,
      child: OutlinedButton.icon(
        focusNode: _focus,
        autofocus: widget.autofocus,
        icon: Icon(Icons.search_rounded, color: tokens.accent, size: 20),
        style: OutlinedButton.styleFrom(
          backgroundColor: tokens.surface1,
          side: BorderSide(color: tokens.hairlineStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        ),
        onPressed: !widget.enabled
            ? null
            : () async {
                final value = await showDialog<String>(
                  context: context,
                  builder: (_) => _TvInputDialog(
                    initialValue: widget.controller.text,
                    hint: widget.hint,
                  ),
                );
                if (!mounted || value == null || value.trim().isEmpty) return;
                widget.controller.text = value.trim();
                widget.onSubmitted(widget.controller.text);
                _focus.requestFocus();
              },
        label: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            hasText ? widget.controller.text : widget.hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: hasText ? tokens.textPrimary : tokens.textSecondary,
              fontWeight: hasText ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

class _TvInputDialog extends StatefulWidget {
  const _TvInputDialog({required this.initialValue, required this.hint});
  final String initialValue;
  final String hint;
  @override
  State<_TvInputDialog> createState() => _TvInputDialogState();
}

class _TvInputDialogState extends State<_TvInputDialog> {
  late final _input = TextEditingController(text: widget.initialValue);
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.hint),
    content: SizedBox(
      width: 560,
      child: TextField(
        controller: _input,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search_rounded),
        ),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_input.text),
        child: const Text('搜索'),
      ),
    ],
  );
}
