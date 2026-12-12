import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:kazumi/utils/device.dart';

/// 在隐藏系统原生标题栏的桌面端窗口中，提供可拖拽移动窗口的无侵入透明热区。
class DragToMoveArea extends StatelessWidget {
  const DragToMoveArea({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => isDesktop() ? windowManager.startDragging() : null,
      child: child,
    );
  }
}
