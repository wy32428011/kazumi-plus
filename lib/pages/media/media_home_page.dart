import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/pages/f1/f1_browse_page.dart';
import 'package:kazumi/pages/live/live_browse_page.dart';
import 'package:kazumi/pages/media/source_browse_page.dart';
import 'package:kazumi/pages/popular/popular_controller.dart';
import 'package:kazumi/pages/popular/popular_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_browse_page.dart';
import 'package:kazumi/pages/sports_live/sports_live_browse_page.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/f1/f1_schedule_service.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/memory/app_memory_governor.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 底部「分类」面板向首页发送的频道切换请求。
final ValueNotifier<MediaKind?> homeChannelRequest = ValueNotifier(null);

/// 银盐放映室首页，提供频道切换和当前频道的搜索入口。
///
/// 保留原动漫页面及控制器，影视频道仅在首次打开时懒加载。
class MediaHomePage extends StatefulWidget {
  const MediaHomePage({super.key, required this.animeController});
  final PopularController animeController;

  @override
  State<MediaHomePage> createState() => _MediaHomePageState();
}

class _MediaHomePageState extends State<MediaHomePage> {
  late MediaKind _kind;
  // 按平台内存预算采用 LRU 限制同时挂载的频道大厅数量（TV/移动端最多 2 个，桌面端最多 3 个），
  // 防止切换一圈后 8 个完整流媒体大厅同时驻留内存。
  final List<MediaKind> _retainedTabs = [];
  final PageStorageBucket _pageStorageBucket = PageStorageBucket();
  VoidCallback? _unregisterMemoryTrim;

  @override
  void initState() {
    super.initState();
    _kind = MediaKind.parse(
      SourceMediaLibrary.instance.preference('home.kind'),
    );
    _retainedTabs.add(_kind);
    _unregisterMemoryTrim = AppMemoryGovernor.instance.registerTrimCallback(
      _onMemoryTrimRequested,
    );
    homeChannelRequest.addListener(_onChannelRequested);
  }

  void _onChannelRequested() {
    final kind = homeChannelRequest.value;
    if (kind != null && mounted) _select(kind);
  }

  @override
  void dispose() {
    homeChannelRequest.removeListener(_onChannelRequested);
    _unregisterMemoryTrim?.call();
    _unregisterMemoryTrim = null;
    super.dispose();
  }

  void _onMemoryTrimRequested({required bool aggressive}) {
    if (!aggressive || !mounted) return;
    if (_retainedTabs.length <= 1) return;
    final evicted = [
      for (final item in _retainedTabs)
        if (item != _kind) item,
    ];
    if (evicted.isEmpty) return;
    setState(() {
      _retainedTabs
        ..clear()
        ..add(_kind);
    });
    for (final kind in evicted) {
      _trimChannelMemory(kind);
    }
  }

  void _select(MediaKind kind) {
    final evicted = <MediaKind>[];
    setState(() {
      _kind = kind;
      _retainedTabs.remove(kind);
      _retainedTabs.add(kind);
      final maxRetained = AppMemoryGovernor.instance.maxRetainedChannelTabs;
      while (_retainedTabs.length > maxRetained) {
        final removed = _retainedTabs.removeAt(0);
        if (removed != kind) {
          evicted.add(removed);
        }
      }
    });
    for (final oldKind in evicted) {
      _trimChannelMemory(oldKind);
    }
    unawaited(
      SourceMediaLibrary.instance.setPreference('home.kind', kind.name),
    );
  }

  void _trimChannelMemory(MediaKind kind) {
    try {
      if (kind.isLive) {
        inject<LiveSourceService>().trimMemory();
        if (!_retainedTabs.any((k) => k.isF1 || k.isSportsLive)) {
          inject<LiveEpgService>().trimMemory();
        }
      } else if (kind.isSportsLive) {
        inject<SportsLiveSourceService>().trimMemory();
        inject<SportsLiveScheduleService>().trimMemory();
      } else if (kind.isF1) {
        inject<F1LiveService>().trimMemory();
        inject<F1ReplayService>().trimMemory();
        inject<F1ScheduleService>().trimMemory();
      } else if (kind.isShortDrama) {
        inject<HongguoCatalogService>().trimMemory();
        inject<ShortDramaSourceService>().trimMemory();
      } else if (kind != MediaKind.anime) {
        SourceBrowsePage.evictCachedSnapshot(kind);
      }
    } catch (_) {
      // 允许未注入完整根模块的独立 Widget 测试环境静默跳过。
    }
  }

