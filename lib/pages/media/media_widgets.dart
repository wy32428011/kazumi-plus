import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 频道筛选在片单和历史中共用，空值表示全部内容。
class MediaKindFilter extends StatelessWidget {
  const MediaKindFilter({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final MediaKind? selected;
  final ValueChanged<MediaKind?> onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          for (final kind in <MediaKind?>[null, ...MediaKind.vodValues])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 20,
                child: ChoiceChip(
                  label: Text(kind?.label ?? '全部'),
                  selected: selected == kind,
                  showCheckmark: false,
                  backgroundColor: tokens.surface1,
                  selectedColor: tokens.accentSoft,
                  shape: const StadiumBorder(),
                  side: BorderSide(
                    color: selected == kind
                        ? tokens.accent.withValues(alpha: 0.68)
                        : tokens.hairline,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: selected == kind
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: selected == kind
                        ? tokens.accent
                        : tokens.textSecondary,
                  ),
                  onSelected: (_) => onChanged(kind),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 曜石流光 2:3 电影海报簇卡片（支持聚簇作品 [WorkCluster]）。
///
/// 视觉守卫：
/// - 1dp 微光细边 + 14dp 影院圆角，支持桌面鼠标悬停琥珀金边框点亮（零 `BackdropFilter`）；
/// - 评分仅展示真实来源评分（非伪造），画质徽章仅消费 `mpv` 实播解码结果；
/// - 元数据精简至 1 行，层次清爽。
class WorkClusterCard extends StatefulWidget {
  const WorkClusterCard({
    super.key,
    required this.cluster,
    this.onTap,
    this.compact = false,
  });

  final WorkCluster cluster;
  final VoidCallback? onTap;
  final bool compact;

  @override
  State<WorkClusterCard> createState() => _WorkClusterCardState();
}

class _WorkClusterCardState extends State<WorkClusterCard> {
  bool _hovered = false;

  void _open(BuildContext context) {
    if (widget.onTap != null) {
      widget.onTap!();
      return;
    }
    context.pushNamed('/media/detail', arguments: widget.cluster);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final cluster = widget.cluster;
    final recommended = cluster.candidates.isNotEmpty
        ? cluster.recommendedCandidate
        : null;
    final verifiedBadge = recommended?.streamProfile?.uiBadgeText ?? '';
    final rating = cluster.ratingText.trim();
    final statusText = cluster.statusText.trim();
    final metaParts = <String>[
      if (cluster.year.isNotEmpty) cluster.year,
      if (statusText.isNotEmpty) statusText,
      if (statusText.isEmpty && cluster.region.isNotEmpty) cluster.region,
    ];

    return TvAction(
      key: ValueKey('cluster-${cluster.clusterKey}'),
      label: cluster.primaryTitle,
      radius: 14,
      onPressed: () => _open(context),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            canRequestFocus: !PlatformEnvironmentService.isTelevision,
            borderRadius: BorderRadius.circular(14),
            onTap: () => _open(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: tokens.surface1,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _hovered
                            ? tokens.accent.withValues(alpha: 0.65)
                            : tokens.hairline,
                        width: _hovered ? 1.2 : 1.0,
                      ),
                      boxShadow: _hovered
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.32),
                                blurRadius: 14,
                                offset: const Offset(0, 6),
                              ),
                            ]
                          : null,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) => NetworkImgLayer(
                            src: cluster.posterUrl,
                            width: constraints.maxWidth,
                            height: constraints.maxHeight,
                            borderRadius: BorderRadius.zero,
                          ),
                        ),
                        // 顶部微妙暗角，保证右上评分胶囊在浅色海报上依然高可读
                        const Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: 44,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x80080A0F),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        // 底部双段电影级曜石渐变压角
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 76,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Color(0x8C080A0F),
                                  Color(0xEB080A0F),
                                ],
                                stops: [0.0, 0.52, 1.0],
                              ),
                            ),
                          ),
                        ),
                        if (rating.isNotEmpty)
                          Positioned(
                            top: 7,
                            left: 7,
                            right: 7,
                            child: Align(
                              alignment: Alignment.topRight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.topRight,
                                child: _PosterPill(
                                  icon: Icons.star_rounded,
                                  text: rating,
                                  background: const Color(0xE00A0C10),
                                  foreground: KazumiThemeTokens.tungstenGold,
                                  borderColor: KazumiThemeTokens.tungstenGold
                                      .withValues(alpha: 0.52),
                                  bold: true,
                                ),
                              ),
                            ),
                          ),
                        if (verifiedBadge.isNotEmpty || cluster.sourceCount > 1)
                          Positioned(
                            left: 7,
                            right: 7,
                            bottom: 7,
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.bottomLeft,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (verifiedBadge.isNotEmpty)
                                      _PosterPill(
                                        text: verifiedBadge,
                                        background: const Color(0xE010131A),
                                        foreground:
                                            KazumiThemeTokens.tungstenGold,
                                        borderColor: KazumiThemeTokens
                                            .tungstenGold
                                            .withValues(alpha: 0.45),
                                        bold: true,
                                      ),
                                    if (verifiedBadge.isNotEmpty &&
                                        cluster.sourceCount > 1)
                                      const SizedBox(width: 4),
                                    if (cluster.sourceCount > 1)
                                      _PosterPill(
                                        icon: Icons.layers_rounded,
                                        text: '${cluster.sourceCount} 源',
                                        background: const Color(0xD910131A),
                                        foreground: const Color(0xFFF3F4F6),
                                        borderColor: const Color(0x52FFFFFF),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: widget.compact ? 6 : 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cluster.primaryTitle,
                        maxLines: widget.compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: _hovered ? tokens.accent : tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                          height: 1.26,
                        ),
                      ),
                      if (metaParts.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          metaParts.take(2).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: tokens.textSecondary,
                                fontSize: 12,
                              ),
                        ),
                      ],
                    ],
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

