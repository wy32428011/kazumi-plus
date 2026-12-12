import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

class StateIconBadge extends StatelessWidget {
  const StateIconBadge({
    super.key,
    required this.icon,
    required this.size,
    required this.iconSize,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    final outerSize = size + 12;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: outerSize,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: outerSize,
              height: outerSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: backgroundColor.withValues(alpha: 0.28),
                border: Border.all(
                  color: foregroundColor.withValues(alpha: 0.18),
                  width: 1,
                ),
              ),
            ),
            ClipPath(
              clipper: const _StateShapeClipper(),
              child: ColoredBox(
                color: backgroundColor,
                child: SizedBox.square(
                  dimension: size,
                  child: Icon(icon, size: iconSize, color: foregroundColor),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StateShapeClipper extends CustomClipper<Path> {
  const _StateShapeClipper();

  static final _path = MaterialShapes.cookie4Sided.toPath();

  @override
  Path getClip(Size size) => _path.transform(
    Matrix4.diagonal3Values(size.width, size.height, 1).storage,
  );

  @override
  bool shouldReclip(_StateShapeClipper oldClipper) => false;
}

class StateActionButton extends StatelessWidget {
  const StateActionButton({
    super.key,
    required this.onPressed,
    required this.text,
    this.icon,
    this.reserveText,
  }) : _tonal = false;

  const StateActionButton.tonal({
    super.key,
    required this.onPressed,
    required this.text,
    this.icon,
    this.reserveText,
  }) : _tonal = true;

  final VoidCallback? onPressed;
  final String text;
  final IconData? icon;

  /// Reserves label space for a longer status without changing button size.
  final String? reserveText;
  final bool _tonal;

  static ButtonStyle styleOf(BuildContext context) {
    return ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(64, 46)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 22, vertical: 11),
      ),
      shape: WidgetStateProperty.resolveWith(
        (states) => RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            states.contains(WidgetState.pressed) ? 12 : 999,
          ),
        ),
      ),
      animationDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final baseStyle = styleOf(context);
    final effectiveStyle = _tonal
        ? baseStyle.copyWith(
            backgroundColor: WidgetStatePropertyAll(tokens.surface2),
            foregroundColor: WidgetStatePropertyAll(tokens.textPrimary),
            side: WidgetStatePropertyAll(
              BorderSide(color: tokens.hairlineStrong),
            ),
          )
        : baseStyle;
    final button = _tonal ? FilledButton.tonalIcon : FilledButton.icon;
    final label = Text(text, textAlign: TextAlign.center);
    return button(
      onPressed: onPressed,
      style: effectiveStyle,
      icon: icon == null ? null : Icon(icon, size: 19),
      label: reserveText == null
          ? label
          : Stack(
              alignment: Alignment.center,
              children: [
                Visibility(
                  visible: false,
                  maintainSize: true,
                  maintainState: true,
                  maintainAnimation: true,
                  child: Text(reserveText!, textAlign: TextAlign.center),
                ),
                label,
              ],
            ),
    );
  }
}
