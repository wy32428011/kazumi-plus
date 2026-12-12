import 'package:flutter/material.dart';

import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum DanmakuDestination {
  chatRoom,
  remoteDanmaku,
}

Future<DanmakuDestination?> showDanmakuDestinationSheet(BuildContext context) {
  return showAdaptiveBottomSheet<DanmakuDestination>(
    context: context,
    builder: (context) {
      final tokens = KazumiThemeTokens.of(context);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MaterialBottomSheetHeader(
            title: '发送到',
            onClose: () => Navigator.of(context).pop(),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: materialBottomSheetContentPadding,
              child: Column(
                children: [
                  _DestinationCard(
                    tokens: tokens,
                    icon: Icons.groups_rounded,
                    title: '一起看聊天室',
                    subtitle: '与同房间的朋友聊天',
                    onTap: () =>
                        Navigator.of(context).pop(DanmakuDestination.chatRoom),
                  ),
                  const SizedBox(height: 10),
                  _DestinationCard(
                    tokens: tokens,
                    icon: Icons.subtitles_outlined,
                    title: '视频弹幕',
                    subtitle: '发送至远程弹幕库',
                    onTap: () => Navigator.of(
                      context,
                    ).pop(DanmakuDestination.remoteDanmaku),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _DestinationCard extends StatelessWidget {
  const _DestinationCard({
    required this.tokens,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final KazumiThemeTokens tokens;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: tokens.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: Icon(icon, color: tokens.accent, size: 20),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: tokens.textMuted,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
