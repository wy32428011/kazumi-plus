import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/bangumi/sync_priority.dart';
import 'package:kazumi/modules/collect/collect_layout.dart';
import 'package:kazumi/modules/collect/collect_module.dart';
import 'package:kazumi/modules/collect/collect_sync_plan.dart';
import 'package:kazumi/modules/collect/collect_type.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/pages/collect/collect_controller.dart';
import 'package:kazumi/pages/collect/collect_library_view.dart';
import 'package:kazumi/pages/collect/collect_sync_dialog.dart';
import 'package:kazumi/pages/media/media_widgets.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class CollectPage extends StatefulWidget {
  const CollectPage({super.key, required this.controller});

  final CollectController controller;

  @override
  State<CollectPage> createState() => _CollectPageState();
}

class _CollectPageState extends State<CollectPage> with KazumiDialogOwner {
  CollectController get collectController => widget.controller;
  bool get _syncDialogOpen => dialogs.isRunning;
  final Set<int> _pendingIds = {};
  late CollectLayout _layout;
  final _sourceLibrary = SourceMediaLibrary.instance;
  final Set<String> _pendingSourceIds = {};
  final _mixedSearchController = TextEditingController();
  MediaKind? _kind;
  CollectType? _status;
  String _query = '';

  Future<bool> _syncStep(
    CollectSyncStep step, {
    required ValueChanged<String> onError,
    required void Function(String message, int current, int total) onProgress,
  }) => switch (step) {
    CollectSyncStep.webDav => collectController.syncCollectibles(
      onError: onError,
    ),
    CollectSyncStep.bangumi => collectController.syncCollectiblesBangumi(
      onError: onError,
      onProgress: onProgress,
    ),
    CollectSyncStep.upload => collectController.uploadCollectiblesToWebDav(
      onError: onError,
    ),
  };

  @override
  void initState() {
    super.initState();
    _layout = CollectLayout.fromValue(
      GStorage.getSetting(SettingsKeys.defaultCollectLayout),
    );
    collectController.loadCollectibles();
  }

  @override
  void dispose() {
    _mixedSearchController.dispose();
    super.dispose();
  }

  void _changeLayout(CollectLayout layout) {
    if (_layout == layout) return;
    setState(() => _layout = layout);
  }

