import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/error_widget.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/side_panel_transition.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/modules/danmaku/danmaku_episode_response.dart';
import 'package:kazumi/modules/danmaku/danmaku_search_response.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/pages/player/controller/player_danmaku_controller.dart';
import 'package:kazumi/request/apis/bilibili_danmaku_api.dart';
import 'package:kazumi/request/apis/danmaku_api.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

const _episodeToolThreshold = 25;
const _episodeSegmentSize = 100;
const _episodeRowExtent = 60.0;

Future<void> showDanmakuSourceSheet(
  BuildContext context, {
  required String historyKey,
  required String initialKeyword,
  required PlayerDanmakuController danmakuController,
  required VoidCallback onBeforeApply,
  MediaKind? mediaKind,
}) async {
  Widget buildSheet(BuildContext _) => _DanmakuSourceSheet(
    historyKey: historyKey,
    initialKeyword: initialKeyword,
    danmakuController: danmakuController,
    onBeforeApply: onBeforeApply,
    mediaKind: mediaKind,
  );

  if (MediaQuery.orientationOf(context) == Orientation.portrait) {
    await showAdaptiveBottomSheet<void>(
      context: context,
      maxHeightFactor: 0.88,
      useRootNavigator: true,
      routeSettings: KazumiDialog.routeSettings,
      builder: buildSheet,
    );
    return;
  }

  await KazumiDialog.show<void>(
    context: context,
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : SidePanelTransition.duration,
    transitionBuilder: (_, animation, _, child) => Align(
      alignment: Alignment.centerRight,
      child: SidePanelTransition(animation: animation, child: child),
    ),
    builder: (context) {
      final size = MediaQuery.sizeOf(context);
      final tokens = KazumiThemeTokens.of(context);
      return SizedBox(
        width: math.min(440, size.width * 0.48),
        height: double.infinity,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Color(0x78000000),
                blurRadius: 28,
                offset: Offset(-8, 0),
              ),
            ],
          ),
          child: Material(
            color: tokens.surface1,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.horizontal(
                left: Radius.circular(20),
              ),
              side: BorderSide(color: tokens.hairline),
            ),
            clipBehavior: Clip.antiAlias,
            child: buildSheet(context),
          ),
        ),
      );
    },
  );
}

enum _SourceStep { search, anime, episode }

class _DanmakuSourceSheet extends StatefulWidget {
  const _DanmakuSourceSheet({
    required this.historyKey,
    required this.initialKeyword,
    required this.danmakuController,
    required this.onBeforeApply,
    this.mediaKind,
  });

  final String historyKey;
  final String initialKeyword;
  final PlayerDanmakuController danmakuController;
  final VoidCallback onBeforeApply;
  final MediaKind? mediaKind;

  @override
  State<_DanmakuSourceSheet> createState() => _DanmakuSourceSheetState();
}

class _DanmakuSourceSheetState extends State<_DanmakuSourceSheet> {
  late final _keywordController = TextEditingController(
    text: widget.initialKeyword,
  );
  final _episodeSearchController = TextEditingController();
  final _episodeJumpController = TextEditingController();
  final _episodeScrollController = ScrollController();
  late final List<String> _recentKeywords;

  String get _historyKey => widget.historyKey;

