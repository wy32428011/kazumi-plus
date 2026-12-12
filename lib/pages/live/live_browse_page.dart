import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 直播频道大厅：现代广播级看台设计，提供分组导览、收藏/最近置顶、EPG 实时进度与订阅管理入口。
class LiveBrowsePage extends StatefulWidget {
  const LiveBrowsePage({super.key, this.sourceService});

  final LiveSourceService? sourceService;

  @override
  State<LiveBrowsePage> createState() => _LiveBrowsePageState();
}

class _LiveBrowsePageState extends State<LiveBrowsePage> {
  late final LiveSourceService _service =
      widget.sourceService ?? inject<LiveSourceService>();
  String _selectedGroup = LiveSourceService.groupAll;

  @override
  void initState() {
    super.initState();
    unawaited(_service.ensureReady());
  }

  void _openChannel(LiveChannel channel, List<LiveChannel> groupChannels) {
    context.pushNamed(
      '/live/play',
      arguments: LivePlaybackArgs(
        channelId: channel.id,
        groupName: _selectedGroup,
        channels: groupChannels,
      ),
    );
  }

  int? _bestLatencyForChannel(LiveChannel channel) {
    int? best;
    for (final line in channel.lines) {
      final ms = _service.repository.lineLatencyMs(line.url);
      if (ms != null && ms > 0 && (best == null || ms < best)) {
        best = ms;
      }
    }
    return best;
  }

