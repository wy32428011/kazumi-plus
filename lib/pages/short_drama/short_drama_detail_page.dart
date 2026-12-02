import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:url_launcher/url_launcher.dart';

/// 红果短剧详情与选集页：实时回源全集可播线路、分段选集网格、断点续播与官方网页外链兜底入口。
class ShortDramaDetailPage extends StatefulWidget {
  const ShortDramaDetailPage({
    super.key,
    required this.item,
    this.sourceService,
    this.urlLauncher,
  });

  final ShortDramaItem item;
  final ShortDramaSourceService? sourceService;
  final Future<bool> Function(Uri uri)? urlLauncher;

  @override
  State<ShortDramaDetailPage> createState() => _ShortDramaDetailPageState();
}

class _ShortDramaDetailPageState extends State<ShortDramaDetailPage> {
  static const int _chunkSize = 30;

  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();

  List<ShortDramaResolvedLine> _lines = const [];
  int _selectedLineIndex = 0;
  int _chunkIndex = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLines());
  }

  Future<void> _loadLines() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resolved = await _sourceService.resolveLines(widget.item);
      if (!mounted) return;
      final saved = _sourceService.repository.progressFor(widget.item.id);
      var lineIdx = 0;
      if (saved != null && saved.preferredSourceId.isNotEmpty) {
        final match = resolved.indexWhere(
          (l) => l.sourceId == saved.preferredSourceId,
        );
        if (match >= 0) lineIdx = match;
      }
      setState(() {
        _lines = resolved;
        _selectedLineIndex = lineIdx;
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
          appBar: AppBar(
            backgroundColor: tokens.surface1,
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
                  isFav ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                  color: isFav ? tokens.accent : tokens.textSecondary,
                ),
              ),
              IconButton(
                tooltip: '重新检索全集源',
                onPressed: _loading ? null : () => unawaited(_loadLines()),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              _buildHeader(
                context,
                tokens,
                coverUrl: displayCover,
                intro: displayIntro,
                progress: progress,
                currentLine: currentLine,
                isFav: isFav,
              ),
              const SizedBox(height: 18),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Column(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('正在从公开短剧库匹配全集线路…'),
                    ],
                  ),
                )
              else if (_error != null)
                _buildNoticeBox(
                  context,
                  tokens,
                  title: '检索出错',
                  message: _error!,
                  actionLabel: '重试检索',
                  onAction: () => unawaited(_loadLines()),
                )
              else if (_lines.isEmpty)
                _buildNoticeBox(
                  context,
                  tokens,
                  title: '公开全集源同步中',
                  message: hongguoUrl != null
                      ? '这部剧可能是红果最新独播剧集，公开无加密短剧源暂未收录全集。您可以稍后重试检索、前往红果官网查看试看与官方入口，或在短剧源管理中添加更多源。'
                      : '这部剧暂未在已启用的公开无加密短剧源中检索到可播全集。您可以稍后重试检索或在短剧源管理中添加更多源。',
                  actionLabel: '重试检索',
                  onAction: () => unawaited(_loadLines()),
                  externalActionLabel: hongguoUrl != null ? '浏览器打开红果官网' : null,
                  onExternalAction: hongguoUrl != null
                      ? () => unawaited(_openHongguoWeb(hongguoUrl))
                      : null,
                  secondaryLabel: '管理短剧源',
                  onSecondary: () => context.pushNamed('/short-drama/sources'),
                )
              else ...[
                _buildSourceSelector(context, tokens),
                const SizedBox(height: 14),
                _buildEpisodeGrid(context, tokens, currentLine!, progress),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    KazumiThemeTokens tokens, {
    required String coverUrl,
    required String intro,
    required ShortDramaWatchProgress? progress,
    required ShortDramaResolvedLine? currentLine,
    required bool isFav,
  }) {
    final item = widget.item;
    final canPlay = currentLine != null && currentLine.episodes.isNotEmpty;
    final resumeEpIdx = (progress != null && canPlay)
        ? progress.episodeIndex.clamp(0, currentLine.episodes.length - 1)
        : 0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 118,
          height: 176,
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: tokens.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: coverUrl.isNotEmpty
              ? NetworkImgLayer(
                  src: coverUrl,
                  width: 118,
                  height: 176,
                  borderRadius: BorderRadius.zero,
                )
              : Center(
                  child: Icon(
                    Icons.ondemand_video_rounded,
                    size: 32,
                    color: tokens.accent,
                  ),
                ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _badge(tokens, item.originLabel, highlight: true),
                  if (item.rank != null)
                    _badge(tokens, 'TOP ${item.rank}', highlight: true),
                  if (item.heatText.isNotEmpty) _badge(tokens, item.heatText),
                  if (item.episodeCount != null && item.episodeCount! > 0)
                    _badge(tokens, '全 ${item.episodeCount} 集'),
                  for (final tag in item.tags.take(3)) _badge(tokens, tag),
                ],
              ),
              if (intro.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  intro,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: tokens.textSecondary,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (!canPlay && !_loading && item.hongguoWebUrl != null)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          unawaited(_openHongguoWeb(item.hongguoWebUrl!)),
                      icon: const Icon(Icons.open_in_new_rounded, size: 17),
                      label: const Text('前往红果官网'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: canPlay
                          ? () => _openPlayer(episodeIndex: resumeEpIdx)
                          : null,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(
                        progress != null && canPlay
                            ? '继续 · ${progress.episodeTitle}'
                            : '立即播放',
                      ),
                    ),
                  if (progress != null && canPlay)
                    OutlinedButton.icon(
                      onPressed: () => _openPlayer(
                        episodeIndex: 0,
                        startFromBeginning: true,
                      ),
                      icon: const Icon(Icons.replay_rounded, size: 17),
                      label: const Text('从第 1 集看'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _badge(
    KazumiThemeTokens tokens,
    String text, {
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: highlight ? tokens.accentSoft : tokens.surface2,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: highlight
              ? tokens.accent.withValues(alpha: 0.45)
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

  Widget _buildSourceSelector(
    BuildContext context,
    KazumiThemeTokens tokens,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '可用全集线路 (${_lines.length})',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < _lines.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TvFocusFrame(
                    radius: 8,
                    child: ChoiceChip(
                      label: Text(
                        [
                          _lines[i].displayName,
                          _lines[i].isMergedCollection
                              ? '(合全集)'
                              : '(${_lines[i].episodes.length}集)',
                          if (_lines[i].requiresWebviewSniff) '· 嗅探',
                        ].join(' '),
                      ),
                      selected: i == _selectedLineIndex,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _selectedLineIndex = i;
                        _chunkIndex = 0;
                      }),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              line.isMergedCollection ? '正片合集' : '分集选集 (共 ${eps.length} 集)',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (line.remarks.isNotEmpty) ...[
              const SizedBox(width: 8),
              Text(
                line.remarks,
                style: TextStyle(fontSize: 12, color: tokens.textSecondary),
              ),
            ],
          ],
        ),
        if (chunkCount > 1) ...[
          const SizedBox(height: 8),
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
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _chunkIndex = idx),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 140,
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
              radius: 8,
              onPressed: () => _openPlayer(episodeIndex: epZeroIdx),
              child: Material(
                color: isLastWatched ? tokens.accentSoft : tokens.surface1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(
                    color: isLastWatched
                        ? tokens.accent.withValues(alpha: 0.7)
                        : tokens.hairline,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _openPlayer(episodeIndex: epZeroIdx),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        ep.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: isLastWatched
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: isLastWatched
                              ? tokens.accent
                              : tokens.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildNoticeBox(
    BuildContext context,
    KazumiThemeTokens tokens, {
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
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        children: [
          Icon(Icons.info_outline_rounded, size: 34, color: tokens.accent),
          const SizedBox(height: 10),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
          const SizedBox(height: 14),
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
