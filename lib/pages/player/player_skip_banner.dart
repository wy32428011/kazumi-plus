import 'package:flutter/material.dart';
import 'package:kazumi/services/player/skip_intro_outro_service.dart';

/// 跳过片头 / 片尾倒计时非阻塞曜石微光胶囊通知条。
///
/// 严禁使用 BackdropFilter / ImageFilter.blur（防 Impeller 视频层崩溃）。
class PlayerSkipBanner extends StatelessWidget {
  const PlayerSkipBanner({
    super.key,
    required this.evaluator,
    required this.onUndoIntroSkip,
    required this.onSkipNextNow,
    required this.onStayThisEpisode,
    this.disableAnimations = false,
    this.isTelevision = false,
  });

  final SkipIntroOutroEvaluator evaluator;
  final VoidCallback onUndoIntroSkip;
  final VoidCallback onSkipNextNow;
  final VoidCallback onStayThisEpisode;
  final bool disableAnimations;
  final bool isTelevision;

  static const Color _surfaceTop = Color(0xF5161B26);
  static const Color _surfaceBottom = Color(0xF00D1017);
  static const Color _hairline = Color(0xFF2A3242);
  static const Color _amber = Color(0xFFE5B45B);
  static const Color _amberSoft = Color(0x28E5B45B);
  static const Color _amberBorder = Color(0x8AE5B45B);
  static const Color _onAmber = Color(0xFF110E08);
  static const Color _textPrimary = Color(0xFFF4F6FA);
  static const Color _textSecondary = Color(0xFFA2ABB8);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: evaluator,
      builder: (context, _) {
        final banner = evaluator.banner;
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
                    top: false,
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: EdgeInsets.only(
                          left: 16,
                          right: 16,
                          bottom: isTelevision ? 116 : 88,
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
                                      child: Icon(
                                        banner.kind ==
                                                SkipBannerKind.introSkipped
                                            ? Icons.fast_forward_rounded
                                            : Icons.skip_next_rounded,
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
                                    const SizedBox(width: 10),
                                    if (banner.kind ==
                                        SkipBannerKind.introSkipped) ...[
                                      TextButton(
                                        style: _subtlePillStyle(),
                                        onPressed: onUndoIntroSkip,
                                        child: const Text('撤销'),
                                      ),
                                      const SizedBox(width: 2),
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
                                        onPressed: evaluator.dismissBanner,
                                      ),
                                    ] else ...[
                                      TextButton(
                                        style: _primaryPillStyle(),
                                        onPressed: onSkipNextNow,
                                        child: const Text('立即下一集'),
                                      ),
                                      const SizedBox(width: 6),
                                      TextButton(
                                        style: _neutralPillStyle(),
                                        onPressed: onStayThisEpisode,
                                        child: const Text('留在本集'),
                                      ),
                                      const SizedBox(width: 2),
                                    ],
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

  static ButtonStyle _primaryPillStyle() => TextButton.styleFrom(
    foregroundColor: _onAmber,
    backgroundColor: _amber,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    minimumSize: const Size(0, 30),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
  );

  static ButtonStyle _subtlePillStyle() => TextButton.styleFrom(
    foregroundColor: _amber,
    backgroundColor: _amberSoft,
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
    minimumSize: const Size(0, 30),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(999),
      side: BorderSide(color: _amber.withValues(alpha: 0.45)),
    ),
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
  );

  static ButtonStyle _neutralPillStyle() => TextButton.styleFrom(
    foregroundColor: _textSecondary,
    backgroundColor: const Color(0x661A202C),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
    minimumSize: const Size(0, 30),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(999),
      side: const BorderSide(color: _hairline),
    ),
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
  );
}
