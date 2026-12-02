import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bean/appbar/desktop_window_frame.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:window_manager/window_manager.dart';

class _FakeDesktopWindow {
  bool maximized = false;
  bool fullscreen = false;
  bool focused = true;

  int minimizeCalls = 0;
  int maximizeCalls = 0;
  int unmaximizeCalls = 0;
  int closeCalls = 0;
  int dragCalls = 0;
  int popupMenuCalls = 0;
  final List<WindowListener> listeners = [];

  late final DesktopWindowActions actions = DesktopWindowActions(
    isMaximized: () async => maximized,
    isFullScreen: () async => fullscreen,
    isFocused: () async => focused,
    minimize: () async {
      minimizeCalls++;
    },
    maximize: () async {
      maximizeCalls++;
      maximized = true;
    },
    unmaximize: () async {
      unmaximizeCalls++;
      maximized = false;
    },
    close: () async {
      closeCalls++;
    },
    startDragging: () async {
      dragCalls++;
    },
    popUpWindowMenu: () async {
      popupMenuCalls++;
    },
    addListener: listeners.add,
    removeListener: listeners.remove,
  );
}

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe();

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  int count = 0;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: TextButton(
        onPressed: () => setState(() => count++),
        child: Text('probe:$count'),
      ),
    );
  }
}

