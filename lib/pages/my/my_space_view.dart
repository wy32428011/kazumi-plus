import 'package:flutter/material.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/my/watch_stats.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum MyDestination {
  theme,
  player,
  danmaku,
  sourceHealth,
  rules,
  history,
  downloads,
  sync,
  storage,
  about,
}

/// 影视按来源历史条目计数，不混入原动漫集数或推算累计观看时长。
class _SourceFootprint {
  const _SourceFootprint(this.counts, this.latest);
  final Map<MediaKind, int> counts;
  final SourceHistory? latest;

  factory _SourceFootprint.from(List<SourceHistory> histories) {
    final counts = {
      for (final kind in MediaKind.vodValues)
        if (kind != MediaKind.anime) kind: 0,
    };
    final seen = <String>{};
    SourceHistory? latest;
    for (final history in histories) {
      final ref = history.media.ref;
      if (ref.kind == MediaKind.anime ||
          !MediaKind.vodValues.contains(ref.kind)) {
        continue;
      }
      if (seen.add(ref.key)) {
        counts.update(ref.kind, (count) => count + 1);
      }
      if (latest == null || history.updatedAt.isAfter(latest.updatedAt)) {
        latest = history;
      }
    }
    return _SourceFootprint(counts, latest);
  }

  int get totalSourceItems =>
      counts.values.fold<int>(0, (sum, item) => sum + item);

  String historyCaption(WatchStats anime) {
    if (latest == null) {
      return anime.watchedBangumiCount == 0 ? '暂无观看记录' : '查看观看记录';
    }
    return [
      '动漫 ${anime.watchedBangumiCount}',
      for (final entry in counts.entries)
        if (entry.value > 0) '${entry.key.label} ${entry.value}',
    ].join(' · ');
  }
}

class MySpaceView extends StatelessWidget {
  const MySpaceView({
    super.key,
    required this.stats,
    required this.onOpen,
    this.sourceHistories = const [],
    this.syncStatusLabel,
    this.sourceCollectionCount,
  });

  final WatchStats stats;
  final List<SourceHistory> sourceHistories;
  final ValueChanged<MyDestination> onOpen;
  final String? syncStatusLabel;
  final int? sourceCollectionCount;

