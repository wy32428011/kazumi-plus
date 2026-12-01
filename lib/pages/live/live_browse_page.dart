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

/// 直播频道大厅：提供分组浏览、收藏/最近置顶、EPG 正在播出展示与订阅管理入口。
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

        return ColoredBox(
          color: tokens.canvas,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(
                context,
                tokens,
                totalCount: _service.channels.length,
                enabledSubCount: enabledSubCount,
              ),
              if (groups.isNotEmpty) _buildGroupBar(context, tokens, groups),
              Expanded(
                child: _buildBody(
                  context,
                  tokens,
                  channels: channels,
                  enabledSubCount: enabledSubCount,
                ),
              ),
            ],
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
  }) {
    final statusText = _service.loading
        ? '正在同步直播列表…'
        : totalCount > 0
        ? '已聚合 $totalCount 个频道 · $enabledSubCount 个启用源'
        : enabledSubCount == 0
        ? '未启用直播订阅源'
        : '暂无缓存频道';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.live_tv_rounded,
                size: 16,
                color: _service.loading ? tokens.accent : tokens.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                statusText,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
              ),
              if (_service.epgService.indexedChannelCount > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: tokens.hairline),
                  ),
                  child: Text(
                    'EPG 已就绪',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TvAction(
                label: '刷新直播列表',
                radius: 8,
                onPressed: _service.loading
                    ? null
                    : () => unawaited(_service.refreshAll(force: true)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_service.loading)
                        SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: tokens.accent,
                          ),
                        )
                      else
                        Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: tokens.accent,
                        ),
                      const SizedBox(width: 5),
                      Text(
                        '刷新',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TvAction(
                label: '直播源管理',
                radius: 8,
                onPressed: () => context.pushNamed('/live/sources'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.tune_rounded,
                        size: 16,
                        color: tokens.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '直播源',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGroupBar(
    BuildContext context,
    KazumiThemeTokens tokens,
    List<String> groups,
  ) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Row(
        children: [
          for (final group in groups)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TvFocusFrame(
                radius: 8,
                child: ChoiceChip(
                  label: Text(
                    group == LiveSourceService.groupFavorites
                        ? '$group (${_service.favoriteChannels.length})'
                        : group,
                  ),
                  selected: _selectedGroup == group,
                  showCheckmark: false,
                  backgroundColor: tokens.surface1,
                  selectedColor: tokens.accentSoft,
                  side: BorderSide(
                    color: _selectedGroup == group
                        ? tokens.accent.withValues(alpha: 0.65)
                        : tokens.hairline,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: _selectedGroup == group
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: _selectedGroup == group
                        ? tokens.accent
                        : tokens.textSecondary,
                  ),
                  onSelected: (_) => setState(() => _selectedGroup = group),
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
  }) {
    if (_service.loading && _service.channels.isEmpty) {
      return const Center(child: CircularProgressIndicator());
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.live_tv_outlined,
                size: 44,
                color: tokens.accent.withValues(alpha: 0.8),
              ),
              const SizedBox(height: 12),
              Text(
                msg,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () =>
                        unawaited(_service.refreshAll(force: true)),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重试拉取'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.pushNamed('/live/sources'),
                    icon: const Icon(Icons.tune_rounded),
                    label: const Text('管理直播源'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final isTv = PlatformEnvironmentService.isTelevision;
    return RefreshIndicator(
      onRefresh: () => _service.refreshAll(force: true),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final crossAxisCount = width >= 1200
              ? 4
              : width >= 840
              ? 3
              : width >= 540
              ? 2
              : 1;
          final mainExtent = isTv ? 106.0 : 94.0;
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisExtent: mainExtent,
              crossAxisSpacing: 12,
              mainAxisSpacing: 10,
            ),
            itemCount: channels.length,
            itemBuilder: (context, index) {
              final channel = channels[index];
              final prog = _service.epgService.currentProgram(channel);
              final isFav = _service.repository.isFavorite(channel.id);
              return _LiveChannelCard(
                channel: channel,
                currentProgramTitle: prog?.title,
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

class _LiveChannelCard extends StatelessWidget {
  const _LiveChannelCard({
    required this.channel,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
    this.currentProgramTitle,
  });

  final LiveChannel channel;
  final String? currentProgramTitle;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final shortCode = channel.name
        .replaceFirst(RegExp(r'^CCTV-?'), '')
        .trim();
    final fallbackBadge = shortCode.isEmpty
        ? 'TV'
        : shortCode.characters.take(2).toString();
    final subtitleText =
        (currentProgramTitle != null && currentProgramTitle!.isNotEmpty)
        ? '正在播出：$currentProgramTitle'
        : channel.group;

    return TvAction(
      key: ValueKey('live-ch-${channel.id}'),
      label: channel.name,
      radius: 10,
      onPressed: onTap,
      child: Material(
        color: tokens.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: tokens.hairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          canRequestFocus: !PlatformEnvironmentService.isTelevision,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 60,
                  height: 44,
                  decoration: BoxDecoration(
                    color: tokens.surface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: tokens.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  child: channel.logoUrl.isNotEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(4),
                          child: NetworkImgLayer(
                            src: channel.logoUrl,
                            width: 52,
                            height: 36,
                            fit: BoxFit.contain,
                            borderRadius: BorderRadius.zero,
                          ),
                        )
                      : Text(
                          fallbackBadge,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: tokens.accent,
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitleText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surface2,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: tokens.hairline),
                            ),
                            child: Text(
                              '${channel.lines.length} 条线路',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: tokens.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              channel.lines.first.subscriptionName,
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
                  ),
                ),
                if (!PlatformEnvironmentService.isTelevision)
                  IconButton(
                    tooltip: isFavorite ? '取消收藏' : '收藏频道',
                    onPressed: onToggleFavorite,
                    icon: Icon(
                      isFavorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      color: isFavorite ? tokens.accent : tokens.textMuted,
                      size: 20,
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
