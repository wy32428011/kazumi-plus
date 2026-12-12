import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:scrollview_observer/scrollview_observer.dart';

import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class EpisodeSelectionPanel extends StatefulWidget {
  const EpisodeSelectionPanel({
    super.key,
    required this.title,
    required this.roads,
    required this.selectedRoad,
    required this.selectedEpisode,
    required this.onEpisodeSelected,
    this.downloads = const {},
    this.onDownload,
    this.onDownloadEpisode,
    this.isOffline = false,
    this.isPlaying = false,
    this.disableAnimations = false,
  });

  final String title;
  final List<Road> roads;
  final int selectedRoad;
  final int selectedEpisode;
  final void Function(int episode, int road) onEpisodeSelected;
  final ValueChanged<int>? onDownload;
  final void Function(int episode, int road)? onDownloadEpisode;
  final Map<String, DownloadEpisode> downloads;
  final bool isOffline;
  final bool isPlaying;
  final bool disableAnimations;

  @override
  EpisodeSelectionPanelState createState() => EpisodeSelectionPanelState();
}

class EpisodeSelectionPanelState extends State<EpisodeSelectionPanel> {
  final _scrollController = ScrollController();
  late final _observerController = ListObserverController(
    controller: _scrollController,
  )..cacheJumpIndexOffset = false;
  late int _visibleRoad = widget.selectedRoad;

  bool get _canLocate =>
      widget.selectedRoad >= 0 &&
      widget.selectedRoad < widget.roads.length &&
      widget.selectedEpisode > 0 &&
      widget.selectedEpisode <= widget.roads[widget.selectedRoad].data.length;

  double get _toolbarHeight =>
      math.max(52, MediaQuery.textScalerOf(context).scale(20) + 12);