  void _openSearch() {
    if (_kind == MediaKind.anime) {
      context.pushNamed('/search/');
    } else if (_kind.isLive) {
      context.pushNamed('/live/search');
    } else if (_kind.isF1) {
      context.pushNamed('/f1/search');
    } else if (_kind.isSportsLive) {
      context.pushNamed('/sports-live/search');
    } else if (_kind.isShortDrama) {
      context.pushNamed('/short-drama/search');
    } else {
      context.pushNamed(
        '/media/search',
        arguments: MediaSearchArgs(kind: _kind),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: KazumiThemeTokens.of(context).canvas,
      child: Column(
        children: [
          MediaChannelBar(
            selected: _kind,
            onSelected: _select,
            onSearch: _openSearch,
            // 手机竖屏的频道切换移到底部「分类」，顶部只保留标题和搜索。
            showTabs:
                PlatformEnvironmentService.isTelevision ||
                MediaQuery.orientationOf(context) != Orientation.portrait,
          ),
          Expanded(
            // 频道栏已经避开状态栏，内页不再重复预留顶部安全区。
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: PageStorage(
                bucket: _pageStorageBucket,
                child: IndexedStack(
                  index: _kind.index,
                  children: [
                    for (final kind in MediaKind.values)
                      ExcludeFocus(
                        excluding: kind != _kind,
                        child: !_retainedTabs.contains(kind)
                            ? const SizedBox.shrink()
                            : kind == MediaKind.anime
                            ? PopularPage(controller: widget.animeController)
                            : kind.isLive
                            ? const LiveBrowsePage()
                            : kind.isF1
                            ? const F1BrowsePage()
                            : kind.isSportsLive
                            ? const SportsLiveBrowsePage()
                            : kind.isShortDrama
                            ? const ShortDramaBrowsePage()
                            : SourceBrowsePage(
                                key: ValueKey(kind),
                                kind: kind,
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MediaChannelBar extends StatelessWidget {
  const MediaChannelBar({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.onSearch,
    this.showTabs = true,
  });

  final bool showTabs;
  final MediaKind selected;
  final ValueChanged<MediaKind> onSelected;
  final VoidCallback onSearch;

  static IconData iconFor(MediaKind kind) => switch (kind) {
    MediaKind.anime => Icons.auto_awesome_motion_rounded,
    MediaKind.tv => Icons.live_tv_rounded,
    MediaKind.movie => Icons.movie_creation_outlined,
    MediaKind.sports => Icons.emoji_events_outlined,
    MediaKind.sportsLive => Icons.sports_soccer_rounded,
    MediaKind.live => Icons.sensors_rounded,
    MediaKind.f1 => Icons.speed_rounded,
    MediaKind.shortDrama => Icons.smart_display_outlined,
  };

  String get _searchPlaceholder => selected == MediaKind.anime
      ? '搜索番剧名称…'
      : selected.isLive
      ? '搜索电视频道或节目…'
      : selected.isF1
      ? '搜索 F1 直播、分站或回放…'
      : selected.isSportsLive
      ? '搜索体育频道、联赛或实时赛事…'
      : selected.isShortDrama
      ? '搜索红果短剧片名…'
      : '全源聚合搜索${selected.label}…';

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isTv = PlatformEnvironmentService.isTelevision;
    final bottomTint = Color.lerp(tokens.surface1, tokens.canvas, 0.5)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [tokens.surface1, bottomTint],
        ),
        border: Border(bottom: BorderSide(color: tokens.hairline)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: isTv
              ? const EdgeInsets.fromLTRB(24, 14, 24, 12)
              : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: isTv
              ? _buildTvHeader(context, tokens)
              : LayoutBuilder(
                  builder: (context, constraints) => _buildStandardHeader(
                    context,
                    tokens,
                    maxWidth: constraints.maxWidth,
                    compact:
                        constraints.maxWidth < 680 ||
                        MediaQuery.textScalerOf(context).scale(14) > 18,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildTvHeader(BuildContext context, KazumiThemeTokens tokens) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: tokens.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: tokens.hairline),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < MediaKind.values.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _buildTvChannelPill(
                        context,
                        tokens,
                        MediaKind.values[i],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TvAction(
                label: '搜索${selected.label}',
                radius: 12,
                onPressed: onSearch,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        tokens.surface3,
                        tokens.surface2,
                      ],
                    ),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: tokens.accent.withValues(alpha: 0.42),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '搜索${selected.label}',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTvChannelPill(
    BuildContext context,
    KazumiThemeTokens tokens,
    MediaKind kind,
  ) {
    final active = selected == kind;
    return TvAction(
      label: kind.label,
      selected: active,
      radius: 11,
      onPressed: () => onSelected(kind),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
        decoration: BoxDecoration(
          gradient: active
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    tokens.accent.withValues(alpha: 0.24),
                    tokens.accentSoft,
                  ],
                )
              : null,
          color: active ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active
                ? tokens.accent.withValues(alpha: 0.72)
                : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              iconFor(kind),
              size: 16,
              color: active ? tokens.accent : tokens.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              kind.label,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: active ? tokens.accent : tokens.textSecondary,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStandardHeader(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required double maxWidth,
    required bool compact,
  }) {
    final tabs = [
      for (final kind in MediaKind.values)
        _channelTab(context, tokens, kind, compact: compact),
    ];
    final switcher = Container(
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        color: tokens.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.hairline),
      ),
      child: compact
          ? Wrap(
              alignment: WrapAlignment.spaceEvenly,
              spacing: 2,
              runSpacing: 2,
              children: tabs,
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < tabs.length; i++) ...[
                  if (i > 0) const SizedBox(width: 2),
                  tabs[i],
                ],
              ],
            ),
    );

    final searchPill = compact
        ? DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [tokens.surface3, tokens.surface2],
              ),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: tokens.accent.withValues(alpha: 0.36),
              ),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(13),
              clipBehavior: Clip.antiAlias,
              child: SizedBox.square(
                dimension: kMinInteractiveDimension,
                child: IconButton(
                  tooltip: '搜索${selected.label}',
                  onPressed: onSearch,
                  icon: Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: tokens.accent,
                  ),
                ),
              ),
            ),
          )
        : Tooltip(
            message: '搜索${selected.label}',
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [tokens.surface3, tokens.surface2],
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: tokens.accent.withValues(alpha: 0.34),
                ),
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(22),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: onSearch,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.search_rounded,
                            size: 14,
                            color: tokens.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: maxWidth >= 1120 ? 190 : 140,
                          ),
                          child: Text(
                            _searchPlaceholder,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: tokens.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );

    return Row(
      children: [
        if (!showTabs)
          Expanded(
            child: Text(
              selected.label,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w800,
              ),
            ),
          )
        else if (compact)
          Expanded(child: switcher)
        else
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: switcher,
              ),
            ),
          ),
        const SizedBox(width: 8),
        searchPill,
      ],
    );
  }

  Widget _channelTab(
    BuildContext context,
    KazumiThemeTokens tokens,
    MediaKind kind, {
    required bool compact,
  }) {
    final active = selected == kind;
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onSelected(kind),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            constraints: compact
                ? const BoxConstraints(
                    minWidth: kMinInteractiveDimension,
                    minHeight: kMinInteractiveDimension,
                  )
                : const BoxConstraints(minHeight: 36),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 5 : 12,
              vertical: compact ? 6 : 7,
            ),
            decoration: BoxDecoration(
              gradient: active
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        tokens.accent.withValues(alpha: 0.24),
                        tokens.accentSoft,
                      ],
                    )
                  : null,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active
                    ? tokens.accent.withValues(alpha: 0.55)
                    : Colors.transparent,
                width: 1,
              ),
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: compact
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          kind.label,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: active
                                    ? tokens.accent
                                    : tokens.textSecondary,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                        ),
                        const SizedBox(height: 2),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: active ? 12 : 0,
                          height: 2,
                          decoration: BoxDecoration(
                            color: active ? tokens.accent : Colors.transparent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          iconFor(kind),
                          size: 14.5,
                          color: active ? tokens.accent : tokens.textMuted,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          kind.label,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: active
                                    ? tokens.accent
                                    : tokens.textSecondary,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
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
