import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/short_drama/short_drama_ui_components.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_end_pool.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// 红果短剧详情与选集页：封面氛围光晕、多源真实测速与冷却状态、自动定位续播分段、标签屏蔽与同类推荐。
class ShortDramaDetailPage extends StatefulWidget {
  const ShortDramaDetailPage({
    super.key,
    required this.item,
    this.sourceService,
    this.catalogService,
    this.urlLauncher,
  });

  final ShortDramaItem item;
  final ShortDramaSourceService? sourceService;
  final HongguoCatalogService? catalogService;
  final Future<bool> Function(Uri uri)? urlLauncher;

  @override
  State<ShortDramaDetailPage> createState() => _ShortDramaDetailPageState();
}

class _ShortDramaDetailPageState extends State<ShortDramaDetailPage> {
  static const int _chunkSize = 30;

  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();
  late final HongguoCatalogService? _catalogService =
      widget.catalogService ?? _tryInjectCatalog();
  late final bool _disableAnimations = _readDisableAnimations();

  List<ShortDramaResolvedLine> _lines = const [];
  int _selectedLineIndex = 0;
  int _chunkIndex = 0;
  bool _loading = true;
  String? _error;

  ShortDramaEndPool? _endPool;
  List<ShortDramaItem> _relatedBatch = const [];
  String _relatedHint = '';

  static HongguoCatalogService? _tryInjectCatalog() {
    try {
      return inject<HongguoCatalogService>();
    } catch (_) {
      return null;
    }
  }

