import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/modules/collect/collect_type.dart';
import 'package:kazumi/modules/history/history_module.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/pages/collect/collect_controller.dart';
import 'package:kazumi/pages/history/history_controller.dart';
import 'package:kazumi/pages/history/history_list_view.dart';
import 'package:kazumi/pages/history/history_record_tile.dart';
import 'package:kazumi/pages/media/media_widgets.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/player/history_playback_service.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart'
    show RuleCancelToken;
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/device.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.controller});

  final HistoryController controller;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  bool _editing = false;
  bool _clearing = false;
  final Set<String> _deleting = {};
  final _sourceLibrary = SourceMediaLibrary.instance;
  final _mixedSearchController = TextEditingController();
  MediaKind? _kind;
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.controller.init();
  }

  @override
  void dispose() {
    _mixedSearchController.dispose();
    super.dispose();
  }

  Future<void> _deleteHistory(History history) async {
    if (_clearing || _deleting.contains(history.key)) return;
    setState(() => _deleting.add(history.key));
    try {
      await widget.controller.deleteHistory(history);
      if (mounted &&
          widget.controller.histories.isEmpty &&
          _sourceLibrary.histories.isEmpty) {
        setState(() => _editing = false);
      }
    } catch (_) {
      if (mounted) {
        KazumiDialog.showToast(context: context, message: '删除失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _deleting.remove(history.key));
    }
  }

  Future<void> _clearHistory() async {
    if (_clearing || _deleting.isNotEmpty) return;
    final tokens = KazumiThemeTokens.of(context);
    final confirmed = await KazumiDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: tokens.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: tokens.hairline),
        ),
        icon: Icon(Icons.delete_sweep_outlined, color: tokens.danger),
        title: const Text('清空历史记录？'),
        content: Text(
          '将删除全部频道的 ${widget.controller.histories.length + _sourceLibrary.histories.length} 条观看记录，包括动漫在线、缓存及影视记录。此操作无法撤销。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: tokens.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空全部'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await widget.controller.clearAll();
      for (final history in _sourceLibrary.histories) {
        await _sourceLibrary.removeHistory(history.media.ref);
      }
      if (mounted) setState(() => _editing = false);
    } catch (_) {
      if (mounted) {
        KazumiDialog.showToast(context: context, message: '清空失败，请稍后重试');
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return AnimatedBuilder(
      animation: _sourceLibrary,
      builder: (context, _) => Observer(
        builder: (context) {
          final entries = widget.controller.histories.toList();
          final hasAny =
              entries.isNotEmpty || _sourceLibrary.histories.isNotEmpty;

          return PopScope(
            canPop: !_editing,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop && _editing) {
                setState(() => _editing = false);
              }
            },
            child: Scaffold(
              backgroundColor: tokens.canvas,
              appBar: SysAppBar(
                title: Text(
                  '历史记录',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                actions: [
                  if (hasAny) ...[
                    if (_editing)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: IconButton(
                          tooltip: '清空全部历史记录',
                          style: IconButton.styleFrom(
                            backgroundColor:
                                tokens.danger.withValues(alpha: 0.14),
                            foregroundColor: tokens.danger,
                          ),
                          onPressed: _clearing || _deleting.isNotEmpty
                              ? null
                              : _clearHistory,
                          icon: const Icon(
                            Icons.delete_sweep_outlined,
                            size: 20,
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: _editing
                          ? FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                backgroundColor: tokens.accentSoft,
                                foregroundColor: tokens.accent,
                              ),
                              onPressed: _clearing
                                  ? null
                                  : () => setState(() => _editing = false),
                              child: const Text('完成'),
                            )
                          : IconButton(
                              tooltip: '管理历史记录',
                              style: IconButton.styleFrom(
                                backgroundColor: tokens.surface2,
                                foregroundColor: tokens.textPrimary,
                                side: BorderSide(color: tokens.hairline),
                              ),
                              onPressed: () => setState(() => _editing = true),
                              icon: const Icon(Icons.edit_outlined, size: 19),
                            ),
                    ),
                  ],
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
                          ? HistoryListView(
                              entries: entries,
                              editing: _editing,
                              itemBuilder: (history, borderRadius) =>
                                  _HistoryCard(
                                    history: history,
                                    borderRadius: borderRadius,
                                    editing: _editing,
                                    busy:
                                        _clearing ||
                                        _deleting.contains(history.key),
                                    onDelete: () => _deleteHistory(history),
                                  ),
                            )
                          : _mixedHistory(entries),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _deleteSourceHistory(FoldedSourceHistory folded) async {
    final key = folded.primary.media.ref.key;
    if (_clearing || _deleting.contains(key)) return;
    setState(() => _deleting.add(key));
    try {
      await _sourceLibrary.removeHistoryCluster(folded.linkedRefs);
      if (mounted &&
          widget.controller.histories.isEmpty &&
          _sourceLibrary.histories.isEmpty) {
        setState(() => _editing = false);
      }
    } catch (_) {
      KazumiDialog.showToast(message: '删除影视历史失败，请重试。');
    } finally {
      if (mounted) setState(() => _deleting.remove(key));
    }
  }

  Widget _mixedHistory(List<History> animeEntries) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final query = _query.trim().toLowerCase();
    final foldedSources = _sourceLibrary.foldedHistories(kind: _kind);
    final entries = <(DateTime, Object)>[
      if (_kind == null)
        for (final entry in animeEntries)
          if ('${entry.bangumiItem.name} ${entry.bangumiItem.nameCn} ${entry.adapterName}'
              .toLowerCase()
              .contains(query))
            (entry.lastWatchTime, entry),
      for (final folded in foldedSources)
        if ('${folded.primary.media.title} ${folded.primary.media.sourceName}'
            .toLowerCase()
            .contains(query))
          (folded.primary.updatedAt, folded),
    ]..sort((a, b) => b.$1.compareTo(a.$1));

    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = constraints.maxWidth.clamp(0.0, 980.0);
        final inset =
            (constraints.maxWidth - contentWidth) / 2 +
            (constraints.maxWidth < 600 ? 16.0 : 24.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 6, inset, 12),
              child: Row(
                children: [
                  Expanded(
                    child: PlatformEnvironmentService.isTelevision
                        ? TvSearchBox(
                            controller: _mixedSearchController,
                            hint: '搜索片名或来源',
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
                              hintText: '搜索片名或来源',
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
                  if (constraints.maxWidth >= 520) ...[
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
                        '${entries.length} 条记录',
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
                  ? const MediaMessage(message: '暂无符合条件的观看记录。')
                  : ListView.builder(
                      key: PageStorageKey(
                        'mixed-history-${_kind?.name ?? 'all'}',
                      ),
                      padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index].$2;
                        if (entry is History) {
                          return Padding(
                            key: ValueKey(entry.key),
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _HistoryCard(
                              history: entry,
                              onDelete: () => _deleteHistory(entry),
                              editing: _editing,
                              busy: _clearing || _deleting.contains(entry.key),
                              borderRadius: BorderRadius.circular(16),
                            ),
                          );
                        }
                        final folded = entry as FoldedSourceHistory;
                        final source = folded.primary;
                        final busy =
                            _clearing ||
                            _deleting.contains(source.media.ref.key);
                        return Padding(
                          key: ValueKey(source.media.ref.key),
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _SourceHistoryRecordTile(
                            folded: folded,
                            editing: _editing,
                            busy: busy,
                            onContinue: () => context.pushNamed(
                              '/media/detail',
                              arguments: source.media,
                            ),
                            onDelete: () => _deleteSourceHistory(folded),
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
}

class _SourceHistoryRecordTile extends StatelessWidget {
  const _SourceHistoryRecordTile({
    required this.folded,
    required this.editing,
    required this.busy,
    required this.onContinue,
    required this.onDelete,
  });

  final FoldedSourceHistory folded;
  final bool editing;
  final bool busy;
  final VoidCallback onContinue;
  final VoidCallback onDelete;

  static String _formatClock(Duration d) {
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return d.inHours > 0
        ? '${d.inHours}:$minutes:$seconds'
        : '${d.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    final source = folded.primary;
    final position = Duration(milliseconds: source.positionMs);
    final duration = Duration(milliseconds: source.durationMs);
    final hasDuration = source.durationMs > 0;
    final ratio = hasDuration
        ? (source.positionMs / source.durationMs).clamp(0.02, 1.0)
        : 0.0;
    final remainingMin = hasDuration && source.durationMs > source.positionMs
        ? ((source.durationMs - source.positionMs) / 60000).ceil()
        : 0;
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(source.updatedAt.toLocal());

    return TvFocusFrame(
      radius: 16,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: editing || busy ? null : onContinue,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.all(13),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 520;
                      return Row(
                        children: [
                          Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: source.media.posterUrl.isEmpty
                                    ? Container(
                                        width: 60,
                                        height: 86,
                                        color: tokens.surface2,
                                        child: Icon(
                                          Icons.movie_outlined,
                                          color: tokens.textMuted,
                                        ),
                                      )
                                    : NetworkImgLayer(
                                        src: source.media.posterUrl,
                                        width: 60,
                                        height: 86,
                                      ),
                              ),
                              if (folded.sourceCount > 1)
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
                                        color: tokens.accent.withValues(
                                          alpha: 0.45,
                                        ),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      '${folded.sourceCount} 源',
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
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  source.media.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.titleSmall?.copyWith(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  '${source.seasonName == null ? '' : '${source.seasonName} · '}${source.episodeTitle}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: tokens.surface2,
                                        borderRadius: BorderRadius.circular(5),
                                        border: Border.all(
                                          color: tokens.hairline,
                                        ),
                                      ),
                                      child: Text(
                                        source.media.ref.kind.label,
                                        style: textTheme.labelSmall?.copyWith(
                                          color: tokens.textSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      hasDuration
                                          ? '看到 ${_formatClock(position)} / ${_formatClock(duration)}'
                                                '${remainingMin > 0 ? ' · 剩 $remainingMin 分钟' : ''}'
                                          : '看到 ${_formatClock(position)}',
                                      style: textTheme.labelSmall?.copyWith(
                                        color: tokens.accent,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '${source.media.sourceName.isEmpty ? '' : '${source.media.sourceName} · '}$date',
                                      style: textTheme.labelSmall?.copyWith(
                                        color: tokens.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (editing)
                            IconButton(
                              tooltip: '删除记录',
                              style: IconButton.styleFrom(
                                backgroundColor: tokens.danger.withValues(
                                  alpha: 0.14,
                                ),
                                foregroundColor: tokens.danger,
                              ),
                              onPressed: busy ? null : onDelete,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 20,
                              ),
                            )
                          else ...[
                            if (wide)
                              FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: tokens.accentSoft,
                                  foregroundColor: tokens.accent,
                                  side: BorderSide(
                                    color: tokens.accent.withValues(alpha: 0.4),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                ),
                                onPressed: busy ? null : onContinue,
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                ),
                                label: const Text('续播'),
                              )
                            else
                              IconButton(
                                tooltip: '继续观看',
                                style: IconButton.styleFrom(
                                  backgroundColor: tokens.accentSoft,
                                  foregroundColor: tokens.accent,
                                ),
                                onPressed: busy ? null : onContinue,
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 20,
                                ),
                              ),
                            KazumiMenuButton(
                              enabled: !busy,
                              menuChildren: [
                                KazumiMenuItem(
                                  onPressed: onContinue,
                                  label: '详情与继续观看',
                                ),
                                const Divider(),
                                KazumiMenuItem(
                                  destructive: true,
                                  onPressed: onDelete,
                                  label: '删除记录',
                                ),
                              ],
                              builder: (context, toggle) => IconButton(
                                tooltip: '记录操作',
                                onPressed: busy ? null : toggle,
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
                if (hasDuration)
                  LinearProgressIndicator(
                    value: ratio,
                    minHeight: 3,
                    color: tokens.accent,
                    backgroundColor: tokens.surface2,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryCard extends StatefulWidget {
  const _HistoryCard({
    required this.history,
    required this.onDelete,
    required this.editing,
    required this.busy,
    required this.borderRadius,
  });

  final History history;
  final bool editing;
  final bool busy;
  final Future<void> Function() onDelete;
  final BorderRadius borderRadius;

  @override
  State<_HistoryCard> createState() => _HistoryCardState();
}

class _HistoryCardState extends State<_HistoryCard> with KazumiDialogOwner {
  final CollectController _collectController = inject<CollectController>();
  final HistoryPlaybackService _playbackService =
      inject<HistoryPlaybackService>();
  bool _updatingCollect = false;

  Future<void> _play() async {
    if (widget.editing || widget.busy || dialogs.isRunning) return;
    await dialogs.run((task) async {
      final cancelToken = RuleCancelToken();
      final result = await task.loading(
        message: '获取中',
        barrierDismissible: isDesktop(),
        onCancel: cancelToken.cancel,
        action: () =>
            _playbackService.open(widget.history, cancelToken: cancelToken),
      );
      switch (result) {
        case HistoryPlaybackReady(:final args):
          task.withContext(
            (context) => context.pushNamed('/video/', arguments: args),
          );
        case HistoryPlaybackUnavailable(:final reason):
          KazumiDialog.showToast(message: reason);
      }
    }, errorMessage: '暂时无法继续播放，请稍后重试');
  }

  Future<void> _changeCollect(CollectType type) async {
    if (_updatingCollect) return;
    setState(() => _updatingCollect = true);
    try {
      await _collectController.addCollect(
        widget.history.bangumiItem,
        type: type.value,
      );
    } catch (_) {
      KazumiDialog.showToast(message: '修改收藏状态失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _updatingCollect = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Observer(
      builder: (context) {
        _collectController.collectibles.length;
        return HistoryRecordTile(
          history: widget.history,
          borderRadius: widget.borderRadius,
          editing: widget.editing,
          busy: widget.busy,
          onPlay: _play,
          onDelete: widget.onDelete,
          onDetails: () => context.pushNamed(
            '/info/',
            arguments: widget.history.bangumiItem,
          ),
          collectType: CollectType.fromValue(
            _collectController.getCollectType(widget.history.bangumiItem),
          ),
          onChangeCollect: _updatingCollect ? null : _changeCollect,
        );
      },
    );
  }
}