  Future<void> _changeType(BangumiItem item, CollectType type) async {
    if (_syncDialogOpen || _pendingIds.contains(item.id)) return;
    setState(() => _pendingIds.add(item.id));
    try {
      await collectController.addCollect(item, type: type.value);
    } catch (_) {
      KazumiDialog.showToast(message: '修改收藏状态失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _pendingIds.remove(item.id));
    }
  }

  Future<void> _sync() async {
    if (_syncDialogOpen || _pendingIds.isNotEmpty) return;
    final plan = CollectSyncPlan(
      webDavEnabled: GStorage.getSetting(SettingsKeys.webDavEnable),
      webDavCollectiblesEnabled: GStorage.getSetting(
        SettingsKeys.webDavEnableCollect,
      ),
      bangumiEnabled: GStorage.getSetting(SettingsKeys.bangumiSyncEnable),
    );
    await dialogs.run((task) async {
      final destination = await task.show<CollectSyncDestination>(
        builder: (_) => CollectSyncDialog(
          plan: plan,
          priority: BangumiSyncPriority.fromValue(
            GStorage.getSetting(SettingsKeys.bangumiSyncPriority),
          ),
          onSync: _syncStep,
        ),
      );
      task.withContext(
        (context) => context.pushNamed(switch (destination) {
          CollectSyncDestination.webDavSettings => '/settings/webdav/',
          CollectSyncDestination.bangumiSettings => '/settings/bangumi/',
        }),
      );
    }, errorMessage: '同步未完成，请稍后重试');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final syncingDisabled = _syncDialogOpen || _pendingIds.isNotEmpty;

    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: SysAppBar(
        needTopOffset: false,
        toolbarHeight: 68,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 4,
              height: 18,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                color: tokens.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Flexible(
              child: Text(
                '片单',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Tooltip(
              message: '同步动漫收藏；影视片单保存在本机',
              child: TvFocusFrame(
                radius: 999,
                child: Material(
                  color: syncingDisabled ? tokens.surface1 : tokens.accentSoft,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: syncingDisabled
                          ? tokens.hairline
                          : tokens.accent.withValues(alpha: 0.45),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: syncingDisabled ? null : _sync,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.sync_rounded,
                            size: 17,
                            color: syncingDisabled
                                ? tokens.textMuted
                                : tokens.accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '同步动漫',
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: syncingDisabled
                                      ? tokens.textMuted
                                      : tokens.accent,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MediaKindFilter(
              selected: _kind,
              onChanged: (kind) => setState(() => _kind = kind),
            ),
            Expanded(
              child: _kind == MediaKind.anime
                  ? Observer(
                      builder: (context) => CollectLibraryView(
                        entries: collectController.collectibles.toList(),
                        showRating: GStorage.getSetting(
                          SettingsKeys.showRating,
                        ),
                        layout: _layout,
                        onLayoutChanged: _changeLayout,
                        canEdit: (item) =>
                            !_syncDialogOpen && !_pendingIds.contains(item.id),
                        onOpen: (item) =>
                            context.pushNamed('/info/', arguments: item),
                        onChangeType: (item, type) =>
                            unawaited(_changeType(item, type)),
                      ),
                    )
                  : AnimatedBuilder(
                      animation: _sourceLibrary,
                      builder: (context, _) =>
                          Observer(builder: (_) => _mixedLibrary()),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changeSourceStatus(
    FoldedSourceCollection folded,
    CollectType status,
  ) async {
    final entry = folded.primary;
    final key = entry.media.ref.key;
    if (_pendingSourceIds.contains(key)) return;
    setState(() => _pendingSourceIds.add(key));
    try {
      if (status == CollectType.none) {
        await _sourceLibrary.removeCollectionCluster(folded.linkedRefs);
      } else {
        await _sourceLibrary.setCollection(entry.media, status: status.value);
      }
    } catch (_) {
      KazumiDialog.showToast(message: '修改影视片单失败，请稍后重试。');
    } finally {
      if (mounted) setState(() => _pendingSourceIds.remove(key));
    }
  }

  Color _statusAccent(CollectType type, KazumiThemeTokens tokens) =>
      switch (type) {
        CollectType.watching => tokens.accent,
        CollectType.planToWatch => const Color(0xFF38BDF8),
        CollectType.watched => tokens.healthy,
        CollectType.onHold => tokens.warning,
        CollectType.abandoned => tokens.danger,
        CollectType.none => tokens.textMuted,
      };

  Widget _mixedLibrary() {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final query = _query.trim().toLowerCase();
    final animeEntries = collectController.collectibles.toList();
    final foldedSources = _sourceLibrary.foldedCollections(kind: _kind);

    final matchedWithoutStatus = <(int, DateTime, Object)>[
      if (_kind == null)
        for (final entry in animeEntries)
          if ('${entry.bangumiItem.nameCn} ${entry.bangumiItem.name}'
              .toLowerCase()
              .contains(query))
            (entry.type, entry.time, entry),
      for (final folded in foldedSources)
        if ('${folded.primary.media.title} ${folded.primary.media.sourceName}'
            .toLowerCase()
            .contains(query))
          (folded.primary.status, folded.primary.updatedAt, folded),
    ];

    int countForStatus(CollectType? status) {
      if (status == null) return matchedWithoutStatus.length;
      return matchedWithoutStatus
          .where((item) => item.$1 == status.value)
          .length;
    }

    final entries = [
      for (final item in matchedWithoutStatus)
        if (_status == null || item.$1 == _status!.value) (item.$2, item.$3),
    ]..sort((a, b) => b.$1.compareTo(a.$1));

    final statuses = <CollectType?>[
      null,
      for (final s in CollectType.values)
        if (s.isCollected) s,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        final maxWidth = constraints.maxWidth.clamp(0.0, 1360.0);
        final inset =
            (constraints.maxWidth - maxWidth) / 2 + (compact ? 16.0 : 28.0);
        final availWidth = constraints.maxWidth - inset * 2;
        final columns = availWidth >= 820 ? 2 : 1;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(inset, 2, inset, 8),
              child: Row(
                children: [
                  for (final s in statuses)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _MixedStatusPill(
                        label: s?.label ?? '全部状态',
                        count: countForStatus(s),
                        selected: _status == s,
                        accentColor: s == null
                            ? tokens.accent
                            : _statusAccent(s, tokens),
                        onTap: () => setState(() => _status = s),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 2, inset, 10),
              child: Row(
                children: [
                  Expanded(
                    child: PlatformEnvironmentService.isTelevision
                        ? TvSearchBox(
                            controller: _mixedSearchController,
                            hint: '搜索片单',
                            onSubmitted: (value) =>
                                setState(() => _query = value),
                          )
                        : TextField(
                            controller: _mixedSearchController,
                            onChanged: (value) =>
                                setState(() => _query = value),
                            style: textTheme.bodyMedium?.copyWith(
                              color: tokens.textPrimary,
                            ),
                            decoration: InputDecoration(
                              hintText: '搜索片单',
                              hintStyle: TextStyle(color: tokens.textMuted),
                              isDense: true,
                              filled: true,
                              fillColor: tokens.surface1,
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                size: 20,
                                color: tokens.textMuted,
                              ),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: '清除搜索',
                                      onPressed: () {
                                        _mixedSearchController.clear();
                                        setState(() => _query = '');
                                      },
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: tokens.hairline),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: tokens.accent,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface1,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: tokens.hairline),
                      ),
                      child: Text(
                        '共 ${entries.length} 部',
                        style: textTheme.labelMedium?.copyWith(
                          color: tokens.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? const MediaMessage(message: '片单中暂无符合条件的作品。')
                  : ListView.builder(
                      key: PageStorageKey(
                        'mixed-collection-${_kind?.name ?? 'all'}',
                      ),
                      padding: EdgeInsets.fromLTRB(inset, 2, inset, 28),
                      itemCount: (entries.length + columns - 1) ~/ columns,
                      itemBuilder: (context, row) {
                        final first = row * columns;
                        if (columns == 1) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _buildMixedCard(entries[first].$2),
                          );
                        }
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: _buildMixedCard(entries[first].$2),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: first + 1 < entries.length
                                      ? _buildMixedCard(entries[first + 1].$2)
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMixedCard(Object entry) {
    final tokens = KazumiThemeTokens.of(context);
    if (entry is FoldedSourceCollection) {
      final primary = entry.primary;
      final statusType = CollectType.fromValue(primary.status);
      final busy = _pendingSourceIds.contains(primary.media.ref.key);
      return _MixedCollectionTile(
        key: ValueKey(primary.media.ref.key),
        title: primary.media.title,
        coverUrl: primary.media.posterUrl,
        kindLabel: primary.media.ref.kind.label,
        sourceName: primary.media.sourceName,
        foldedSourceCount: entry.sourceCount,
        status: statusType,
        statusColor: _statusAccent(statusType, tokens),
        enabled: !busy,
        removeLabel: '移出片单',
        onTap: () => context.pushNamed('/media/detail', arguments: primary.media),
        onChangeStatus: (status) => _changeSourceStatus(entry, status),
      );
    }

    final anime = entry as CollectedBangumi;
    final item = anime.bangumiItem;
    final statusType = CollectType.fromValue(anime.type);
    final busy = _syncDialogOpen || _pendingIds.contains(item.id);
    return _MixedCollectionTile(
      key: ValueKey('bangumi-${item.id}'),
      title: item.nameCn.isEmpty ? item.name : item.nameCn,
      coverUrl: item.images['large'] ?? item.images['common'] ?? '',
      kindLabel: '动漫',
      sourceName: item.airDate.length >= 4 ? '${item.airDate.substring(0, 4)} 年' : '',
      foldedSourceCount: 1,
      status: statusType,
      statusColor: _statusAccent(statusType, tokens),
      enabled: !busy,
      removeLabel: '移出片单',
      onTap: () => context.pushNamed('/info/', arguments: item),
      onChangeStatus: (status) => _changeType(item, status),
    );
  }
}

class _MixedStatusPill extends StatelessWidget {
  const _MixedStatusPill({
    required this.label,
    required this.count,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: selected
            ? accentColor.withValues(alpha: 0.16)
            : tokens.surface1,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected
                ? accentColor.withValues(alpha: 0.65)
                : tokens.hairline,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? accentColor : tokens.textSecondary,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? accentColor
                        : tokens.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class _MixedCollectionTile extends StatelessWidget {
  const _MixedCollectionTile({
    super.key,
    required this.title,
    required this.coverUrl,
    required this.kindLabel,
    required this.sourceName,
    required this.foldedSourceCount,
    required this.status,
    required this.statusColor,
    required this.enabled,
    required this.removeLabel,
    required this.onTap,
    required this.onChangeStatus,
  });

  final String title;
  final String coverUrl;
  final String kindLabel;
  final String sourceName;
  final int foldedSourceCount;
  final CollectType status;
  final Color statusColor;
  final bool enabled;
  final String removeLabel;
  final VoidCallback onTap;
  final ValueChanged<CollectType> onChangeStatus;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return TvFocusFrame(
      radius: 14,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                children: [
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: coverUrl.isEmpty
                            ? Container(
                                width: 58,
                                height: 84,
                                color: tokens.surface2,
                                child: Icon(
                                  Icons.movie_outlined,
                                  color: tokens.textMuted,
                                ),
                              )
                            : NetworkImgLayer(
                                src: coverUrl,
                                width: 58,
                                height: 84,
                              ),
                      ),
                      if (foldedSourceCount > 1)
                        Positioned(
                          left: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xD90B0C0E),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: tokens.accent.withValues(alpha: 0.45),
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              '$foldedSourceCount 源',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: KazumiThemeTokens.tungstenGold,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.surface2,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: tokens.hairline),
                              ),
                              child: Text(
                                kindLabel,
                                style: textTheme.labelSmall?.copyWith(
                                  color: tokens.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                status.label,
                                style: textTheme.labelSmall?.copyWith(
                                  color: statusColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (sourceName.isNotEmpty)
                              Text(
                                sourceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.labelSmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  KazumiMenuButton(
                    enabled: enabled,
                    menuChildren: [
                      for (final item in CollectType.values)
                        KazumiMenuItem(
                          selected: item == status,
                          destructive: item == CollectType.none,
                          onPressed: !enabled || item == status
                              ? null
                              : () => onChangeStatus(item),
                          label: item == CollectType.none
                              ? removeLabel
                              : item.label,
                        ),
                    ],
                    builder: (context, toggle) => IconButton(
                      tooltip: '修改片单状态',
                      onPressed: enabled ? toggle : null,
                      icon: Icon(
                        Icons.more_horiz_rounded,
                        color: tokens.textSecondary,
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
  }
}