class _PosterPill extends StatelessWidget {
  const _PosterPill({
    required this.text,
    required this.background,
    required this.foreground,
    required this.borderColor,
    this.icon,
    this.bold = false,
  });

  final String text;
  final Color background;
  final Color foreground;
  final Color borderColor;
  final IconData? icon;
  final bool bold;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: borderColor, width: 0.8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 10.5, color: foreground),
          const SizedBox(width: 2.5),
        ],
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: foreground,
            fontSize: 10.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            height: 1.15,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

/// 单源作品卡片（用于单源回退模式与兼容调用）。
class SourceMediaCard extends StatefulWidget {
  const SourceMediaCard({super.key, required this.media});
  final MediaSummary media;

  @override
  State<SourceMediaCard> createState() => _SourceMediaCardState();
}

class _SourceMediaCardState extends State<SourceMediaCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final media = widget.media;
    final rating = media.ratingText.trim();
    final metaParts = <String>[
      if (media.year.isNotEmpty) media.year,
      if (media.statusText.isNotEmpty) media.statusText,
      if (media.statusText.isEmpty && media.region.isNotEmpty) media.region,
    ];
    return TvAction(
      key: ValueKey(media.ref.key),
      label: media.title,
      radius: 14,
      onPressed: () => context.pushNamed('/media/detail', arguments: media),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            canRequestFocus: !PlatformEnvironmentService.isTelevision,
            borderRadius: BorderRadius.circular(14),
            onTap: () => context.pushNamed('/media/detail', arguments: media),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    decoration: BoxDecoration(
                      color: tokens.surface1,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _hovered
                            ? tokens.accent.withValues(alpha: 0.65)
                            : tokens.hairline,
                        width: _hovered ? 1.2 : 1.0,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) => NetworkImgLayer(
                            src: media.posterUrl,
                            width: constraints.maxWidth,
                            height: constraints.maxHeight,
                            borderRadius: BorderRadius.zero,
                          ),
                        ),
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 60,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Color(0xD9080A0F),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (rating.isNotEmpty)
                          Positioned(
                            top: 7,
                            left: 7,
                            right: 7,
                            child: Align(
                              alignment: Alignment.topRight,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.topRight,
                                child: _PosterPill(
                                  icon: Icons.star_rounded,
                                  text: rating,
                                  background: const Color(0xE00A0C10),
                                  foreground: KazumiThemeTokens.tungstenGold,
                                  borderColor: KazumiThemeTokens.tungstenGold
                                      .withValues(alpha: 0.52),
                                  bold: true,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        media.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: _hovered ? tokens.accent : tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                          height: 1.26,
                        ),
                      ),
                      if (metaParts.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          metaParts.take(2).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: tokens.textSecondary,
                                fontSize: 12,
                              ),
                        ),
                      ],
                    ],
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

/// 收藏和历史使用本地快照展示，来源离线时也保留封面和标题。
class SourceMediaTile extends StatelessWidget {
  const SourceMediaTile({
    super.key,
    required this.media,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.foldedSourceCount = 1,
  });
  final MediaSummary media;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final int foldedSourceCount;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final channelLine = foldedSourceCount > 1
        ? '${media.ref.kind.label}  已关联 $foldedSourceCount 源'
        : '${media.ref.kind.label}  ${media.sourceName}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: TvFocusFrame(
        radius: 14,
        child: Material(
          color: tokens.surface1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: tokens.hairline, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 8,
            ),
            leading: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: tokens.hairline),
              ),
              clipBehavior: Clip.antiAlias,
              child: NetworkImgLayer(
                src: media.posterUrl,
                width: 48,
                height: 70,
                borderRadius: BorderRadius.zero,
              ),
            ),
            title: Text(
              media.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                [
                  channelLine,
                  if (subtitle?.isNotEmpty == true) subtitle!,
                ].join('\n'),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.38,
                ),
              ),
            ),
            isThreeLine: subtitle?.isNotEmpty == true,
            trailing: trailing,
            onTap:
                onTap ??
                () => context.pushNamed('/media/detail', arguments: media),
          ),
        ),
      ),
    );
  }
}

class MediaMessage extends StatelessWidget {
  const MediaMessage({
    super.key,
    required this.message,
    this.onRetry,
    this.actionLabel = '重试',
  });
  final String message;
  final VoidCallback? onRetry;
  final String actionLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
            decoration: BoxDecoration(
              color: tokens.surface1,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: tokens.hairline),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Icon(
                    Icons.local_movies_outlined,
                    size: 28,
                    color: tokens.accent,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.5,
                  ),
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 18),
                  TvFocusFrame(
                    radius: 20,
                    child: FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(actionLabel),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