  static bool _readDisableAnimations() {
    try {
      return GStorage.getSetting(SettingsKeys.playerDisableAnimations);
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    _initRecommendations();
    unawaited(_loadLines());
  }

  void _initRecommendations() {
    final poolCandidates = <ShortDramaItem>[
      if (_catalogService != null) ...[
        ..._catalogService.itemsFor(HongguoBoard.hotPlay),
        ..._catalogService.itemsFor(HongguoBoard.newRank),
        ..._catalogService.itemsFor(HongguoBoard.comicHot),
      ],
      ..._sourceService.latestItemsFor(ShortDramaCategory.all),
    ];
    if (poolCandidates.isEmpty) return;
    final repo = _sourceService.repository;
    _endPool = ShortDramaEndPool.build(
      current: widget.item,
      candidates: poolCandidates,
      isBlocked: (item) => repo.blockedTagReason(item.tags) != null,
    );
    final batch = _endPool!.nextBatch();
    _relatedBatch = batch.items;
    _relatedHint = batch.wrapped ? '推荐已轮完一遍，从头开始' : '';
  }

  void _nextRelatedBatch() {
    final pool = _endPool;
    if (pool == null) return;
    final batch = pool.nextBatch();
    setState(() {
      _relatedBatch = batch.items;
      _relatedHint = batch.wrapped ? '推荐已轮完一遍，从头开始' : '';
    });
  }

  Future<void> _loadLines({bool forceRefresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resolved = await _sourceService.resolveLines(
        widget.item,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      final saved = _sourceService.repository.progressFor(widget.item.id);
      var lineIdx = 0;
      if (saved != null && saved.preferredSourceId.isNotEmpty) {
        final match = resolved.indexWhere(
          (l) => l.sourceId == saved.preferredSourceId,
        );
        if (match >= 0) {
          final isCooling = _sourceService.repository.isResolvedLineCoolingDown(
            resolved[match],
          );
          if (!isCooling) lineIdx = match;
        }
      }
      var targetChunk = 0;
      if (saved != null && resolved.isNotEmpty) {
        final eps = resolved[lineIdx].episodes;
        if (eps.isNotEmpty) {
          final clampedEp = saved.episodeIndex.clamp(0, eps.length - 1);
          targetChunk = clampedEp ~/ _chunkSize;
        }
      }
      setState(() {
        _lines = resolved;
        _selectedLineIndex = lineIdx;
        _chunkIndex = targetChunk;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '检索短剧全集线路失败：$e';
      });
    }
  }

  void _openPlayer({int episodeIndex = 0, bool startFromBeginning = false}) {
    if (_lines.isEmpty) return;
    context.pushNamed(
      '/short-drama/play',
      arguments: ShortDramaPlaybackArgs(
        item: widget.item,
        lines: _lines,
        initialLineIndex: _selectedLineIndex,
        initialEpisodeIndex: episodeIndex,
        startFromBeginning: startFromBeginning,
      ),
    );
  }

  Future<void> _openHongguoWeb(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      final launched = widget.urlLauncher != null
          ? await widget.urlLauncher!(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        KazumiDialog.showToast(message: '无法打开外部浏览器，请手动访问红果官网');
      }
    } catch (_) {
      if (mounted) {
        KazumiDialog.showToast(message: '无法打开外部浏览器，请手动访问红果官网');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final repo = _sourceService.repository;

    return ListenableBuilder(
      listenable: repo,
      builder: (context, _) {
        final item = widget.item;
        final isFav = repo.isFavorite(item.id);
        final progress = repo.progressFor(item.id);
        final currentLine =
            _lines.isNotEmpty && _selectedLineIndex < _lines.length
            ? _lines[_selectedLineIndex]
            : null;
        final displayIntro = item.intro.isNotEmpty
            ? item.intro
            : (currentLine?.intro ?? '');
        final displayCover = item.coverUrl.isNotEmpty
            ? item.coverUrl
            : (currentLine?.coverUrl ?? '');
        final hongguoUrl = item.hongguoWebUrl;

        return Scaffold(
          backgroundColor: tokens.canvas,
          appBar: SysAppBar(
            title: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (hongguoUrl != null)
                IconButton(
                  tooltip: '在浏览器打开红果官网',
                  onPressed: () => unawaited(_openHongguoWeb(hongguoUrl)),
                  icon: const Icon(Icons.open_in_new_rounded),
                ),
              IconButton(
                tooltip: isFav ? '取消追剧' : '加入追剧',
                onPressed: () async {
                  await repo.toggleFavorite(item);
                  if (!context.mounted) return;
                  KazumiDialog.showToast(
                    message: repo.isFavorite(item.id)
                        ? '已加入追剧：${item.title}'
                        : '已取消追剧',
                  );
                },
                icon: Icon(
                  isFav
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: isFav ? tokens.accent : tokens.textSecondary,
                ),
              ),
              IconButton(
                tooltip: '重新检索全集源',
                onPressed: _loading
                    ? null
                    : () => unawaited(_loadLines(forceRefresh: true)),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _buildHeroHeader(
                context,
                tokens,
                coverUrl: displayCover,
                intro: displayIntro,
                progress: progress,
                currentLine: currentLine,
                isFav: isFav,
                onToggleFav: () async {
                  await repo.toggleFavorite(item);
                  if (!context.mounted) return;
                  KazumiDialog.showToast(
                    message: repo.isFavorite(item.id)
                        ? '已加入追剧：${item.title}'
                        : '已取消追剧',
                  );
                },
              ),
              const SizedBox(height: 18),
              if (_loading)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 38),
                  decoration: BoxDecoration(
                    color: tokens.surface1,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: tokens.hairline),
                  ),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: tokens.accent),
                      const SizedBox(height: 14),
                      Text(
                        '正在从公开短剧库匹配全集线路…',
                        style: TextStyle(color: tokens.textSecondary),
                      ),
                    ],
                  ),
                )
              else if (_error != null)
                _buildNoticeBox(
                  context,
                  tokens,
                  icon: Icons.error_outline_rounded,
                  title: '检索出错',
                  message: _error!,
                  actionLabel: '重试检索',
                  onAction: () => unawaited(_loadLines(forceRefresh: true)),
                )
              else if (_lines.isEmpty)
                _buildNoticeBox(
                  context,
                  tokens,
                  icon: Icons.cloud_sync_outlined,
                  title: '公开全集源同步中',
                  message: hongguoUrl != null
                      ? '这部剧可能是红果最新独播剧集，公开无加密短剧源暂未收录全集。您可以稍后重试检索、前往红果官网查看试看与官方入口，或在短剧源管理中添加更多源。'
                      : '这部剧暂未在已启用的公开无加密短剧源中检索到可播全集。您可以稍后重试检索或在短剧源管理中添加更多源。',
                  actionLabel: '重试检索',
                  onAction: () => unawaited(_loadLines(forceRefresh: true)),
                  externalActionLabel: hongguoUrl != null ? '浏览器打开红果官网' : null,
                  onExternalAction: hongguoUrl != null
                      ? () => unawaited(_openHongguoWeb(hongguoUrl))
                      : null,
                  secondaryLabel: '管理短剧源',
                  onSecondary: () => context.pushNamed('/short-drama/sources'),
                )
              else ...[
                _buildSourceSelector(context, tokens),
                const SizedBox(height: 16),
                _buildEpisodeGrid(context, tokens, currentLine!, progress),
              ],
              if (_relatedBatch.isNotEmpty) ...[
                const SizedBox(height: 18),
                _buildRelatedSection(context, tokens),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeroHeader(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required String coverUrl,
    required String intro,
    required ShortDramaWatchProgress? progress,
    required ShortDramaResolvedLine? currentLine,
    required bool isFav,
    required VoidCallback onToggleFav,
  }) {
    final item = widget.item;
    final canPlay = currentLine != null && currentLine.episodes.isNotEmpty;
    final resumeEpIdx = (progress != null && canPlay)
        ? progress.episodeIndex.clamp(0, currentLine.episodes.length - 1)
        : 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 700;
        final posterW = wide ? 144.0 : 108.0;
        final posterH = posterW * 4 / 3;

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tokens.surface2, tokens.surface1],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: ShortDramaCoverAmbientBackdrop(
                  coverUrl: coverUrl,
                  disabled: _disableAnimations,
                  intensity: 0.22,
                ),
              ),
              Padding(
                padding: EdgeInsets.all(wide ? 18 : 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: posterW,
                      height: posterH,
                      decoration: BoxDecoration(
                        color: tokens.surface3,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: tokens.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: coverUrl.isNotEmpty
                          ? NetworkImgLayer(
                              src: coverUrl,
                              width: posterW,
                              height: posterH,
                              borderRadius: BorderRadius.zero,
                            )
                          : Center(
                              child: Icon(
                                Icons.theaters_rounded,
                                size: 36,
                                color: tokens.accent,
                              ),
                            ),
                    ),
                    SizedBox(width: wide ? 18 : 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            style:
                                (wide
                                        ? Theme.of(
                                            context,
                                          ).textTheme.headlineSmall
                                        : Theme.of(
                                            context,
                                          ).textTheme.titleLarge)
                                    ?.copyWith(
                                      color: tokens.textPrimary,
                                      fontWeight: FontWeight.w800,
                                    ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _badge(tokens, item.originLabel, highlight: true),
                              if (item.rank != null)
                                _badge(
                                  tokens,
                                  'TOP ${item.rank}',
                                  highlight: true,
                                ),
                              if (item.heatText.isNotEmpty)
                                _badge(tokens, item.heatText),
                              if (item.episodeCount != null &&
                                  item.episodeCount! > 0)
                                _badge(tokens, '全 ${item.episodeCount} 集'),
                              for (final tag in item.tags.take(3))
                                _buildInteractiveTagChip(tokens, tag),
                            ],
                          ),
                          if (intro.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              intro,
                              maxLines: wide ? 4 : 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textSecondary,
                                height: 1.45,
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              if (!canPlay &&
                                  !_loading &&
                                  item.hongguoWebUrl != null)
                                FilledButton.tonalIcon(
                                  onPressed: () => unawaited(
                                    _openHongguoWeb(item.hongguoWebUrl!),
                                  ),
                                  icon: const Icon(
                                    Icons.open_in_new_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('前往红果官网'),
                                )
                              else
                                FilledButton.icon(
                                  onPressed: canPlay
                                      ? () => _openPlayer(
                                          episodeIndex: resumeEpIdx,
                                        )
                                      : null,
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  label: Text(
                                    progress != null && canPlay
                                        ? () {
                                            final pct = (progress.ratio * 100)
                                                .round();
                                            final pctSuffix =
                                                progress.durationMs > 0 &&
                                                    pct > 0
                                                ? ' ($pct%)'
                                                : '';
                                            return '继续 · ${progress.episodeTitle}$pctSuffix';
                                          }()
                                        : '立即播放',
                                  ),
                                ),
                              if (progress != null && canPlay)
                                OutlinedButton.icon(
                                  onPressed: () => _openPlayer(
                                    episodeIndex: 0,
                                    startFromBeginning: true,
                                  ),
                                  icon: const Icon(
                                    Icons.replay_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('从第 1 集看'),
                                ),
                              OutlinedButton.icon(
                                onPressed: onToggleFav,
                                icon: Icon(
                                  isFav
                                      ? Icons.bookmark_rounded
                                      : Icons.bookmark_border_rounded,
                                  size: 17,
                                  color: isFav
                                      ? tokens.accent
                                      : tokens.textSecondary,
                                ),
                                label: Text(isFav ? '已在追剧' : '加入追剧'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _badge(
    KazumiThemeTokens tokens,
    String text, {
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlight ? tokens.accentSoft : tokens.surface3,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlight
              ? tokens.accent.withValues(alpha: 0.48)
              : tokens.hairline,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
          color: highlight ? tokens.accent : tokens.textSecondary,
        ),
      ),
    );
  }

  Widget _buildInteractiveTagChip(KazumiThemeTokens tokens, String tag) {
    final repo = _sourceService.repository;
    final blocked = repo.isTagBlocked(tag);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () async {
        if (blocked) {
          await repo.unblockTag(tag);
          if (mounted) KazumiDialog.showToast(message: '已恢复标签「$tag」');
        } else {
          await repo.blockTag(tag);
          if (mounted) {
            KazumiDialog.showToast(message: '已屏蔽标签「$tag」，大厅将自动隐藏');
          }
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: blocked
              ? tokens.accentSoft.withValues(alpha: 0.45)
              : tokens.surface3,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: blocked
                ? tokens.accent.withValues(alpha: 0.5)
                : tokens.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              blocked ? '已屏蔽·$tag' : tag,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: blocked ? tokens.accent : tokens.textSecondary,
                decoration: blocked ? TextDecoration.lineThrough : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceSelector(
    BuildContext context,
    KazumiThemeTokens tokens,
  ) {
    final repo = _sourceService.repository;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hub_rounded, size: 16, color: tokens.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '可用全集线路 (${_lines.length})',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _loading
                    ? null
                    : () => unawaited(_loadLines(forceRefresh: true)),
                icon: const Icon(Icons.refresh_rounded, size: 14),
                label: const Text('刷新线路', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _lines.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TvFocusFrame(
                      radius: 999,
                      child: Builder(
                        builder: (context) {
                          final line = _lines[i];
                          final firstUrl = line.episodes.isNotEmpty
                              ? line.episodes.first.url
                              : '';
                          final latency = repo.bestMeasuredLatencyMs(
                            url: firstUrl,
                            sourceId: line.sourceId,
                          );
                          final cooling = repo.isResolvedLineCoolingDown(line);
                          final label = [
                            line.displayName,
                            line.isMergedCollection
                                ? '(合全集)'
                                : '(${line.episodes.length}集)',
                            if (line.requiresWebviewSniff) '· 嗅探',
                            if (cooling)
                              '· 冷却'
                            else if (latency != null)
                              '· ${latency}ms',
                          ].join(' ');
                          return ChoiceChip(
                            avatar: Icon(
                              cooling
                                  ? Icons.schedule_rounded
                                  : line.requiresWebviewSniff
                                  ? Icons.travel_explore_rounded
                                  : Icons.bolt_rounded,
                              size: 14,
                              color: i == _selectedLineIndex
                                  ? tokens.accent
                                  : cooling
                                  ? Colors.orangeAccent
                                  : tokens.textMuted,
                            ),
                            label: Text(label),
                            selected: i == _selectedLineIndex,
                            showCheckmark: false,
                            shape: const StadiumBorder(),
                            backgroundColor: tokens.surface2,
                            selectedColor: tokens.accentSoft,
                            side: BorderSide(
                              color: i == _selectedLineIndex
                                  ? tokens.accent.withValues(alpha: 0.72)
                                  : tokens.hairline,
                            ),
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: i == _selectedLineIndex
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: i == _selectedLineIndex
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            onSelected: (_) => setState(() {
                              _selectedLineIndex = i;
                              _chunkIndex = 0;
                            }),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRelatedSection(
    BuildContext context,
    KazumiThemeTokens tokens,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 16, color: tokens.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '你可能还想看',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if ((_endPool?.items.length ?? 0) > ShortDramaEndPool.defaultBatchSize)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _nextRelatedBatch,
                  icon: const Icon(Icons.refresh_rounded, size: 14),
                  label: const Text('换一批', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          if (_relatedHint.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              _relatedHint,
              style: TextStyle(fontSize: 11, color: tokens.textMuted),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < _relatedBatch.take(3).length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: TvAction(
                    label: _relatedBatch[i].title,
                    radius: 12,
                    onPressed: () => context.pushNamed(
                      '/short-drama/detail',
                      arguments: _relatedBatch[i],
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => context.pushNamed(
                        '/short-drama/detail',
                        arguments: _relatedBatch[i],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AspectRatio(
                            aspectRatio: 3 / 4,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: _relatedBatch[i].coverUrl.isNotEmpty
                                  ? LayoutBuilder(
                                      builder: (context, constraints) =>
                                          NetworkImgLayer(
                                            src: _relatedBatch[i].coverUrl,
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
                          const SizedBox(height: 6),
                          Text(
                            _relatedBatch[i].title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: tokens.textPrimary,
                            ),
                          ),
                          if (_relatedBatch[i].heatText.isNotEmpty ||
                              _relatedBatch[i].episodeCount != null)
                            Text(
                              _relatedBatch[i].heatText.isNotEmpty
                                  ? _relatedBatch[i].heatText
                                  : '全 ${_relatedBatch[i].episodeCount} 集',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: tokens.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeGrid(
    BuildContext context,
    KazumiThemeTokens tokens,
    ShortDramaResolvedLine line,
    ShortDramaWatchProgress? progress,
  ) {
    final eps = line.episodes;
    final chunkCount = (eps.length / _chunkSize).ceil();
    if (_chunkIndex >= chunkCount) _chunkIndex = 0;
    final start = _chunkIndex * _chunkSize;
    final end = (start + _chunkSize).clamp(0, eps.length);
    final visible = eps.sublist(start, end);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.grid_view_rounded, size: 16, color: tokens.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  line.isMergedCollection ? '正片合集' : '分集选集 (共 ${eps.length} 集)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (line.remarks.isNotEmpty)
                Text(
                  line.remarks,
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
            ],
          ),
          if (chunkCount > 1) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var idx = 0; idx < chunkCount; idx++)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(
                          '${idx * _chunkSize + 1}–${((idx + 1) * _chunkSize).clamp(1, eps.length)}',
                        ),
                        selected: idx == _chunkIndex,
                        showCheckmark: false,
                        shape: const StadiumBorder(),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: tokens.surface2,
                        selectedColor: tokens.accentSoft,
                        side: BorderSide(
                          color: idx == _chunkIndex
                              ? tokens.accent.withValues(alpha: 0.7)
                              : tokens.hairline,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: idx == _chunkIndex
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: idx == _chunkIndex
                              ? tokens.accent
                              : tokens.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        onSelected: (_) => setState(() => _chunkIndex = idx),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 120,
              mainAxisExtent: 44,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemCount: visible.length,
            itemBuilder: (context, i) {
              final ep = visible[i];
              final epZeroIdx = ep.index - 1;
              final isLastWatched =
                  progress != null && progress.episodeIndex == epZeroIdx;
              return TvAction(
                label: ep.title,
                radius: 10,
                onPressed: () => _openPlayer(episodeIndex: epZeroIdx),
                child: Material(
                  color: isLastWatched ? tokens.accentSoft : tokens.surface2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: isLastWatched
                          ? tokens.accent.withValues(alpha: 0.78)
                          : tokens.hairline,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    canRequestFocus: !PlatformEnvironmentService.isTelevision,
                    onTap: () => _openPlayer(episodeIndex: epZeroIdx),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (isLastWatched) ...[
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: 13,
                                color: tokens.accent,
                              ),
                              const SizedBox(width: 3),
                            ],
                            Flexible(
                              child: Text(
                                ep.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: isLastWatched
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: isLastWatched
                                      ? tokens.accent
                                      : tokens.textPrimary,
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
            },
          ),
        ],
      ),
    );
  }

  Widget _buildNoticeBox(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required IconData icon,
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
    String? externalActionLabel,
    VoidCallback? onExternalAction,
    String? secondaryLabel,
    VoidCallback? onSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tokens.surface2, tokens.surface1],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 26, color: tokens.accent),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(actionLabel),
              ),
              if (externalActionLabel != null && onExternalAction != null)
                FilledButton.tonalIcon(
                  onPressed: onExternalAction,
                  icon: const Icon(Icons.open_in_new_rounded, size: 17),
                  label: Text(externalActionLabel),
                ),
              if (secondaryLabel != null && onSecondary != null)
                OutlinedButton.icon(
                  onPressed: onSecondary,
                  icon: const Icon(Icons.tune_rounded, size: 17),
                  label: Text(secondaryLabel),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