void main() {
  testWidgets('右上角展示最小化、最大化与关闭按钮并按正确顺序贴齐窗口右上角', (tester) async {
    final fake = _FakeDesktopWindow();
    final fullscreen = ValueNotifier<bool>(false);
    final pip = ValueNotifier<bool>(false);
    addTearDown(fullscreen.dispose);
    addTearDown(pip.dispose);

    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSilverSaltTheme(brightness: Brightness.dark),
        builder: (context, child) => DesktopWindowFrame(
          enabled: true,
          actions: fake.actions,
          fullscreenListenable: fullscreen,
          pipListenable: pip,
          enableSystemMenu: true,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Center(child: Text('content'))),
      ),
    );
    await tester.pumpAndSettle();

    final minFinder = find.byKey(const ValueKey('desktop-window-minimize'));
    final maxFinder = find.byKey(const ValueKey('desktop-window-maximize'));
    final closeFinder = find.byKey(const ValueKey('desktop-window-close'));

    expect(minFinder, findsOneWidget);
    expect(maxFinder, findsOneWidget);
    expect(closeFinder, findsOneWidget);
    expect(find.byTooltip('最小化'), findsOneWidget);
    expect(find.byTooltip('最大化'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);

    final minRect = tester.getRect(minFinder);
    final maxRect = tester.getRect(maxFinder);
    final closeRect = tester.getRect(closeFinder);

    final titleBarRect = tester.getRect(
      find.byKey(const ValueKey('desktop-window-title-bar')),
    );
    expect(titleBarRect.top, 0);
    expect(titleBarRect.height, kDesktopWindowTitleBarHeight);
    expect(minRect.top, 0);
    expect(maxRect.top, 0);
    expect(closeRect.top, 0);
    expect(minRect.right, closeTo(maxRect.left, 0.1));
    expect(maxRect.right, closeTo(closeRect.left, 0.1));
    expect(closeRect.right, closeTo(1280, 0.1));
    expect(closeRect.height, kDesktopWindowTitleBarHeight - 1);
  });

  testWidgets('点击最小化、最大化/还原、关闭与标题栏交互触发对应窗口动作', (tester) async {
    final fake = _FakeDesktopWindow();
    final fullscreen = ValueNotifier<bool>(false);
    final pip = ValueNotifier<bool>(false);
    addTearDown(fullscreen.dispose);
    addTearDown(pip.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSilverSaltTheme(brightness: Brightness.light),
        builder: (context, child) => DesktopWindowFrame(
          enabled: true,
          actions: fake.actions,
          fullscreenListenable: fullscreen,
          pipListenable: pip,
          enableSystemMenu: true,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('desktop-window-minimize')));
    await tester.pump();
    expect(fake.minimizeCalls, 1);

    await tester.tap(find.byKey(const ValueKey('desktop-window-maximize')));
    await tester.pumpAndSettle();
    expect(fake.maximizeCalls, 1);
    expect(find.byTooltip('向下还原'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('desktop-window-maximize')));
    await tester.pumpAndSettle();
    expect(fake.unmaximizeCalls, 1);
    expect(find.byTooltip('最大化'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('desktop-window-close')));
    await tester.pump();
    expect(fake.closeCalls, 1);

    // 标题栏空白区域支持拖拽、双击最大化/还原与右键系统菜单
    final dragArea = find.byKey(const ValueKey('desktop-window-drag-area'));
    await tester.drag(dragArea, const Offset(40, 0));
    await tester.pump();
    expect(fake.dragCalls, greaterThanOrEqualTo(1));

    await tester.tap(dragArea);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(dragArea);
    await tester.pumpAndSettle();
    expect(fake.maximizeCalls, 2);
    expect(find.byTooltip('向下还原'), findsOneWidget);

    await tester.tap(dragArea, buttons: kSecondaryMouseButton);
    await tester.pump();
    expect(fake.popupMenuCalls, 1);
  });

  testWidgets('系统窗口状态事件同步更新最大化图标，全屏与画中画自动隐藏且保留子页面状态', (
    tester,
  ) async {
    final fake = _FakeDesktopWindow();
    final fullscreen = ValueNotifier<bool>(false);
    final pip = ValueNotifier<bool>(false);
    addTearDown(fullscreen.dispose);
    addTearDown(pip.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSilverSaltTheme(brightness: Brightness.dark),
        builder: (context, child) => DesktopWindowFrame(
          enabled: true,
          actions: fake.actions,
          fullscreenListenable: fullscreen,
          pipListenable: pip,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: _StatefulProbe()),
      ),
    );
    await tester.pumpAndSettle();
    expect(fake.listeners, hasLength(1));

    // 推进子组件内部状态
    await tester.tap(find.text('probe:0'));
    await tester.pump();
    expect(find.text('probe:1'), findsOneWidget);

    // 外部系统最大化/还原事件同步图标与提示
    fake.maximized = true;
    fake.listeners.single.onWindowMaximize();
    await tester.pump();
    expect(find.byTooltip('向下还原'), findsOneWidget);

    fake.maximized = false;
    fake.listeners.single.onWindowUnmaximize();
    await tester.pump();
    expect(find.byTooltip('最大化'), findsOneWidget);

    // 进入/退出全屏隐藏并恢复标题栏，同时保留子页面状态
    fullscreen.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('desktop-window-title-bar')), findsNothing);
    expect(find.text('probe:1'), findsOneWidget);

    fullscreen.value = false;
    await tester.pump();
    expect(
      find.byKey(const ValueKey('desktop-window-title-bar')),
      findsOneWidget,
    );
    expect(find.text('probe:1'), findsOneWidget);

    // 进入/退出桌面画中画小窗隐藏并恢复标题栏，同时保留子页面状态
    pip.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('desktop-window-title-bar')), findsNothing);
    expect(find.text('probe:1'), findsOneWidget);

    pip.value = false;
    await tester.pump();
    expect(
      find.byKey(const ValueKey('desktop-window-title-bar')),
      findsOneWidget,
    );
    expect(find.text('probe:1'), findsOneWidget);

    // 窗口层原生全屏回调同样会隐藏标题栏
    fake.fullscreen = true;
    fake.listeners.single.onWindowEnterFullScreen();
    await tester.pump();
    expect(find.byKey(const ValueKey('desktop-window-title-bar')), findsNothing);

    fake.fullscreen = false;
    fake.listeners.single.onWindowLeaveFullScreen();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('desktop-window-title-bar')),
      findsOneWidget,
    );
  });

  testWidgets('禁用自定义标题栏时不渲染控制按钮也不注册监听，窄屏与悬停提示无异常', (tester) async {
    final fake = _FakeDesktopWindow();
    final fullscreen = ValueNotifier<bool>(false);
    final pip = ValueNotifier<bool>(false);
    addTearDown(fullscreen.dispose);
    addTearDown(pip.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSilverSaltTheme(brightness: Brightness.dark),
        builder: (context, child) => DesktopWindowFrame(
          enabled: false,
          actions: fake.actions,
          fullscreenListenable: fullscreen,
          pipListenable: pip,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Text('system-titlebar')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('desktop-window-title-bar')), findsNothing);
    expect(fake.listeners, isEmpty);
    expect(find.text('system-titlebar'), findsOneWidget);

    // 窄窗口与悬停 Tooltip（校验 Overlay 正常存在，不抛出 No Overlay 异常）
    tester.view.physicalSize = const Size(240, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildSilverSaltTheme(brightness: Brightness.light),
        builder: (context, child) => DesktopWindowFrame(
          enabled: true,
          actions: fake.actions,
          fullscreenListenable: fullscreen,
          pipListenable: pip,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const Scaffold(body: Text('narrow-window')),
      ),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('desktop-window-close'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('关闭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
