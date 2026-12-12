import 'package:flutter/material.dart';
import 'package:kazumi/modules/bangumi/episode_item.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class EpisodeCommentsPicker extends StatelessWidget {
  const EpisodeCommentsPicker({
    super.key,
    required this.episodes,
    required this.selectedEpisode,
  });

  final List<EpisodeInfo> episodes;
  final int selectedEpisode;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final type = Theme.of(context).textTheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: tokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: tokens.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '选择讨论分集',
                    style: type.titleLarge?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '切换想看的讨论，视频会继续播放。',
                    style: type.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.hairline),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                itemCount: episodes.length,
                separatorBuilder: (context, index) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final info = episodes[index];
                  final title = info.nameCn.isNotEmpty
                      ? info.nameCn
                      : info.name;
                  final selected = index + 1 == selectedEpisode;
                  final badge = '${info.readType().toUpperCase()} ${info.episode}'
                      .trim();
                  return Material(
                    color: selected ? tokens.accentSoft : tokens.surface2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: selected ? tokens.accent : tokens.hairline,
                        width: selected ? 1.2 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      selected: selected,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      leading: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: selected ? tokens.accent : tokens.surface3,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          badge,
                          style: TextStyle(
                            color: selected
                                ? tokens.onAccent
                                : tokens.textSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      title: Text(
                        title.isEmpty ? '第 ${info.episode} 集' : title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      trailing: Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.chevron_right_rounded,
                        size: 20,
                        color: selected ? tokens.accent : tokens.textMuted,
                      ),
                      onTap: () => Navigator.pop(context, index + 1),
                    ),
                  );
                },
              ),
            ),
            Divider(height: 1, color: tokens.hairline),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(minimumSize: const Size(64, 42)),
                  child: const Text('取消'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
