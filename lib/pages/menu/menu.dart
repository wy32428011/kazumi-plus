import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/navigation.dart';
import 'package:kazumi/pages/menu/route_visibility.dart';
import 'package:kazumi/pages/router.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/pages/media/media_home_page.dart';
import 'package:kazumi/pages/media/source_browse_page.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class _ShellDestinationSpec {
  const _ShellDestinationSpec({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const List<_ShellDestinationSpec> _kShellDestinations = [
  _ShellDestinationSpec(
    label: '放映室',
    icon: Icons.local_movies_outlined,
    selectedIcon: Icons.local_movies_rounded,
  ),
  _ShellDestinationSpec(
    label: '时间表',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month_rounded,
  ),
  _ShellDestinationSpec(
    label: '片单',
    icon: Icons.bookmarks_outlined,
    selectedIcon: Icons.bookmarks_rounded,
  ),
  _ShellDestinationSpec(
    label: '我的',
    icon: Icons.tune_outlined,
    selectedIcon: Icons.tune_rounded,
  ),
];

class ScaffoldMenu extends StatefulWidget {
  const ScaffoldMenu({super.key, required this.location});

  final String location;

  @override
  State<ScaffoldMenu> createState() => _ScaffoldMenu();
}

class _ScaffoldMenu extends State<ScaffoldMenu> with RouteAware {
  final _outletKey = GlobalKey<RouterOutletState>();

  /// 侧栏节点随外壳存活，内容页切换或返回时仍能定位当前入口。
  final _tvMenuFocusNodes = List.generate(
    _kShellDestinations.length,
    (index) => FocusNode(debugLabel: '电视侧栏 $index'),
  );
  final _tvOutletFocusNode = FocusNode(debugLabel: '电视内容边界');
  bool _tvRailDimmed = false;
  late final _tvOutletTraversalPolicy = _TvOutletTraversalPolicy(
    onLeftEdge: _focusTelevisionMenu,
  );
  late int _selectedIndex = menu.indexForPath(widget.location);
  DateTime? _lastExitPromptAt;

  /// The shell sits at the bottom of the root stack and stays mounted while
  /// other pages cover it, so it publishes that state for its subtree.
  bool _isCovered = false;

  @override
  void didUpdateWidget(covariant ScaffoldMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      _selectedIndex = menu.indexForPath(widget.location);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) {
      rootRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    rootRouteObserver.unsubscribe(this);
    for (final node in _tvMenuFocusNodes) {
      node.dispose();
    }
    _tvOutletFocusNode.dispose();
    super.dispose();
  }

  @override
  void didPushNext() => _setCovered(true);

  @override
  void didPopNext() => _setCovered(false);

  void _setCovered(bool value) {
    if (!mounted || _isCovered == value) {
      return;
    }
    setState(() => _isCovered = value);
  }

  void _selectDestination(int index) {
    _lastExitPromptAt = null;
    if (index == _selectedIndex) {
      return;
    }
    final outlet = _outletKey.currentState;
    if (outlet == null) return;
    outlet.navigate('/tab${menu.getPath(index)}/');
    setState(() => _selectedIndex = index);
  }

  /// 只承接当前可见内容页的左边界，不从弹层或文本编辑中夺取焦点。
  bool _focusTelevisionMenu(FocusNode currentNode) {
    if (!PlatformEnvironmentService.isTelevision ||
        !mounted ||
        _isCovered ||
        ModalRoute.of(context)?.isCurrent != true ||
        !currentNode.hasPrimaryFocus ||
        !currentNode.ancestors.contains(_tvOutletFocusNode)) {
      return false;
    }
    final focusedContext = currentNode.context;
    if (focusedContext == null || !focusedContext.mounted) {
      return false;
    }
    final focusedRoute = ModalRoute.of(focusedContext);
    if (focusedRoute is! PageRoute ||
        !focusedRoute.isCurrent ||
        focusedContext.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    final menuNode = _tvMenuFocusNodes[_selectedIndex];
    if (!menuNode.canRequestFocus || menuNode.context == null) {
      return false;
    }
    menuNode.requestFocus();
    return true;
  }

  void _handleSystemBack(BuildContext context) {
    if (_outletKey.currentState?.maybePop() ?? false) {
      _lastExitPromptAt = null;
      return;
    }

    if (_selectedIndex != 0) {
      _selectDestination(0);
      return;
    }

    final now = DateTime.now();
    final lastPromptAt = _lastExitPromptAt;
    if (lastPromptAt == null ||
        now.difference(lastPromptAt) > const Duration(seconds: 2)) {
      _lastExitPromptAt = now;
      KazumiDialog.showToast(message: '再按一次退出应用', context: context);
      return;
    }

    _lastExitPromptAt = null;
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return RouteVisibility(
      isCovered: _isCovered,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _handleSystemBack(context);
          }
        },
        child: OrientationBuilder(
          builder: (context, orientation) {
            if (PlatformEnvironmentService.isTelevision) {
              return _televisionMenu(context);
            }
            return orientation == Orientation.portrait
                ? _bottomMenu(context, _selectedIndex)
                : _sideMenu(context, _selectedIndex);
          },
        ),
      ),
    );
  }

  /// 电视使用固定柔和圆角侧栏（188dp），初始落在放映室入口，右键进入内容区。
  Widget _televisionMenu(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final isDark = tokens.isDark;
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: SafeArea(
        child: Row(
          children: [
            AnimatedOpacity(
              opacity: _tvRailDimmed ? 0.74 : 1.0,
              duration: const Duration(milliseconds: 140),
              child: Container(
                width: 188,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      tokens.surface1,
                      Color.lerp(tokens.surface1, tokens.canvas, 0.35)!,
                    ],
                  ),
                  border: Border(
                    right: BorderSide(
                      color: tokens.hairline.withValues(
                        alpha: isDark ? 0.35 : 0.65,
                      ),
                      width: 0.7,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 14, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  tokens.accent.withValues(alpha: 0.24),
                                  tokens.accentSoft,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: tokens.accentBorder.withValues(
                                  alpha: 0.65,
                                ),
                                width: 0.8,
                              ),
                            ),
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                              color: tokens.accent,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Kazumi Plus',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: tokens.textPrimary,
                                        letterSpacing: 0.2,
                                      ),
                                ),
                                Text(
                                  '曜石流光 · TV',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(color: tokens.textMuted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (
                                var index = 0;
                                index < _kShellDestinations.length;
                                index++
                              )
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: TvAction(
                                    key: ValueKey('tv-menu-$index'),
                                    focusNode: _tvMenuFocusNodes[index],
                                    autofocus: index == _selectedIndex,
                                    label: _kShellDestinations[index].label,
                                    selected: index == _selectedIndex,
                                    radius: 16,
                                    onPressed: () => _selectDestination(index),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 13,
                                      ),
                                      child: Row(
                                        children: [
                                          AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 140,
                                            ),
                                            width: 3.5,
                                            height: index == _selectedIndex
                                                ? 20
                                                : 0,
                                            decoration: BoxDecoration(
                                              color: tokens.accent,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                          ),
                                          SizedBox(
                                            width: index == _selectedIndex
                                                ? 9
                                                : 4,
                                          ),
                                          Icon(
                                            index == _selectedIndex
                                                ? _kShellDestinations[index]
                                                      .selectedIcon
                                                : _kShellDestinations[index]
                                                      .icon,
                                            size: 21,
                                            color: index == _selectedIndex
                                                ? tokens.accent
                                                : tokens.textSecondary,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              _kShellDestinations[index].label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: index == _selectedIndex
                                                    ? tokens.textPrimary
                                                    : tokens.textSecondary,
                                                fontWeight:
                                                    index == _selectedIndex
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surface2.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: tokens.hairline.withValues(alpha: 0.4),
                            width: 0.7,
                          ),
                        ),
                        child: Text(
                          '方向键导航\n确认选择 · 返回上一级',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Focus(
                focusNode: _tvOutletFocusNode,
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (hasFocus) {
                  if (_tvRailDimmed != hasFocus && mounted) {
                    setState(() => _tvRailDimmed = hasFocus);
                  }
                },
                child: FocusTraversalGroup(
                  policy: _tvOutletTraversalPolicy,
                  child: _outlet(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _outlet(BuildContext context, {BorderRadius? borderRadius}) {
    final tokens = KazumiThemeTokens.of(context);
    Widget child = NotificationListener<NavigationNotification>(
      // A non-poppable outlet must not override the shell's PopScope state.
      onNotification: (notification) => !notification.canHandlePop,
      child: RouterOutlet(key: _outletKey),
    );
    if (borderRadius != null) {
      child = ClipRRect(borderRadius: borderRadius, child: child);
    }
    return ColoredBox(color: tokens.canvas, child: child);
  }

  /// 弹出频道分类面板，选中后回到首页并切换频道。
  Future<void> _showCategories() async {
    final library = SourceMediaLibrary.instance;
    final current = MediaKind.parse(library.preference('home.kind'));
    final tokens = KazumiThemeTokens.of(context);
    final kind = await showModalBottomSheet<MediaKind>(
      context: context,
      backgroundColor: tokens.surface1,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: LayoutBuilder(
            builder: (context, constraints) => Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final kind in MediaKind.values)
                  SizedBox(
                    width: (constraints.maxWidth - 36) / 4,
                    child: Material(
                      color: kind == current
                          ? tokens.accentSoft
                          : tokens.surface2,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(sheetContext).pop(kind),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 14,
                            horizontal: 4,
                          ),
                          child: Column(
                            children: [
                              Icon(
                                MediaChannelBar.iconFor(kind),
                                color: tokens.accent,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                kind.label,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    await library.setPreference('home.kind', kind.name);
    if (!mounted) return;
    homeChannelRequest.value = null;
    homeChannelRequest.value = kind;
    _selectDestination(0);
  }

  /// 移动端竖屏柔和圆润胶囊底栏（低开销、高响应触控）。
  Widget _bottomMenu(BuildContext context, int selectedIndex) {
    final tokens = KazumiThemeTokens.of(context);
    final isDark = tokens.isDark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: _outlet(context),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.lerp(tokens.surface1, tokens.surface2, 0.18),
          border: Border(
            top: BorderSide(
              color: tokens.hairline.withValues(alpha: isDark ? 0.35 : 0.65),
              width: 0.6,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 62,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  for (
                    var index = 0;
                    index < _kShellDestinations.length;
                    index++
                  ) ...[
                    if (index == 1)
                      Expanded(
                        child: _MobileBottomNavItem(
                          spec: const _ShellDestinationSpec(
                            label: '分类',
                            icon: Icons.grid_view_outlined,
                            selectedIcon: Icons.grid_view_rounded,
                          ),
                          selected: false,
                          tokens: tokens,
                          disableAnimations: disableAnimations,
                          onTap: _showCategories,
                        ),
                      ),
                    Expanded(
                      child: _MobileBottomNavItem(
                        spec: _kShellDestinations[index],
                        selected: index == selectedIndex,
                        tokens: tokens,
                        disableAnimations: disableAnimations,
                        onTap: () => _selectDestination(index),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openUnifiedSearch(BuildContext context) {
    final library = SourceMediaLibrary.instance;
    final kind = MediaKind.parse(library.preference('home.kind'));
    if (kind == MediaKind.anime) {
      context.pushNamed('/search/');
    } else if (kind.isLive) {
      context.pushNamed('/live/search');
    } else if (kind.isF1) {
      context.pushNamed('/f1/search');
    } else if (kind.isSportsLive) {
      context.pushNamed('/sports-live/search');
    } else if (kind.isShortDrama) {
      context.pushNamed('/short-drama/search');
    } else {
      context.pushNamed(
        '/media/search',
        arguments: MediaSearchArgs(kind: kind),
      );
    }
  }

  /// 桌面端与宽屏侧边悬浮胶囊导航栏（带精致品牌顶标与柔和左侧指示条）。
  Widget _sideMenu(BuildContext context, int selectedIndex) {
    final tokens = KazumiThemeTokens.of(context);
    final isDark = tokens.isDark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      body: Row(
        children: [
          Container(
            width: 78,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  tokens.surface1,
                  Color.lerp(tokens.surface1, tokens.canvas, 0.30)!,
                ],
              ),
              border: Border(
                right: BorderSide(
                  color: tokens.hairline.withValues(alpha: isDark ? 0.35 : 0.65),
                  width: 0.7,
                ),
              ),
            ),
            child: SafeArea(
              right: false,
              child: EmbeddedNativeControlArea(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: (constraints.maxHeight - 20).clamp(
                            0.0,
                            double.infinity,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _DesktopBrandCrest(tokens: tokens),
                            const SizedBox(height: 10),
                            _DesktopSearchButton(
                              tokens: tokens,
                              onTap: () => _openUnifiedSearch(context),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Container(
                                width: 28,
                                height: 0.8,
                                color: tokens.hairline.withValues(alpha: 0.5),
                              ),
                            ),
                            for (
                              var index = 0;
                              index < _kShellDestinations.length;
                              index++
                            )
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _DesktopSideNavItem(
                                  spec: _kShellDestinations[index],
                                  selected: index == selectedIndex,
                                  tokens: tokens,
                                  disableAnimations: disableAnimations,
                                  onTap: () => _selectDestination(index),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Expanded(child: _outlet(context)),
        ],
      ),
    );
  }
}

class _DesktopBrandCrest extends StatelessWidget {
  const _DesktopBrandCrest({required this.tokens});

  final KazumiThemeTokens tokens;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tokens.accent.withValues(alpha: 0.22),
                  tokens.surface2,
                ],
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: tokens.accentBorder.withValues(alpha: 0.65),
                width: 0.8,
              ),
            ),
            child: Icon(
              Icons.play_arrow_rounded,
              color: tokens.accent,
              size: 20,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'PLUS',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.4,
              color: tokens.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopSearchButton extends StatefulWidget {
  const _DesktopSearchButton({required this.tokens, required this.onTap});

  final KazumiThemeTokens tokens;
  final VoidCallback onTap;

  @override
  State<_DesktopSearchButton> createState() => _DesktopSearchButtonState();
}

class _DesktopSearchButtonState extends State<_DesktopSearchButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    return Tooltip(
      message: '全局检索片名、演员或导演',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 46,
              height: 42,
              decoration: BoxDecoration(
                color: _hovered ? tokens.accentSoft : tokens.surface2,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _hovered
                      ? tokens.accentBorder
                      : tokens.hairlineStrong.withValues(alpha: 0.45),
                  width: 0.8,
                ),
              ),
              child: Icon(
                Icons.search_rounded,
                color: tokens.accent,
                size: 21,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopSideNavItem extends StatefulWidget {
  const _DesktopSideNavItem({
    required this.spec,
    required this.selected,
    required this.tokens,
    required this.disableAnimations,
    required this.onTap,
  });

  final _ShellDestinationSpec spec;
  final bool selected;
  final KazumiThemeTokens tokens;
  final bool disableAnimations;
  final VoidCallback onTap;

  @override
  State<_DesktopSideNavItem> createState() => _DesktopSideNavItemState();
}

class _DesktopSideNavItemState extends State<_DesktopSideNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final selected = widget.selected;
    final duration = widget.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 160);

    return Semantics(
      button: true,
      selected: selected,
      label: widget.spec.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
            decoration: BoxDecoration(
              gradient: selected
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        tokens.accent.withValues(
                          alpha: tokens.isDark ? 0.18 : 0.13,
                        ),
                        tokens.accentSoft.withValues(
                          alpha: tokens.isDark ? 0.08 : 0.06,
                        ),
                      ],
                    )
                  : null,
              color: selected
                  ? null
                  : (_hovered ? tokens.surface2 : Colors.transparent),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected
                    ? tokens.accentBorder.withValues(alpha: 0.65)
                    : (_hovered
                          ? tokens.hairline.withValues(alpha: 0.5)
                          : Colors.transparent),
                width: 0.8,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  left: 0,
                  child: AnimatedContainer(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    width: 3,
                    height: selected ? 18 : 0,
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      selected ? widget.spec.selectedIcon : widget.spec.icon,
                      size: 21,
                      color: selected
                          ? tokens.accent
                          : (_hovered
                                ? tokens.textPrimary
                                : tokens.textSecondary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.spec.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        letterSpacing: 0.15,
                        color: selected
                            ? tokens.accent
                            : (_hovered
                                  ? tokens.textPrimary
                                  : tokens.textSecondary),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileBottomNavItem extends StatelessWidget {
  const _MobileBottomNavItem({
    required this.spec,
    required this.selected,
    required this.tokens,
    required this.disableAnimations,
    required this.onTap,
  });

  final _ShellDestinationSpec spec;
  final bool selected;
  final KazumiThemeTokens tokens;
  final bool disableAnimations;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 170);

    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                width: selected ? 56 : 44,
                height: 30,
                decoration: BoxDecoration(
                  color: selected ? tokens.accentSoft : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  border: selected
                      ? Border.all(
                          color: tokens.accentBorder.withValues(alpha: 0.55),
                          width: 0.8,
                        )
                      : null,
                ),
                alignment: Alignment.center,
                child: Icon(
                  selected ? spec.selectedIcon : spec.icon,
                  size: 21,
                  color: selected ? tokens.accent : tokens.textSecondary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                spec.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  letterSpacing: 0.15,
                  color: selected ? tokens.accent : tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// RouterOutlet 的路由焦点范围默认在边缘停止；电视只补齐回侧栏路径。
class _TvOutletTraversalPolicy extends ReadingOrderTraversalPolicy {
  _TvOutletTraversalPolicy({required this.onLeftEdge});

  final bool Function(FocusNode currentNode) onLeftEdge;

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (super.inDirection(currentNode, direction)) {
      return true;
    }
    if (direction != TraversalDirection.left || !onLeftEdge(currentNode)) {
      return false;
    }
    // 离开内容范围后清除方向回溯，重新进入时以当前页面焦点为准。
    final scope = currentNode.nearestScope;
    if (scope != null) {
      invalidateScopeData(scope);
    }
    return true;
  }
}
