import 'package:flutter/material.dart';
import 'package:kazumi/services/player/skip_intro_outro_service.dart';

/// 跳过片头 / 片尾倒计时非阻塞暗房轻提示条。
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: evaluator,
      builder: (context, _) {
        final banner = evaluator.banner;
        final visible = banner != null;
        final duration = disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 180);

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
                          bottom: isTelevision ? 112 : 84,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: Material(
                            color: const Color(0xF0121316),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: const BorderSide(
                                color: Color(0xFFD8A85B),
                                width: 1,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    banner.kind == SkipBannerKind.introSkipped
                                        ? Icons.fast_forward_rounded
                                        : Icons.skip_next_rounded,
                                    size: 18,
                                    color: const Color(0xFFD8A85B),
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      banner.headline,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFFF3F4F6),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (banner.kind ==
                                      SkipBannerKind.introSkipped) ...[
                                    TextButton(
                                      style: _actionButtonStyle(),
                                      onPressed: onUndoIntroSkip,
                                      child: const Text('撤销'),
                                    ),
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
                                        color: Color(0xFFA1A7B3),
                                      ),
                                      onPressed: evaluator.dismissBanner,
                                    ),
                                  ] else ...[
                                    TextButton(
                                      style: _actionButtonStyle(),
                                      onPressed: onSkipNextNow,
                                      child: const Text('立即下一集'),
                                    ),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: const Color(
                                          0xFFA1A7B3,
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        minimumSize: const Size(0, 32),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: onStayThisEpisode,
                                      child: const Text(
                                        '留在本集',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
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
        );
      },
    );
  }

  static ButtonStyle _actionButtonStyle() => TextButton.styleFrom(
    foregroundColor: const Color(0xFFD8A85B),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    minimumSize: const Size(0, 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
  );
}
