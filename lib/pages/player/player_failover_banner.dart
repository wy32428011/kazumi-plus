import 'package:flutter/material.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';

/// 播中自动容灾非阻塞曜石微光胶囊通知条。
///
/// 严禁使用 BackdropFilter / ImageFilter.blur（防 Impeller 视频层崩溃）。
class PlayerFailoverBanner extends StatelessWidget {
  const PlayerFailoverBanner({
    super.key,
    required this.features,
    this.disableAnimations = false,
  });

  final PlayerSourceSwitchingFeatures features;
  final bool disableAnimations;

  static const Color _surfaceTop = Color(0xF5161B26);
  static const Color _surfaceBottom = Color(0xF00D1017);
  static const Color _amber = Color(0xFFE5B45B);
  static const Color _amberSoft = Color(0x28E5B45B);
  static const Color _amberBorder = Color(0x8AE5B45B);
  static const Color _textPrimary = Color(0xFFF4F6FA);
  static const Color _textSecondary = Color(0xFFA2ABB8);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: features.sourceChanges,
      builder: (context, _) {
        final banner = features.failoverBanner;
        final visible = banner != null;
        final duration = disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 190);

        return IgnorePointer(
          ignoring: !visible,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: banner == null
                ? const SizedBox.shrink()
                : SafeArea(
                    bottom: false,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(
                          top: 58,
                          left: 16,
                          right: 16,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 540),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [_surfaceTop, _surfaceBottom],
                              ),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: _amberBorder,
                                width: 1,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x78000000),
                                  blurRadius: 20,
                                  offset: Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Material(
                              type: MaterialType.transparency,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  10,
                                  7,
                                  8,
                                  7,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 28,
                                      height: 28,
                                      decoration: const BoxDecoration(
                                        color: _amberSoft,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.swap_horiz_rounded,
                                        size: 16,
                                        color: _amber,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Text(
                                        banner.headline,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    if (banner.canUndo) ...[
                                      const SizedBox(width: 10),
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          foregroundColor: _amber,
                                          backgroundColor: _amberSoft,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 5,
                                          ),
                                          minimumSize: const Size(0, 30),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                            side: BorderSide(
                                              color: _amber.withValues(
                                                alpha: 0.45,
                                              ),
                                            ),
                                          ),
                                        ),
                                        onPressed: () =>
                                            features.undoLastFailover(),
                                        child: const Text(
                                          '切回原源',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(width: 4),
                                    IconButton(
                                      tooltip: '关闭提示',
                                      visualDensity: VisualDensity.compact,
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 28,
                                        minHeight: 28,
                                      ),
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: _textSecondary,
                                      ),
                                      onPressed: features.dismissFailoverBanner,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}