  IconData _iconForGroup(String group) {
    if (group == LiveSourceService.groupAll) return Icons.grid_view_rounded;
    if (group == LiveSourceService.groupFavorites) return Icons.star_rounded;
    if (group == LiveSourceService.groupRecent) return Icons.history_rounded;
    if (group.contains('央视') || group.toUpperCase().contains('CCTV')) {
      return Icons.account_balance_rounded;
    }
    if (group.contains('卫视')) return Icons.satellite_alt_rounded;
    if (group.contains('体育')) return Icons.sports_soccer_rounded;
    if (group.contains('电影') || group.contains('影视')) {
      return Icons.movie_outlined;
    }
    if (group.contains('新闻')) return Icons.newspaper_rounded;
    if (group.contains('少儿') || group.contains('动画')) {
      return Icons.auto_awesome_rounded;
    }
    return Icons.live_tv_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _service,
        _service.repository,
        _service.epgService,
      ]),
      builder: (context, _) {
        final groups = _service.availableGroups;
        if (!groups.contains(_selectedGroup)) {
          _selectedGroup = LiveSourceService.groupAll;
        }
        final channels = _service.channelsForGroup(_selectedGroup);
        final enabledSubCount = _service.repository.subscriptions
            .where((s) => s.enabled)
            .length;
        final now = DateTime.now();

        return ColoredBox(
          color: tokens.canvas,
          child: LayoutBuilder(
            builder: (context, outerConstraints) {
              final useSideRail =
                  outerConstraints.maxWidth >= 1080 && groups.isNotEmpty;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildToolbar(
                    context,
                    tokens,
                    totalCount: _service.channels.length,
                    enabledSubCount: enabledSubCount,
                    isCompact: outerConstraints.maxWidth < 600,
                  ),
                  if (!useSideRail && groups.isNotEmpty)
                    _buildHorizontalGroupBar(context, tokens, groups),
                  Expanded(
                    child: useSideRail
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildSideGroupRail(context, tokens, groups),
                              Expanded(
                                child: _buildBody(
                                  context,
                                  tokens,
                                  channels: channels,
                                  enabledSubCount: enabledSubCount,
                                  now: now,
                                ),
                              ),
                            ],
                          )
                        : _buildBody(
                            context,
                            tokens,
                            channels: channels,
                            enabledSubCount: enabledSubCount,
                            now: now,
                          ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildToolbar(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required int totalCount,
    required int enabledSubCount,
    required bool isCompact,
  }) {
    final statusText = _service.loading
        ? '正在同步直播频道与信号源…'
        : totalCount > 0
        ? '已聚合 $totalCount 个频道 · $enabledSubCount 个启用源'
        : enabledSubCount == 0
        ? '未启用直播订阅源'
        : '暂无缓存频道';
    final epgReady = _service.epgService.indexedChannelCount > 0;

    final statusPill = Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: _service.loading
                ? tokens.accentSoft
                : tokens.healthy.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: _service.loading
                  ? tokens.accent.withValues(alpha: 0.45)
                  : tokens.healthy.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _service.loading ? tokens.accent : tokens.healthy,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                'LIVE',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  color: _service.loading ? tokens.accent : tokens.healthy,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            statusText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (epgReady) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: tokens.accent.withValues(alpha: 0.38)),
            ),
            child: Text(
              'EPG 已就绪',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: tokens.accent,
              ),
            ),
          ),
        ],
      ],
    );

    final actionRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ToolbarPillButton(
          tokens: tokens,
          label: '搜索直播频道',
          text: isCompact ? null : '搜台',
          icon: Icons.search_rounded,
          iconColor: tokens.textSecondary,
          onPressed: () => context.pushNamed('/live/search'),
        ),
        const SizedBox(width: 6),
        _ToolbarPillButton(
          tokens: tokens,
          label: '刷新直播列表',
          text: '刷新',
          icon: Icons.refresh_rounded,
          iconColor: tokens.accent,
          loading: _service.loading,
          onPressed: _service.loading
              ? null
              : () => unawaited(_service.refreshAll(force: true)),
        ),
        const SizedBox(width: 6),
        _ToolbarPillButton(
          tokens: tokens,
          label: '直播源管理',
          text: '直播源',
          icon: Icons.tune_rounded,
          iconColor: tokens.textSecondary,
          onPressed: () => context.pushNamed('/live/sources'),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tokens.surface2, tokens.surface1],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.hairline),
        ),
        child: isCompact
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  statusPill,
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: actionRow,
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  Expanded(child: statusPill),
                  const SizedBox(width: 12),
                  actionRow,
                ],
              ),
      ),
    );
  }

  ChoiceChip _buildGroupChoiceChip(KazumiThemeTokens tokens, String group) {
    final selected = _selectedGroup == group;
    final displayLabel = group == LiveSourceService.groupFavorites
        ? '$group (${_service.favoriteChannels.length})'
        : group;
    return ChoiceChip(
      avatar: Icon(
        _iconForGroup(group),
        size: 14,
        color: selected ? tokens.accent : tokens.textMuted,
      ),
      label: Text(displayLabel),
      selected: selected,
      showCheckmark: false,
      shape: const StadiumBorder(),
      backgroundColor: tokens.surface1,
      selectedColor: tokens.accentSoft,
      side: BorderSide(
        color: selected
            ? tokens.accent.withValues(alpha: 0.72)
            : tokens.hairline,
      ),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? tokens.accent : tokens.textSecondary,
      ),
      onSelected: (_) => setState(() => _selectedGroup = group),
    );
  }

  Widget _buildHorizontalGroupBar(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<String> groups,
  ) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Row(
        children: [
          for (final group in groups)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 20,
                child: _buildGroupChoiceChip(tokens, group),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSideGroupRail(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<String> groups,
  ) {
    return Container(
      width: 206,
      margin: const EdgeInsets.fromLTRB(16, 2, 4, 20),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
            child: Text(
              '频道看台分组',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: tokens.textMuted,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final group in groups)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TvFocusFrame(
                          radius: 20,
                          child: _buildGroupChoiceChip(tokens, group),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required List<LiveChannel> channels,
    required int enabledSubCount,
    required DateTime now,
  }) {
    if (_service.loading && _service.channels.isEmpty) {
      return Center(
        child: CircularProgressIndicator(color: tokens.accent),
      );
    }
    if (channels.isEmpty) {
      final msg = enabledSubCount == 0
          ? '尚未启用任何直播订阅源，请在直播源管理中启用或添加 M3U / TXT 订阅。'
          : _service.lastError != null
          ? '加载直播源失败：${_service.lastError}'
          : '当前分组暂无可播频道，请切换分组或刷新直播源。';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 440),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: tokens.surface1,
              borderRadius: BorderRadius.circular(16),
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
                  ),
                  child: Icon(
                    Icons.live_tv_outlined,
                    size: 28,
                    color: tokens.accent,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  msg,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () =>
                          unawaited(_service.refreshAll(force: true)),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('重试拉取'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.pushNamed('/live/sources'),
                      icon: const Icon(Icons.tune_rounded, size: 18),
                      label: const Text('管理直播源'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    final isTv = PlatformEnvironmentService.isTelevision;
    return RefreshIndicator(
      color: tokens.accent,
      onRefresh: () => _service.refreshAll(force: true),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final crossAxisCount = width >= 1120
              ? 3
              : width >= 660
              ? 2
              : 1;
          final mainExtent = isTv ? 128.0 : 114.0;
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisExtent: mainExtent,
              crossAxisSpacing: 12,
              mainAxisSpacing: 10,
            ),
            itemCount: channels.length,
            itemBuilder: (context, index) {
              final channel = channels[index];
              final prog = _service.epgService.currentProgram(
                channel,
                now: now,
              );
              final nextProg = _service.epgService.nextProgram(
                channel,
                now: now,
              );
              final isFav = _service.repository.isFavorite(channel.id);
              return _LiveChannelCard(
                channel: channel,
                currentProgram: prog,
                nextProgram: nextProg,
                now: now,
                bestLatencyMs: _bestLatencyForChannel(channel),
                isFavorite: isFav,
                onTap: () => _openChannel(channel, channels),
                onToggleFavorite: () async {
                  await _service.repository.toggleFavorite(channel.id);
                  if (!context.mounted) return;
                  KazumiDialog.showToast(
                    message: _service.repository.isFavorite(channel.id)
                        ? '已收藏 ${channel.name}'
                        : '已取消收藏 ${channel.name}',
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _ToolbarPillButton extends StatelessWidget {
  const _ToolbarPillButton({
    required this.tokens,
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.onPressed,
    this.text,
    this.loading = false,
  });

  final KazumiThemeTokens tokens;
  final String label;
  final String? text;
  final IconData icon;
  final Color iconColor;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return TvAction(
      label: label,
      radius: 999,
      onPressed: onPressed,
      child: Material(
        color: tokens.surface2,
        shape: StadiumBorder(side: BorderSide(color: tokens.hairline)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          canRequestFocus: !PlatformEnvironmentService.isTelevision,
          onTap: onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: text == null ? 9 : 11,
              vertical: 6,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: tokens.accent,
                    ),
                  )
                else
                  Icon(icon, size: 15, color: iconColor),
                if (text != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    text!,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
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

class _LiveChannelCard extends StatefulWidget {
  const _LiveChannelCard({
    required this.channel,
    required this.now,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.currentProgram,
    this.nextProgram,
    this.bestLatencyMs,
  });

  final LiveChannel channel;
  final LiveEpgProgram? currentProgram;
  final LiveEpgProgram? nextProgram;
  final DateTime now;
  final int? bestLatencyMs;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  State<_LiveChannelCard> createState() => _LiveChannelCardState();
}

class _LiveChannelCardState extends State<_LiveChannelCard> {
  bool _hovered = false;

  static String _hhmm(DateTime dt) {
    final local = dt.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final channel = widget.channel;
    final prog = widget.currentProgram;
    final nextProg = widget.nextProgram;
    final shortCode = channel.name
        .replaceFirst(RegExp(r'^CCTV-?'), '')
        .trim();
    final fallbackBadge = shortCode.isEmpty
        ? 'TV'
        : shortCode.characters.take(2).toString();

    double? epgRatio;
    if (prog != null) {
      final totalMs = prog.end.difference(prog.start).inMilliseconds;
      if (totalMs > 0) {
        final elapsedMs = widget.now.difference(prog.start).inMilliseconds;
        epgRatio = (elapsedMs / totalMs).clamp(0.03, 1.0);
      }
    }

    final latency = widget.bestLatencyMs;
    final latencyColor = latency == null
        ? tokens.textMuted
        : latency < 450
        ? tokens.healthy
        : latency < 1100
        ? tokens.warning
        : tokens.danger;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvAction(
        key: ValueKey('live-ch-${channel.id}'),
        label: channel.name,
        radius: 14,
        onPressed: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: _hovered
                  ? [tokens.surface2, tokens.surface1]
                  : [tokens.surface1, tokens.surface1],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? tokens.accent.withValues(alpha: 0.5)
                  : tokens.hairline,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              canRequestFocus: !PlatformEnvironmentService.isTelevision,
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 10, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 58,
                              height: 42,
                              decoration: BoxDecoration(
                                color: tokens.surface2,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: tokens.hairline),
                              ),
                              clipBehavior: Clip.antiAlias,
                              alignment: Alignment.center,
                              child: channel.logoUrl.isNotEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: NetworkImgLayer(
                                        src: channel.logoUrl,
                                        width: 50,
                                        height: 34,
                                        fit: BoxFit.contain,
                                        borderRadius: BorderRadius.zero,
                                      ),
                                    )
                                  : Text(
                                      fallbackBadge,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w800,
                                        color: tokens.accent,
                                      ),
                                    ),
                            ),
                            Positioned(
                              right: -2,
                              top: -2,
                              child: Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: tokens.healthy,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: tokens.surface1,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      channel.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            color: tokens.textPrimary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  if (latency != null) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: latencyColor.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        '${latency}ms',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: latencyColor,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tokens.surface2,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: tokens.hairline,
                                      ),
                                    ),
                                    child: Text(
                                      '${channel.lines.length} 线',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: tokens.textSecondary,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                prog != null && prog.title.isNotEmpty
                                    ? '正在播出：${prog.title}'
                                    : '${channel.group} · ${channel.lines.first.subscriptionName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: prog != null
                                          ? tokens.textPrimary.withValues(
                                              alpha: 0.88,
                                            )
                                          : tokens.textSecondary,
                                      fontSize: 12,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        if (!PlatformEnvironmentService.isTelevision) ...[
                          const SizedBox(width: 4),
                          SizedBox(
                            width: 34,
                            height: 34,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: widget.isFavorite ? '取消收藏' : '收藏频道',
                              onPressed: widget.onToggleFavorite,
                              icon: Icon(
                                widget.isFavorite
                                    ? Icons.star_rounded
                                    : Icons.star_outline_rounded,
                                size: 20,
                                color: widget.isFavorite
                                    ? tokens.accent
                                    : tokens.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (prog != null)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (epgRatio != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: epgRatio,
                                minHeight: 3,
                                backgroundColor: tokens.surface3,
                                color: tokens.accent,
                              ),
                            ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                '${_hhmm(prog.start)}-${_hhmm(prog.end)}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: tokens.accent,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  nextProg != null && nextProg.title.isNotEmpty
                                      ? '稍后：${nextProg.title}'
                                      : channel.group,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: tokens.healthy,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              '实时直播信号',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: tokens.healthy,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (channel.lines.any((l) => l.isIpv6)) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.accentSoft,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '含 IPv6',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  color: tokens.accent,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              channel.lines.first.hostLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                fontSize: 10,
                                color: tokens.textMuted,
                              ),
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
    );
  }
}