  @override
  Widget build(BuildContext context) {
    final source = _SourceFootprint.from(sourceHistories);
    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth < 600 ? 16.0 : 28.0;
        final width = (constraints.maxWidth - inset * 2).clamp(0.0, 1200.0);
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 24;
        final wide = width >= 820 && !largeText;
        return SingleChildScrollView(
          key: const PageStorageKey('my-space'),
          padding: EdgeInsets.fromLTRB(inset, 12, inset, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1140),
              child: wide
                  ? _WideSpaceLayout(
                      stats: stats,
                      source: source,
                      syncStatusLabel: syncStatusLabel,
                      sourceCollectionCount: sourceCollectionCount,
                      onOpen: onOpen,
                    )
                  : _CompactSpaceLayout(
                      stats: stats,
                      source: source,
                      syncStatusLabel: syncStatusLabel,
                      sourceCollectionCount: sourceCollectionCount,
                      onOpen: onOpen,
                      stackTools: width < 310 || largeText,
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _WideSpaceLayout extends StatelessWidget {
  const _WideSpaceLayout({
    required this.stats,
    required this.source,
    required this.onOpen,
    this.syncStatusLabel,
    this.sourceCollectionCount,
  });

  final WatchStats stats;
  final _SourceFootprint source;
  final ValueChanged<MyDestination> onOpen;
  final String? syncStatusLabel;
  final int? sourceCollectionCount;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HeroOverviewBanner(
          syncStatusLabel: syncStatusLabel ?? '本机独立媒体库',
          sourceCollectionCount: sourceCollectionCount,
          onOpenSync: () => onOpen(MyDestination.sync),
          onOpenHealth: () => onOpen(MyDestination.sourceHealth),
        ),
        const SizedBox(height: 16),
        _WatchStatsPanel(
          bangumiCount: stats.watchedBangumiCount,
          episodeCount: stats.watchedEpisodeCount,
          source: source,
        ),
        const SizedBox(height: 20),
        _SectionHeading(
          title: '快捷工作台',
          subtitle: '跨频道媒体记录、离线缓存与片源规则中枢',
        ),
        const SizedBox(height: 12),
        _AdaptiveGridRow(
          gap: 14,
          children: [
            _DashboardFeatureCard(
              icon: Icons.history_rounded,
              accentColor: tokens.accent,
              title: '历史记录',
              badgeText:
                  '${stats.watchedBangumiCount + source.totalSourceItems}',
              caption: source.historyCaption(stats),
              onTap: () => onOpen(MyDestination.history),
            ),
            _DashboardFeatureCard(
              icon: Icons.download_rounded,
              accentColor: const Color(0xFF38BDF8),
              title: '离线下载',
              badgeText: stats.downloadTaskCount > 0
                  ? '${stats.downloadTaskCount}'
                  : null,
              caption: stats.downloadTaskCount == 0
                  ? '管理离线缓存内容'
                  : '${stats.downloadTaskCount} 集下载任务',
              onTap: () => onOpen(MyDestination.downloads),
            ),
            _DashboardFeatureCard(
              icon: Icons.extension_rounded,
              accentColor: const Color(0xFFA78BFA),
              title: '规则设置',
              caption: '管理动漫、影视与短剧片源规则',
              onTap: () => onOpen(MyDestination.rules),
            ),
            _DashboardFeatureCard(
              icon: Icons.monitor_heart_rounded,
              accentColor: tokens.healthy,
              title: '片源健康与智能选源',
              caption: '节点延迟评分与自动容灾策略',
              onTap: () => onOpen(MyDestination.sourceHealth),
            ),
          ],
        ),
        const SizedBox(height: 20),
        _SectionHeading(
          title: '影音偏好与系统维护',
          subtitle: '定制暗房放映视觉、播放解码、弹幕屏蔽与云端备份',
        ),
        const SizedBox(height: 12),
        _AdaptiveGridRow(
          gap: 14,
          children: [
            _CompactSettingCard(
              icon: Icons.palette_outlined,
              accentColor: tokens.accent,
              title: '外观设置',
              subtitle: '曜石暗色、OLED 纯黑与强调色',
              onTap: () => onOpen(MyDestination.theme),
            ),
            _CompactSettingCard(
              icon: Icons.play_circle_outline_rounded,
              accentColor: const Color(0xFF60A5FA),
              title: '播放设置',
              subtitle: '超分增强、硬解渲染与片头跳过',
              onTap: () => onOpen(MyDestination.player),
            ),
            _CompactSettingCard(
              icon: Icons.subtitles_outlined,
              accentColor: const Color(0xFFF472B6),
              title: '弹幕设置',
              subtitle: '弹幕样式、来源匹配与屏蔽规则',
              onTap: () => onOpen(MyDestination.danmaku),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _AdaptiveGridRow(
          gap: 14,
          children: [
            _CompactSettingCard(
              icon: Icons.cloud_sync_outlined,
              accentColor: tokens.healthy,
              title: '同步备份',
              subtitle: 'WebDAV 云端与 Bangumi 追番同步',
              onTap: () => onOpen(MyDestination.sync),
            ),
            _CompactSettingCard(
              icon: Icons.cleaning_services_outlined,
              accentColor: tokens.warning,
              title: '存储管理',
              subtitle: '图片磁盘缓存、播放缓存与运行日志',
              onTap: () => onOpen(MyDestination.storage),
            ),
            _CompactSettingCard(
              icon: Icons.info_outline_rounded,
              accentColor: tokens.textSecondary,
              title: '关于 Kazumi Plus',
              subtitle: '版本更新、项目源码与开源许可',
              onTap: () => onOpen(MyDestination.about),
            ),
          ],
        ),
      ],
    );
  }
}

class _CompactSpaceLayout extends StatelessWidget {
  const _CompactSpaceLayout({
    required this.stats,
    required this.source,
    required this.onOpen,
    required this.stackTools,
    this.syncStatusLabel,
    this.sourceCollectionCount,
  });

  final WatchStats stats;
  final _SourceFootprint source;
  final ValueChanged<MyDestination> onOpen;
  final bool stackTools;
  final String? syncStatusLabel;
  final int? sourceCollectionCount;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HeroOverviewBanner(
          compact: true,
          syncStatusLabel: syncStatusLabel ?? '本机独立媒体库',
          sourceCollectionCount: sourceCollectionCount,
          onOpenSync: () => onOpen(MyDestination.sync),
          onOpenHealth: () => onOpen(MyDestination.sourceHealth),
        ),
        const SizedBox(height: 12),
        _WatchStatsPanel(
          bangumiCount: stats.watchedBangumiCount,
          episodeCount: stats.watchedEpisodeCount,
          source: source,
          compact: true,
        ),
        const SizedBox(height: 12),
        _AdaptivePair(
          stack: stackTools,
          gap: 10,
          first: _DashboardFeatureCard(
            icon: Icons.history_rounded,
            accentColor: tokens.accent,
            title: '历史记录',
            caption: source.historyCaption(stats),
            compact: true,
            onTap: () => onOpen(MyDestination.history),
          ),
          second: _DashboardFeatureCard(
            icon: Icons.download_rounded,
            accentColor: const Color(0xFF38BDF8),
            title: '离线下载',
            caption: stats.downloadTaskCount == 0
                ? '管理离线内容'
                : '${stats.downloadTaskCount} 集下载任务',
            compact: true,
            onTap: () => onOpen(MyDestination.downloads),
          ),
        ),
        const SizedBox(height: 20),
        _MobileMenuGroup(
          title: '内容与偏好',
          entries: [
            _MobileMenuEntry(
              title: '片源健康与智能选源',
              subtitle: '测速评分、冷却状态与选源偏好',
              icon: Icons.monitor_heart_rounded,
              accentColor: tokens.healthy,
              onTap: () => onOpen(MyDestination.sourceHealth),
            ),
            _MobileMenuEntry(
              title: '规则设置',
              subtitle: '管理各频道的片源与在线仓库',
              icon: Icons.extension_rounded,
              accentColor: const Color(0xFFA78BFA),
              onTap: () => onOpen(MyDestination.rules),
            ),
            _MobileMenuEntry(
              title: '外观设置',
              subtitle: '深邃暗房、OLED 模式与主题配色',
              icon: Icons.palette_rounded,
              accentColor: tokens.accent,
              onTap: () => onOpen(MyDestination.theme),
            ),
            _MobileMenuEntry(
              title: '播放设置',
              subtitle: '解码超分、倍速手势与跳过片头',
              icon: Icons.play_circle_rounded,
              accentColor: const Color(0xFF60A5FA),
              onTap: () => onOpen(MyDestination.player),
            ),
            _MobileMenuEntry(
              title: '弹幕设置',
              subtitle: '弹幕字号透明度与关键词屏蔽',
              icon: Icons.subtitles_rounded,
              accentColor: const Color(0xFFF472B6),
              onTap: () => onOpen(MyDestination.danmaku),
            ),
          ],
        ),
        const SizedBox(height: 18),
        _MobileMenuGroup(
          title: '数据与应用',
          entries: [
            _MobileMenuEntry(
              title: '同步备份',
              subtitle: 'WebDAV 跨端同步与 Bangumi 关联',
              icon: Icons.cloud_sync_rounded,
              accentColor: tokens.healthy,
              onTap: () => onOpen(MyDestination.sync),
            ),
            _MobileMenuEntry(
              title: '存储管理',
              subtitle: '缓存释放、离线目录与诊断日志',
              icon: Icons.cleaning_services_rounded,
              accentColor: tokens.warning,
              onTap: () => onOpen(MyDestination.storage),
            ),
            _MobileMenuEntry(
              title: '关于 Kazumi Plus',
              subtitle: '检查版本更新、致谢与开源协议',
              icon: Icons.info_outline_rounded,
              accentColor: tokens.textSecondary,
              onTap: () => onOpen(MyDestination.about),
            ),
          ],
        ),
      ],
    );
  }
}

class _HeroOverviewBanner extends StatelessWidget {
  const _HeroOverviewBanner({
    required this.syncStatusLabel,
    required this.onOpenSync,
    required this.onOpenHealth,
    this.sourceCollectionCount,
    this.compact = false,
  });