  @override
  void didUpdateWidget(covariant EpisodeSelectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedRoad != widget.selectedRoad &&
        widget.selectedRoad >= 0 &&
        widget.selectedRoad < widget.roads.length) {
      _visibleRoad = widget.selectedRoad;
    }
  }

  void _selectRoad(int road) {
    if (_visibleRoad == road) return;
    setState(() => _visibleRoad = road);
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
  }

  Future<void> revealCurrentEpisode() async {
    if (!_canLocate) return;
    setState(() => _visibleRoad = widget.selectedRoad);
    // Wait for the observer to bind the new road's sliver after layout.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted ||
        !_scrollController.hasClients ||
        !_canLocate ||
        _visibleRoad != widget.selectedRoad) {
      return;
    }

    final index = widget.selectedEpisode - 1;
    final toolbarHeight = _toolbarHeight;
    final item = _observerController.observeItem(index: index);
    if (item != null) {
      final top = item.renderObject
          .localToGlobal(Offset.zero, ancestor: item.viewport)
          .dy;
      if (top >= toolbarHeight &&
          top + item.renderObject.size.height <= item.viewport.size.height) {
        return;
      }
    }
    await _observerController.jumpTo(
      index: index,
      offset: (_) => toolbarHeight,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final road = _visibleRoad >= 0 && _visibleRoad < widget.roads.length
        ? widget.roads[_visibleRoad]
        : null;
    final count = road?.data.length ?? 0;

    return ColoredBox(
      color: tokens.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScaler = MediaQuery.textScalerOf(context);
          return ListViewObserver(
            controller: _observerController,
            child: Scrollbar(
              controller: _scrollController,
              child: CustomScrollView(
                controller: _scrollController,
                slivers: [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 16, 14, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 4,
                                height: 22,
                                margin: const EdgeInsets.only(
                                  top: 2,
                                  right: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.accent,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                              Expanded(
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    widget.title.isEmpty
                                        ? '剧集列表'
                                        : widget.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textPrimary,
                                          height: 1.3,
                                        ),
                                  ),
                                ),
                              ),
                              if (widget.isOffline)
                                Container(
                                  margin: const EdgeInsets.only(left: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.accentSoft,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: tokens.accent.withValues(
                                        alpha: 0.4,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    '离线',
                                    style: TextStyle(
                                      color: tokens.accent,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          if (widget.roads.length > 1) ...[
                            _RoadPillStrip(
                              roads: widget.roads,
                              visibleRoad: _visibleRoad,
                              playingRoad: widget.selectedRoad,
                              onChanged: _selectRoad,
                            ),
                            const SizedBox(height: 8),
                          ],
                          _RoadSelector(
                            roads: widget.roads,
                            visibleRoad: _visibleRoad,
                            isOffline: widget.isOffline,
                            onChanged: _selectRoad,
                            disableAnimations: widget.disableAnimations,
                          ),
                        ],
                      ),
                    ),
                  ),
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _EpisodeToolbar(
                      height: _toolbarHeight,
                      color: tokens.canvas,
                      borderColor: tokens.hairline,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 4, 10, 4),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.surface2,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(color: tokens.hairline),
                              ),
                              child: Text(
                                textScaler.scale(14) > 21 ||
                                        constraints.maxWidth < 320
                                    ? '$count 集'
                                    : widget.isOffline
                                    ? '已缓存 · $count 集'
                                    : '全部剧集 · $count 集',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: '定位当前集',
                              onPressed: _canLocate
                                  ? revealCurrentEpisode
                                  : null,
                              style: IconButton.styleFrom(
                                foregroundColor: tokens.textPrimary,
                                backgroundColor: tokens.surface2,
                                side: BorderSide(color: tokens.hairline),
                                minimumSize: const Size(36, 36),
                                padding: const EdgeInsets.all(7),
                              ),
                              icon: const Icon(
                                Icons.my_location_rounded,
                                size: 17,
                              ),
                            ),
                            if (!widget.isOffline &&
                                widget.onDownload != null) ...[
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: '批量缓存',
                                onPressed: count > 0 && widget.onDownload != null
                                    ? () => widget.onDownload!(_visibleRoad)
                                    : null,
                                style: IconButton.styleFrom(
                                  foregroundColor: tokens.accent,
                                  backgroundColor: tokens.accentSoft,
                                  side: BorderSide(
                                    color: tokens.accent.withValues(alpha: 0.4),
                                  ),
                                  minimumSize: const Size(36, 36),
                                  padding: const EdgeInsets.all(7),
                                ),
                                icon: const Icon(
                                  Icons.download_rounded,
                                  size: 18,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (count == 0)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: GeneralEmptyState(
                        icon: Icons.video_library_outlined,
                        title: '这条线路暂无剧集',
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        14,
                        8,
                        14,
                        16 + MediaQuery.paddingOf(context).bottom,
                      ),
                      sliver: SliverList.builder(
                        itemCount: count,
                        itemBuilder: (context, index) {
                          final episode = index + 1;
                          final name =
                              index < road!.identifier.length &&
                                  road.identifier[index].trim().isNotEmpty
                              ? road.identifier[index]
                              : '第$episode集';
                          return _EpisodeRow(
                            key: ValueKey('$_visibleRoad:$episode'),
                            episodeNumber: episode,
                            name: name,
                            last: index == count - 1,
                            selected:
                                _visibleRoad == widget.selectedRoad &&
                                episode == widget.selectedEpisode,
                            isPlaying: widget.isPlaying,
                            isOffline: widget.isOffline,
                            download: widget.downloads[road.data[index]],
                            disableAnimations: widget.disableAnimations,
                            showDownload:
                                !widget.isOffline &&
                                widget.onDownloadEpisode != null,
                            onDownload:
                                isEpisodeDownloadActive(
                                  widget.downloads[road.data[index]],
                                )
                                ? null
                                : () => widget.onDownloadEpisode!(
                                    episode,
                                    _visibleRoad,
                                  ),
                            onTap: () =>
                                widget.onEpisodeSelected(episode, _visibleRoad),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RoadPillStrip extends StatelessWidget {
  const _RoadPillStrip({
    required this.roads,
    required this.visibleRoad,
    required this.playingRoad,
    required this.onChanged,
  });

  final List<Road> roads;
  final int visibleRoad;
  final int playingRoad;
  final ValueChanged<int> onChanged;

  String _roadLabel(int index) {
    final raw = roads[index].name.trim();
    return raw.isEmpty ? '播放线路 ${index + 1}' : raw;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return SizedBox(
      height: 34,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: {
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.trackpad,
          },
        ),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: roads.length,
          separatorBuilder: (_, _) => const SizedBox(width: 7),
          itemBuilder: (context, index) {
            final selected = index == visibleRoad;
            final isPlayingRoad = index == playingRoad;
            return Material(
              color: selected ? tokens.accentSoft : tokens.surface2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
                side: BorderSide(
                  color: selected ? tokens.accent : tokens.hairline,
                  width: selected ? 1.2 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onChanged(index),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isPlayingRoad) ...[
                        Icon(
                          Icons.circle,
                          size: 6,
                          color: selected ? tokens.accent : tokens.healthy,
                        ),
                        const SizedBox(width: 5),
                      ],
                      Text(
                        _roadLabel(index),
                        style: TextStyle(
                          color: selected
                              ? tokens.accent
                              : tokens.textSecondary,
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${roads[index].data.length}',
                        style: TextStyle(
                          color: selected
                              ? tokens.accent.withValues(alpha: 0.85)
                              : tokens.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _EpisodeToolbar extends SliverPersistentHeaderDelegate {
  const _EpisodeToolbar({
    required this.height,
    required this.color,
    required this.borderColor,
    required this.child,
  });

  final double height;
  final Color color;
  final Color borderColor;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => minExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) =>
      // Fill minExtent even when desktop controls use a smaller touch target.
      SizedBox.expand(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            border: Border(
              bottom: BorderSide(
                color: overlapsContent || shrinkOffset > 0
                    ? borderColor
                    : borderColor.withValues(alpha: 0.45),
              ),
            ),
          ),
          child: child,
        ),
      );

  @override
  bool shouldRebuild(covariant _EpisodeToolbar oldDelegate) =>
      height != oldDelegate.height ||
      color != oldDelegate.color ||
      borderColor != oldDelegate.borderColor ||
      child != oldDelegate.child;
}

class _RoadSelector extends StatefulWidget {
  const _RoadSelector({
    required this.roads,
    required this.visibleRoad,
    required this.isOffline,
    required this.onChanged,
    required this.disableAnimations,
  });

  final List<Road> roads;
  final int visibleRoad;
  final bool isOffline;
  final ValueChanged<int> onChanged;
  final bool disableAnimations;

  @override
  State<_RoadSelector> createState() => _RoadSelectorState();
}

class _RoadSelectorState extends State<_RoadSelector> {
  final _focusNode = FocusNode(debugLabel: 'Playback road selector');
  FocusNode? _focusBeforeOpen;
  bool _pointerActivation = false;

  String _name(int index) => index >= 0 && index < widget.roads.length
      ? (widget.roads[index].name.trim().isEmpty
            ? '播放线路 ${index + 1}'
            : widget.roads[index].name)
      : '暂无线路';

  void _toggleMenu(MenuController controller) {
    final pointerActivation = _pointerActivation;
    _pointerActivation = false;
    if (controller.isOpen) {
      controller.close();
      return;
    }
    final previousFocus = FocusManager.instance.primaryFocus;
    _focusBeforeOpen = pointerActivation && previousFocus == _focusNode
        ? null
        : previousFocus;
    controller.open();
  }

  void _handleClose() {
    if (!mounted) return;
    final previousFocus = _focusBeforeOpen;
    _focusBeforeOpen = null;
    if (previousFocus == null ||
        previousFocus.context?.mounted != true ||
        !previousFocus.canRequestFocus) {
      _focusNode.unfocus(
        disposition: UnfocusDisposition.previouslyFocusedChild,
      );
      return;
    }
    if (previousFocus is FocusScopeNode) {
      // Do not restore the scope's last child: it may be this menu button.
      previousFocus.requestScopeFocus();
    } else {
      previousFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Widget _buildMenuItem(int index, double width) {
    final tokens = KazumiThemeTokens.of(context);
    final road = widget.roads[index];
    final selected = index == widget.visibleRoad;
    final last = index == widget.roads.length - 1;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 4),
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: MenuItemButton(
          key: ValueKey('road-option-$index'),
          onPressed: () => widget.onChanged(index),
          style: ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(width, 50)),
            padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            ),
            visualDensity: VisualDensity.standard,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: WidgetStatePropertyAll(
              selected ? tokens.accentSoft : tokens.surface2,
            ),
            foregroundColor: WidgetStatePropertyAll(
              selected ? tokens.accent : tokens.textPrimary,
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: selected ? tokens.accent : tokens.hairline,
                ),
              ),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _name(index),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? tokens.accent : tokens.textPrimary,
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${road.data.length} 集',
                style: TextStyle(
                  color: selected ? tokens.accent : tokens.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final canSwitch = widget.roads.length > 1;
    final reduceMotion =
        widget.disableAnimations || MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          constraints.maxWidth,
          MediaQuery.sizeOf(context).width - 28,
        );
        return MenuAnchor(
          childFocusNode: _focusNode,
          crossAxisUnconstrained: false,
          consumeOutsideTap: true,
          animated: !reduceMotion,
          onClose: _handleClose,
          alignmentOffset: const Offset(0, 6),
          style: MenuStyle(
            alignment: AlignmentDirectional.bottomStart,
            backgroundColor: WidgetStatePropertyAll(tokens.surface1),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            elevation: const WidgetStatePropertyAll(8),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(10)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: tokens.hairline),
              ),
            ),
            minimumSize: WidgetStatePropertyAll(Size(width, 0)),
            maximumSize: WidgetStatePropertyAll(
              Size(
                width,
                math.min(400, MediaQuery.sizeOf(context).height - 32),
              ),
            ),
            visualDensity: VisualDensity.standard,
          ),
          menuChildren: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 10),
              child: Text(
                '选择播放线路',
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (var i = 0; i < widget.roads.length; i++)
              _buildMenuItem(i, width - 20),
          ],
          builder: (context, controller, child) {
            final open = controller.isOpen;
            return Semantics(
              button: canSwitch,
              expanded: canSwitch ? open : null,
              label: canSwitch ? '切换播放线路' : null,
              child: Material(
                animationDuration: duration,
                color: open ? tokens.accentSoft : tokens.surface1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: open ? tokens.accent : tokens.hairline,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  focusNode: _focusNode,
                  onTapUp: canSwitch ? (_) => _pointerActivation = true : null,
                  onTap: canSwitch ? () => _toggleMenu(controller) : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            widget.isOffline
                                ? Icons.offline_pin_rounded
                                : Icons.hub_outlined,
                            size: 16,
                            color: tokens.accent,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.isOffline ? '离线观看' : '播放线路',
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                _name(widget.visibleRoad),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: open
                                      ? tokens.accent
                                      : tokens.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (canSwitch) ...[
                          const SizedBox(width: 8),
                          AnimatedRotation(
                            turns: open ? 0.5 : 0,
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: open
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _EpisodeRow extends StatefulWidget {
  const _EpisodeRow({
    super.key,
    required this.episodeNumber,
    required this.name,
    required this.last,
    required this.selected,
    required this.isPlaying,
    required this.isOffline,
    required this.disableAnimations,
    required this.onTap,
    this.download,
    this.showDownload = false,
    this.onDownload,
  });

  final int episodeNumber;
  final String name;
  final bool last;
  final bool selected;
  final bool isPlaying;
  final bool isOffline;
  final bool disableAnimations;
  final VoidCallback onTap;
  final DownloadEpisode? download;
  final bool showDownload;
  final VoidCallback? onDownload;

  @override
  State<_EpisodeRow> createState() => _EpisodeRowState();
}

class _EpisodeRowState extends State<_EpisodeRow>
    with SingleTickerProviderStateMixin {
  late final _press = AnimationController.unbounded(vsync: this);

  bool get _reduceMotion =>
      widget.disableAnimations || MediaQuery.disableAnimationsOf(context);

  void _setPressed(bool pressed) {
    final target = pressed ? 1.0 : 0.0;
    if (_reduceMotion) {
      _press.value = target;
      return;
    }
    _press.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: 500,
          ratio: 0.8,
        ),
        _press.value,
        target,
        _press.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final status = widget.isOffline
        ? DownloadStatus.completed
        : widget.download?.status;
    final downloadLabel = switch (status) {
      DownloadStatus.completed => '已缓存',
      DownloadStatus.downloading => '正在缓存',
      DownloadStatus.failed => '缓存失败',
      DownloadStatus.paused => '缓存已暂停',
      DownloadStatus.pending => '等待缓存',
      DownloadStatus.resolving => '正在解析',
      _ => null,
    };
    final playbackLabel = widget.selected
        ? (widget.isPlaying ? '正在播放' : '当前选集')
        : '播放';

    final supportingText = [
      if (widget.selected) playbackLabel,
      if (!widget.isOffline && downloadLabel != null)
        status == DownloadStatus.downloading
            ? '缓存 ${(widget.download!.progressPercent.clamp(0, 1) * 100).round()}%'
            : downloadLabel,
    ].join(' · ');

    final downloadTooltip = switch (status) {
      DownloadStatus.completed => '已缓存',
      DownloadStatus.downloading ||
      DownloadStatus.pending ||
      DownloadStatus.resolving => '正在缓存',
      DownloadStatus.paused => '继续缓存',
      DownloadStatus.failed => '重新缓存',
      _ => '缓存本集',
    };
    final downloadIcon = switch (status) {
      DownloadStatus.completed => Icons.download_done_rounded,
      DownloadStatus.downloading ||
      DownloadStatus.pending ||
      DownloadStatus.resolving => Icons.downloading_rounded,
      DownloadStatus.failed => Icons.refresh_rounded,
      _ => Icons.download_rounded,
    };

    final epNumText = widget.episodeNumber.toString().padLeft(2, '0');

    return AnimatedBuilder(
      animation: _press,
      builder: (context, child) {
        final press = _press.value.clamp(0.0, 1.0);
        return Padding(
          padding: EdgeInsets.only(bottom: widget.last ? 0 : 6),
          child: Material(
            animationDuration: _reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            color: widget.selected ? tokens.accentSoft : tokens.surface1,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                (14.0 - 3.0 * press).clamp(10.0, 14.0),
              ),
              side: BorderSide(
                color: widget.selected ? tokens.accent : tokens.hairline,
                width: widget.selected ? 1.3 : 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: child,
          ),
        );
      },
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              onTap: widget.onTap,
              selected: widget.selected,
              inMutuallyExclusiveGroup: true,
              label:
                  '${widget.name}，$playbackLabel'
                  '${downloadLabel == null ? '' : '，$downloadLabel'}',
              child: Tooltip(
                message:
                    '${widget.name} · $playbackLabel'
                    '${downloadLabel == null ? '' : ' · $downloadLabel'}',
                excludeFromSemantics: true,
                child: InkWell(
                  onTap: widget.onTap,
                  onHighlightChanged: _setPressed,
                  excludeFromSemantics: true,
                  child: ExcludeSemantics(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 54),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          10,
                          widget.showDownload ? 4 : 14,
                          10,
                        ),
                        child: Row(
                          children: [
                            Container(
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 32,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: widget.selected
                                    ? tokens.accent
                                    : tokens.surface2,
                                borderRadius: BorderRadius.circular(9),
                                border: widget.selected
                                    ? null
                                    : Border.all(color: tokens.hairline),
                              ),
                              child: widget.selected && widget.isPlaying
                                  ? Icon(
                                      Icons.graphic_eq_rounded,
                                      size: 16,
                                      color: tokens.onAccent,
                                    )
                                  : Text(
                                      epNumText,
                                      style: TextStyle(
                                        color: widget.selected
                                            ? tokens.onAccent
                                            : tokens.textSecondary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: widget.selected
                                          ? tokens.accent
                                          : tokens.textPrimary,
                                      fontSize: 14,
                                      fontWeight: widget.selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  if (supportingText.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      supportingText,
                                      style: TextStyle(
                                        color: status == DownloadStatus.failed
                                            ? tokens.danger
                                            : widget.selected
                                            ? tokens.accent.withValues(
                                                alpha: 0.85,
                                              )
                                            : tokens.textSecondary,
                                        fontSize: 11.5,
                                        fontWeight: widget.selected
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ],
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
          ),
          if (widget.showDownload)
            IconButton(
              tooltip: '$downloadTooltip ${widget.name}',
              onPressed: widget.onDownload,
              style: IconButton.styleFrom(
                foregroundColor: status == DownloadStatus.completed
                    ? tokens.healthy
                    : widget.selected
                    ? tokens.accent
                    : tokens.textSecondary,
                disabledForegroundColor:
                    (status == DownloadStatus.completed
                            ? tokens.healthy
                            : tokens.textSecondary)
                        .withValues(alpha: 0.7),
              ),
              icon: Icon(downloadIcon, size: 20),
            ),
        ],
      ),
    );
  }
}
