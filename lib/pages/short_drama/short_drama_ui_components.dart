import 'dart:collection';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 友好相对同步时间文案（仅在真实拉取成功后展示）。
String formatShortDramaRelativeTime(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final diff = (now ?? DateTime.now()).difference(at);
  if (diff.inSeconds < 45) return '刚刚同步';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前同步';
  if (diff.inHours < 24) return '${diff.inHours} 小时前同步';
  return '${diff.inDays} 天前同步';
}

/// 轻量封面取色氛围光晕背景（缩小至 48px 采样并内存缓存 24 条，零视频纹理回读开销）。
class ShortDramaCoverAmbientBackdrop extends StatefulWidget {
  const ShortDramaCoverAmbientBackdrop({
    super.key,
    required this.coverUrl,
    this.disabled = false,
    this.intensity = 0.24,
  });

  final String coverUrl;
  final bool disabled;
  final double intensity;

  @override
  State<ShortDramaCoverAmbientBackdrop> createState() =>
      _ShortDramaCoverAmbientBackdropState();
}

class _ShortDramaCoverAmbientBackdropState
    extends State<ShortDramaCoverAmbientBackdrop> {
  static final LinkedHashMap<String, Color> _paletteCache = LinkedHashMap();
  static const int _maxCacheEntries = 24;

  Color? _seedColor;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _resolveColor();
  }

  @override
  void didUpdateWidget(covariant ShortDramaCoverAmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverUrl != widget.coverUrl ||
        oldWidget.disabled != widget.disabled) {
      _resolveColor();
    }
  }

  void _resolveColor() {
    final gen = ++_gen;
    final url = widget.coverUrl.trim();
    if (widget.disabled || url.isEmpty) {
      _seedColor = null;
      return;
    }
    final cached = _paletteCache[url];
    if (cached != null) {
      _seedColor = cached;
      return;
    }
    _sampleCoverColor(url, gen);
  }

  Future<void> _sampleCoverColor(String url, int gen) async {
    try {
      final provider = ResizeImage(
        CachedNetworkImageProvider(url),
        width: 48,
        height: 48,
        allowUpscaling: false,
      );
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: Brightness.dark,
      );
      final picked = scheme.primary;
      _paletteCache[url] = picked;
      while (_paletteCache.length > _maxCacheEntries) {
        _paletteCache.remove(_paletteCache.keys.first);
      }
      if (mounted && gen == _gen) {
        setState(() => _seedColor = picked);
      }
    } catch (_) {
      // 取色失败优雅降级为默认底色，不影响任何功能。
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _seedColor;
    if (widget.disabled || color == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 360),
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.7, -0.8),
            radius: 1.45,
            colors: [
              color.withValues(alpha: widget.intensity),
              color.withValues(alpha: widget.intensity * 0.35),
              Colors.transparent,
            ],
            stops: const [0.0, 0.45, 1.0],
          ),
        ),
      ),
    );
  }
}

/// 片尾「即将连播下一集」悬浮倒计时条（可立即播放或取消连播）。
class ShortDramaUpcomingBanner extends StatelessWidget {
  const ShortDramaUpcomingBanner({
    super.key,
    required this.upcoming,
    required this.onPlayNow,
    required this.onCancel,
  });

  final ShortDramaUpcomingNext upcoming;
  final VoidCallback onPlayNow;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.dark;
    return Material(
      color: const Color(0xE6121620),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.accent.withValues(alpha: 0.45)),
      ),
      elevation: 6,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.skip_next_rounded, size: 18, color: tokens.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                '${upcoming.remainingSeconds}s 后连播 ${upcoming.episodeTitle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onCancel,
              child: Text(
                '取消',
                style: TextStyle(color: tokens.textSecondary, fontSize: 12),
              ),
            ),
            const SizedBox(width: 2),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: onPlayNow,
              child: const Text('立即播放', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 全剧播完结束态卡片（参考 HGuoX EndCard：3 部同类推荐 + 换一批轮换 + 重新看第 1 集 + 显式关闭）。
class ShortDramaEndCard extends StatelessWidget {
  const ShortDramaEndCard({
    super.key,
    required this.title,
    required this.totalEpisodes,
    required this.recommendations,
    required this.onSelectRecommendation,
    required this.onRefreshBatch,
    required this.onReplayFirst,
    required this.onClose,
    this.wrappedHint = '',
    this.canRefresh = false,
  });

  final String title;
  final int totalEpisodes;
  final List<ShortDramaItem> recommendations;
  final void Function(ShortDramaItem item) onSelectRecommendation;
  final VoidCallback onRefreshBatch;
  final VoidCallback onReplayFirst;
  final VoidCallback onClose;
  final String wrappedHint;
  final bool canRefresh;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.dark;
    return ColoredBox(
      color: const Color(0xBD07090F),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
              decoration: BoxDecoration(
                color: const Color(0xF0151A25),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: tokens.hairline),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: -4,
                    right: -4,
                    child: IconButton(
                      tooltip: '关闭',
                      onPressed: onClose,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 14,
                            height: 3,
                            decoration: BoxDecoration(
                              color: tokens.accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '本剧已看完',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary.withValues(alpha: 0.9),
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '共 ${totalEpisodes > 0 ? totalEpisodes : 1} 集',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: tokens.textMuted,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Text(
                            '你可能还想看',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: tokens.textSecondary,
                            ),
                          ),
                          const Spacer(),
                          if (canRefresh)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: onRefreshBatch,
                              icon: const Icon(Icons.refresh_rounded, size: 14),
                              label: const Text(
                                '换一批',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (recommendations.isNotEmpty)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (
                              var i = 0;
                              i < recommendations.take(3).length;
                              i++
                            ) ...[
                              if (i > 0) const SizedBox(width: 8),
                              Expanded(
                                child: _EndRecMiniCard(
                                  item: recommendations[i],
                                  onTap: () => onSelectRecommendation(
                                    recommendations[i],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            '暂无更多推荐，可返回大厅浏览热榜。',
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                      if (wrappedHint.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          wrappedHint,
                          style: TextStyle(
                            fontSize: 11,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: onReplayFirst,
                          icon: const Icon(Icons.replay_rounded, size: 18),
                          label: const Text('重新看第 1 集'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed: onClose,
                          child: const Text('返回继续看'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EndRecMiniCard extends StatelessWidget {
  const _EndRecMiniCard({required this.item, required this.onTap});

  final ShortDramaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.dark;
    return TvAction(
      label: '观看 ${item.title}',
      radius: 10,
      onPressed: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: item.coverUrl.isNotEmpty
                    ? LayoutBuilder(
                        builder: (context, constraints) => NetworkImgLayer(
                          src: item.coverUrl,
                          width: constraints.maxWidth,
                          height: constraints.maxHeight,
                          borderRadius: BorderRadius.zero,
                        ),
                      )
                    : ColoredBox(
                        color: tokens.surface2,
                        child: Icon(
                          Icons.theaters_rounded,
                          color: tokens.accent,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.25,
                color: tokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (item.episodeCount != null && item.episodeCount! > 0)
              Text(
                '共 ${item.episodeCount} 集',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: tokens.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}