  final String syncStatusLabel;
  final int? sourceCollectionCount;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenHealth;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: tokens.accent.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              tokens.accent.withValues(alpha: isDark ? 0.14 : 0.10),
              tokens.surface2,
            ),
            tokens.surface1,
          ],
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 22,
        vertical: compact ? 14 : 18,
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 40 : 46,
                height: compact ? 40 : 46,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.40),
                  ),
                ),
                child: Icon(
                  Icons.movie_filter_rounded,
                  color: tokens.accent,
                  size: compact ? 22 : 25,
                ),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '个人中心',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (compact
                              ? textTheme.titleMedium
                              : textTheme.titleLarge)
                          ?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: tokens.textPrimary,
                          ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      sourceCollectionCount != null &&
                              sourceCollectionCount! > 0
                          ? '$syncStatusLabel · 本机影视片单 $sourceCollectionCount 部'
                          : '$syncStatusLabel · 八大频道进度独立守护',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _BannerPillButton(
                icon: Icons.cloud_done_outlined,
                label: syncStatusLabel,
                accentColor: tokens.accent,
                onTap: onOpenSync,
              ),
              _BannerPillButton(
                icon: Icons.bolt_rounded,
                label: '片源诊断',
                accentColor: tokens.healthy,
                onTap: onOpenHealth,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BannerPillButton extends StatelessWidget {
  const _BannerPillButton({
    required this.icon,
    required this.label,
    required this.accentColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: tokens.surface1.withValues(alpha: 0.85),
        shape: StadiumBorder(
          side: BorderSide(color: accentColor.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: accentColor),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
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

class _WatchStatsPanel extends StatelessWidget {
  const _WatchStatsPanel({
    required this.bangumiCount,
    required this.episodeCount,
    required this.source,
    this.compact = false,
  });

  final int bangumiCount;
  final int episodeCount;
  final _SourceFootprint source;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: tokens.hairline),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 16 : 22,
        vertical: compact ? 14 : 18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.insights_rounded,
                  size: 16,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    compact ? '观看足迹' : '观看统计',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  '同一作品在不同片源的记录分别计数',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final allMetrics = <(int, String, bool)>[
                (bangumiCount, '动漫历史条目', true),
                (episodeCount, '动漫记录集数', false),
                for (final entry in source.counts.entries)
                  (entry.value, '${entry.key.label}历史条目', false),
              ];
              if (constraints.maxWidth >= 640) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < allMetrics.length; i++) ...[
                      if (i > 0)
                        Container(
                          width: 1,
                          height: 44,
                          margin: const EdgeInsets.symmetric(horizontal: 8),
                          color: tokens.hairline,
                        ),
                      Expanded(
                        child: _StatCount(
                          value: allMetrics[i].$1,
                          label: allMetrics[i].$2,
                          highlight: allMetrics[i].$3,
                        ),
                      ),
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _StatCount(
                          value: bangumiCount,
                          label: '动漫历史条目',
                          highlight: true,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 36,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        color: tokens.hairline,
                      ),
                      Expanded(
                        child: _StatCount(
                          value: episodeCount,
                          label: '动漫记录集数',
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Divider(height: 1, color: tokens.hairline),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final entry in source.counts.entries)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: _StatCount(
                              value: entry.value,
                              label: '${entry.key.label}历史条目',
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
          if (source.latest != null) ...[
            const SizedBox(height: 14),
            _LatestSourceHistory(history: source.latest!),
          ],
        ],
      ),
    );
  }
}

/// 时间和进度都取自最近一条真实落盘记录，不把当前进度累加为观看时长。
class _LatestSourceHistory extends StatelessWidget {
  const _LatestSourceHistory({required this.history});
  final SourceHistory history;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final local = history.updatedAt.toLocal();
    final date = MaterialLocalizations.of(context).formatShortDate(local);
    final time = TimeOfDay.fromDateTime(local).format(context);
    final position = Duration(milliseconds: history.positionMs);
    final progress =
        '${position.inMinutes}:${(position.inSeconds % 60).toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.hairline),
      ),
      child: Row(
        children: [
          Icon(Icons.play_circle_fill_rounded, size: 18, color: tokens.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '最近观看 · ${history.media.ref.kind.label} · $date $time\n'
              '${history.media.title} · ${history.episodeTitle} · 进度 $progress',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCount extends StatelessWidget {
  const _StatCount({
    required this.value,
    required this.label,
    this.highlight = false,
  });

  final int value;
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$value',
            style: theme.textTheme.headlineMedium?.copyWith(
              color: highlight ? tokens.accent : tokens.textPrimary,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: tokens.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Container(
          width: 3,
          height: 16,
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: tokens.accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Expanded(
          child: Wrap(
            spacing: 10,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: textTheme.titleMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                subtitle,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DashboardFeatureCard extends StatefulWidget {
  const _DashboardFeatureCard({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.caption,
    required this.onTap,
    this.badgeText,
    this.compact = false,
  });

  final IconData icon;
  final Color accentColor;
  final String title;
  final String caption;
  final String? badgeText;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<_DashboardFeatureCard> createState() => _DashboardFeatureCardState();
}

class _DashboardFeatureCardState extends State<_DashboardFeatureCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final borderColor = _hovered
        ? widget.accentColor.withValues(alpha: 0.55)
        : tokens.hairline;

    return TvFocusFrame(
      radius: 16,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: _hovered ? tokens.surface2 : tokens.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Semantics(
              button: true,
              child: InkWell(
                onTap: widget.onTap,
                child: Padding(
                  padding: EdgeInsets.all(widget.compact ? 14 : 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: widget.compact ? 36 : 40,
                            height: widget.compact ? 36 : 40,
                            decoration: BoxDecoration(
                              color: widget.accentColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color:
                                    widget.accentColor.withValues(alpha: 0.30),
                              ),
                            ),
                            child: Icon(
                              widget.icon,
                              size: widget.compact ? 19 : 21,
                              color: widget.accentColor,
                            ),
                          ),
                          const Spacer(),
                          if (widget.badgeText != null) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color:
                                    widget.accentColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                widget.badgeText!,
                                style: textTheme.labelSmall?.copyWith(
                                  color: widget.accentColor,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Icon(
                            Icons.arrow_outward_rounded,
                            size: 17,
                            color: _hovered
                                ? widget.accentColor
                                : tokens.textMuted,
                          ),
                        ],
                      ),
                      SizedBox(height: widget.compact ? 12 : 18),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.caption,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                              height: 1.35,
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
        ),
      ),
    );
  }
}

class _CompactSettingCard extends StatefulWidget {
  const _CompactSettingCard({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_CompactSettingCard> createState() => _CompactSettingCardState();
}

class _CompactSettingCardState extends State<_CompactSettingCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return TvFocusFrame(
      radius: 14,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: _hovered ? tokens.surface2 : tokens.surface1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? widget.accentColor.withValues(alpha: 0.45)
                  : tokens.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: widget.accentColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        widget.icon,
                        size: 20,
                        color: widget.accentColor,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: tokens.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileMenuEntry {
  const _MobileMenuEntry({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accentColor,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;
}

class _MobileMenuGroup extends StatelessWidget {
  const _MobileMenuGroup({
    required this.title,
    required this.entries,
  });

  final String title;
  final List<_MobileMenuEntry> entries;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: textTheme.labelLarge?.copyWith(
                color: tokens.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < entries.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 62,
                    endIndent: 16,
                    color: tokens.hairline,
                  ),
                TvFocusFrame(
                  radius: 12,
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: entries[i].onTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: entries[i].accentColor.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                entries[i].icon,
                                size: 19,
                                color: entries[i].accentColor,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entries[i].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodyLarge?.copyWith(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    entries[i].subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: tokens.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class MySettingsButton extends StatelessWidget {
  const MySettingsButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Tooltip(
      message: '全部设置',
      child: TvFocusFrame(
        radius: 999,
        child: Material(
          color: tokens.surface2,
          shape: StadiumBorder(side: BorderSide(color: tokens.hairline)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.tune_rounded, size: 18, color: tokens.accent),
                  const SizedBox(width: 6),
                  Text(
                    '设置',
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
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

class _AdaptiveGridRow extends StatelessWidget {
  const _AdaptiveGridRow({
    required this.children,
    this.gap = 14,
  });

  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }
}

class _AdaptivePair extends StatelessWidget {
  const _AdaptivePair({
    required this.first,
    required this.second,
    this.stack = false,
    this.gap = 12,
  });

  final Widget first;
  final Widget second;
  final bool stack;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (stack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          first,
          SizedBox(height: gap),
          second,
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: first),
          SizedBox(width: gap),
          Expanded(child: second),
        ],
      ),
    );
  }
}