  _SourceStep _step = _SourceStep.search;
  List<DanmakuSearchAnime> _animes = const [];
  List<DanmakuEpisode> _episodes = const [];
  String? _animeTitle;
  int? _segmentStart;
  String? _error;
  bool _loading = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _recentKeywords = GStorage.getStringListSettingByName(_historyKey).toList();
  }

  @override
  void dispose() {
    _keywordController.dispose();
    _episodeSearchController.dispose();
    _episodeJumpController.dispose();
    _episodeScrollController.dispose();
    super.dispose();
  }

  Future<void> _searchAnime() async {
    final keyword = _keywordController.text.trim();
    if (keyword.isEmpty) {
      setState(() => _error = '请输入作品名称');
      return;
    }

    final recordSearch = !GStorage.getSetting(SettingsKeys.privateMode);
    setState(() {
      _loading = true;
      _error = null;
      _step = _SourceStep.anime;
      _animes = const [];
      if (recordSearch) {
        _recentKeywords
          ..remove(keyword)
          ..insert(0, keyword);
        if (_recentKeywords.length > 5) _recentKeywords.removeLast();
      }
    });
    if (recordSearch) {
      unawaited(
        GStorage.putStringListSettingByName(
          _historyKey,
          List<String>.of(_recentKeywords),
        ).catchError((Object error) {
          KazumiLogger().w(
            'Danmaku search history failed to save',
            error: error,
          );
        }),
      );
    }
    try {
      final response = await DanmakuApi.searchAnimes(
        keyword,
        preferredKind: widget.mediaKind,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _animes = response.animes;
        _hasMore = response.hasMore;
        if (response.animes.isEmpty) _error = '未找到作品';
      });
    } catch (error) {
      KazumiLogger().w('Danmaku source search failed', error: error);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '搜索失败';
      });
    }
  }

  Future<void> _selectAnime(DanmakuSearchAnime anime) async {
    setState(() {
      _loading = true;
      _error = null;
      _animeTitle = anime.animeTitle;
      _step = _SourceStep.episode;
      _episodes = const [];
      _episodeSearchController.clear();
      _episodeJumpController.clear();
      _segmentStart = null;
    });
    try {
      final episodes = switch (anime.catalog) {
        DanmakuCatalog.bilibili => await BilibiliDanmakuApi.episodes(
          anime.animeId,
        ),
        DanmakuCatalog.custom => await DanmakuApi.getCustomEpisodes(
          anime.animeId,
          fallback: anime.inlineEpisodes,
        ),
        _ =>
          (await DanmakuApi.getDanDanEpisodesByDanDanBangumiID(
            anime.animeId,
            fallback: anime.inlineEpisodes,
          )).episodes,
      };
      if (!mounted) return;
      setState(() {
        _loading = false;
        _episodes = episodes;
        if (_episodes.isEmpty) _error = '暂无分集';
      });
    } catch (error) {
      KazumiLogger().w('Danmaku episode list failed to load', error: error);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '分集加载失败';
      });
    }
  }

  Future<void> _selectEpisode(DanmakuEpisode episode) async {
    setState(() => _loading = true);
    try {
      widget.onBeforeApply();
      widget.danmakuController.clearAndInvalidateScheduledDanmakus();
      final hasDanmakus = switch (episode.catalog) {
        DanmakuCatalog.bilibili =>
          await widget.danmakuController.replaceDanmakus(
            await BilibiliDanmakuApi.comments(episode.episodeId),
          ),
        DanmakuCatalog.custom => await widget.danmakuController.replaceDanmakus(
          await DanmakuApi.getCustomComments(episode.episodeId),
        ),
        _ => await widget.danmakuController.getDanDanmakuByEpisodeID(
          episode.episodeId,
        ),
      };
      if (!mounted) return;
      widget.danmakuController.setDanmakuEnabled(hasDanmakus);
      KazumiDialog.dismiss(context: context);
      KazumiDialog.showToast(message: hasDanmakus ? '已切换弹幕源' : '暂无弹幕');
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      KazumiDialog.showToast(message: '弹幕源切换失败');
    }
  }

  String _sourceBadgeText(DanmakuSearchAnime anime) {
    return switch (anime.catalog) {
      DanmakuCatalog.custom => '自定义弹幕库',
      DanmakuCatalog.bilibili => 'B站',
      _ => '弹弹Play',
    };
  }

  List<DanmakuEpisode> get _visibleEpisodes {
    final filter = _episodeSearchController.text.toLowerCase();
    final visible = <DanmakuEpisode>[];
    for (var index = 0; index < _episodes.length; index++) {
      final number = index + 1;
      final episode = _episodes[index];
      if (filter.isNotEmpty &&
          !episode.episodeTitle.toLowerCase().contains(filter) &&
          !number.toString().contains(filter)) {
        continue;
      }
      if (_segmentStart != null &&
          (number < _segmentStart! ||
              number >= _segmentStart! + _episodeSegmentSize)) {
        continue;
      }
      visible.add(episode);
    }
    return visible;
  }

  void _jumpToEpisode() {
    final number = int.tryParse(_episodeJumpController.text.trim());
    if (number == null || number < 1 || number > _episodes.length) {
      KazumiDialog.showToast(message: '集号范围：1–${_episodes.length}');
      return;
    }

    setState(() {
      _episodeSearchController.clear();
      _segmentStart =
          ((number - 1) ~/ _episodeSegmentSize) * _episodeSegmentSize + 1;
    });
    _episodeJumpController.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_episodeScrollController.hasClients) return;
      final index = (number - 1) % _episodeSegmentSize;
      final target = (index * _episodeRowExtent)
          .clamp(0.0, _episodeScrollController.position.maxScrollExtent)
          .toDouble();
      _episodeScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _selectSegment(int? start) {
    setState(() {
      _segmentStart = start;
      _episodeSearchController.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_episodeScrollController.hasClients) {
        _episodeScrollController.jumpTo(0);
      }
    });
  }

  void _goBack() {
    setState(() {
      _error = null;
      _step = _step == _SourceStep.episode
          ? _SourceStep.anime
          : _SourceStep.search;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: InputDecorationTheme(
          data: InputDecorationThemeData(
            filled: true,
            fillColor: tokens.surface2,
            enabledBorder: OutlineInputBorder(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              borderSide: BorderSide(color: tokens.hairline),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              borderSide: BorderSide(color: tokens.accent, width: 1.3),
            ),
            border: OutlineInputBorder(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              borderSide: BorderSide(color: tokens.hairline),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SheetHeader(
                step: _step,
                keyword: _keywordController.text.trim(),
                animeTitle: _animeTitle,
                onBack: _step == _SourceStep.search || _loading
                    ? null
                    : _goBack,
                onClose: () => KazumiDialog.dismiss(context: context),
              ),
              Flexible(child: _loading ? _buildLoading() : _buildBody()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoading() {
    final tokens = KazumiThemeTokens.of(context);
    final label = switch (_step) {
      _SourceStep.search || _SourceStep.anime => '搜索中…',
      _SourceStep.episode => _episodes.isEmpty ? '加载分集…' : '切换中…',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 52, horizontal: 20),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: tokens.surface2,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.hairline),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              LoadingIndicator(
                size: 20,
                color: tokens.accent,
                semanticsLabel: label,
              ),
              const SizedBox(width: 12),
              Text(
                label,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    return switch (_step) {
      _SourceStep.search => _buildSearch(),
      _SourceStep.anime => _buildAnimeList(),
      _SourceStep.episode => _buildEpisodeList(),
    };
  }

  Widget _buildSearch() {
    final tokens = KazumiThemeTokens.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _keywordController,
            builder: (context, value, _) => TextField(
              controller: _keywordController,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _searchAnime(),
              decoration: InputDecoration(
                hintText: '作品名称',
                prefixIcon: Icon(Icons.search_rounded, color: tokens.accent),
                suffixIcon: value.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        onPressed: () => _keywordController.clear(),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.danger.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: tokens.danger.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      _error!,
                      style: TextStyle(color: tokens.danger, fontSize: 12.5),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                if (_recentKeywords.isNotEmpty) ...[
                  Text(
                    '最近搜索',
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final keyword in _recentKeywords)
                        ActionChip(
                          avatar: Icon(
                            Icons.history_rounded,
                            size: 15,
                            color: tokens.accent,
                          ),
                          backgroundColor: tokens.surface2,
                          side: BorderSide(color: tokens.hairline),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          label: Text(
                            keyword,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontSize: 12.5,
                            ),
                          ),
                          onPressed: () {
                            _keywordController.text = keyword;
                            _keywordController.selection =
                                TextSelection.collapsed(offset: keyword.length);
                            _searchAnime();
                          },
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tokens.hairline)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => KazumiDialog.dismiss(context: context),
                  child: const Text('取消'),
                ),
                const SizedBox(width: 10),
                StateActionButton(
                  onPressed: _searchAnime,
                  icon: Icons.search_rounded,
                  text: '搜索',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAnimeList() {
    final tokens = KazumiThemeTokens.of(context);
    if (_error != null) {
      return GeneralEmptyState(
        compact: true,
        icon: Icons.search_off_rounded,
        title: _error!,
        actions: [StateActionButton.tonal(onPressed: _goBack, text: '返回搜索')],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_hasMore)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '仅显示部分结果',
                style: TextStyle(color: tokens.textMuted, fontSize: 12),
              ),
            ),
          ),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            itemCount: _animes.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final anime = _animes[index];
              final sourceBadge = _sourceBadgeText(anime);
              return Material(
                color: tokens.surface2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: tokens.hairline),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _selectAnime(anime),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                anime.animeTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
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
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tokens.accentSoft,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: tokens.accent.withValues(
                                          alpha: 0.35,
                                        ),
                                      ),
                                    ),
                                    child: Text(
                                      sourceBadge,
                                      style: TextStyle(
                                        color: tokens.accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (anime.typeDescription.isNotEmpty)
                                    Text(
                                      anime.typeDescription,
                                      style: TextStyle(
                                        color: tokens.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: tokens.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildEpisodeList() {
    final tokens = KazumiThemeTokens.of(context);
    if (_error != null) {
      return GeneralErrorWidget(
        compact: true,
        icon: Icons.subtitles_off_outlined,
        title: _error!,
        errMsg: '',
        actions: [StateActionButton.tonal(onPressed: _goBack, text: '返回作品')],
      );
    }
    final visible = _visibleEpisodes;
    final showTools = _episodes.length > _episodeToolThreshold;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showTools)
          _EpisodeToolbar(
            total: _episodes.length,
            matched: visible.length,
            segmentStart: _segmentStart,
            searchController: _episodeSearchController,
            jumpController: _episodeJumpController,
            onSearch: (value) => setState(() {
              if (value.isNotEmpty) _segmentStart = null;
            }),
            onJump: _jumpToEpisode,
            onSegment: _selectSegment,
          ),
        Flexible(
          child: visible.isEmpty
              ? const GeneralEmptyState(
                  compact: true,
                  icon: Icons.filter_list_off_rounded,
                  title: '未找到分集',
                )
              : ListView.builder(
                  controller: _episodeScrollController,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  itemExtent: _episodeRowExtent,
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final episode = visible[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3.5),
                      child: Material(
                        color: tokens.surface2,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: tokens.hairline),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _selectEpisode(episode),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.subtitles_outlined,
                                  size: 17,
                                  color: tokens.accent,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    episode.episodeTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: tokens.textPrimary,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: tokens.textMuted,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.step,
    required this.keyword,
    required this.animeTitle,
    required this.onBack,
    required this.onClose,
  });

  final _SourceStep step;
  final String keyword;
  final String? animeTitle;
  final VoidCallback? onBack;
  final VoidCallback onClose;

  String get title => switch (step) {
    _SourceStep.search => '选择弹幕源',
    _SourceStep.anime => '选择作品',
    _SourceStep.episode => '选择分集',
  };

  String? get subtitle => switch (step) {
    _SourceStep.search => null,
    _SourceStep.anime => keyword,
    _SourceStep.episode => animeTitle,
  };

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final subtitle = this.subtitle;
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Column(
        children: [
          MaterialBottomSheetHeader(
            title: title,
            leading: onBack == null
                ? null
                : IconButton(
                    tooltip: '返回',
                    onPressed: onBack,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
            onClose: onClose,
            compact: true,
          ),
          if (subtitle != null && subtitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: List.generate(_SourceStep.values.length, (index) {
                final color = index == step.index
                    ? tokens.accent
                    : index < step.index
                    ? tokens.accent.withValues(alpha: 0.42)
                    : tokens.hairline;
                return Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: EdgeInsets.only(
                      right: index == _SourceStep.values.length - 1 ? 0 : 6,
                    ),
                    height: 4,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _EpisodeToolbar extends StatelessWidget {
  const _EpisodeToolbar({
    required this.total,
    required this.matched,
    required this.segmentStart,
    required this.searchController,
    required this.jumpController,
    required this.onSearch,
    required this.onJump,
    required this.onSegment,
  });

  final int total;
  final int matched;
  final int? segmentStart;
  final TextEditingController searchController;
  final TextEditingController jumpController;
  final ValueChanged<String> onSearch;
  final VoidCallback onJump;
  final ValueChanged<int?> onSegment;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final showSegments = total > _episodeSegmentSize;
    final segmentCount = (total / _episodeSegmentSize).ceil();

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: TextField(
                    controller: searchController,
                    onChanged: onSearch,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '标题或集号',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空',
                              onPressed: () {
                                searchController.clear();
                                onSearch('');
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                    ),
                  ),
                ),
              ),
              if (showSegments) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 124,
                  height: 44,
                  child: TextField(
                    controller: jumpController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.go,
                    onSubmitted: (_) => onJump(),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '集号',
                      suffixIcon: IconButton(
                        tooltip: '跳转',
                        onPressed: onJump,
                        icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (showSegments) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 32,
              child: Row(
                children: [
                  Text(
                    '集数',
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          ...ScrollConfiguration.of(context).dragDevices,
                          PointerDeviceKind.mouse,
                        },
                      ),
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _SegmentChip(
                            label: '全部',
                            selected: segmentStart == null,
                            onTap: () => onSegment(null),
                          ),
                          for (var index = 0; index < segmentCount; index++)
                            _SegmentChip(
                              label:
                                  '${index * _episodeSegmentSize + 1}-${((index + 1) * _episodeSegmentSize).clamp(0, total)}',
                              selected:
                                  segmentStart ==
                                  index * _episodeSegmentSize + 1,
                              onTap: () =>
                                  onSegment(index * _episodeSegmentSize + 1),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            matched == total ? '共 $total 集' : '显示 $matched 集，共 $total 集',
            style: TextStyle(color: tokens.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _SegmentChip extends StatelessWidget {
  const _SegmentChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        backgroundColor: tokens.surface2,
        selectedColor: tokens.accentSoft,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        side: BorderSide(color: selected ? tokens.accent : tokens.hairline),
        labelStyle: TextStyle(
          color: selected ? tokens.accent : tokens.textSecondary,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
        onSelected: (_) => onTap(),
        showCheckmark: false,
      ),
    );
  }
}
