import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/pages/menu/route_visibility.dart';
import 'package:kazumi/pages/my/my_controller.dart';
import 'package:kazumi/pages/my/my_space_view.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class MyPage extends StatefulWidget {
  const MyPage({super.key, required this.controller});

  final MyController controller;

  @override
  State<MyPage> createState() => _MyPageState();
}

class _MyPageState extends State<MyPage> {
  bool _attached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setAttached(!RouteVisibility.isCoveredOf(context));
  }

  @override
  void didUpdateWidget(covariant MyPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_attached && oldWidget.controller != widget.controller) {
      oldWidget.controller.detach();
      widget.controller.attach();
    }
  }

  @override
  void dispose() {
    _setAttached(false);
    super.dispose();
  }

  void _setAttached(bool value) {
    if (_attached == value) return;
    _attached = value;
    if (value) {
      widget.controller.attach();
    } else {
      widget.controller.detach();
    }
  }

  String _readSyncStatusLabel() {
    try {
      final webDav = GStorage.getSetting(SettingsKeys.webDavEnable) == true;
      final bangumi =
          GStorage.getSetting(SettingsKeys.bangumiSyncEnable) == true;
      if (webDav && bangumi) return 'WebDAV + Bangumi 已启用';
      if (webDav) return 'WebDAV 云同步已启用';
      if (bangumi) return 'Bangumi 追番同步已启用';
    } catch (_) {
      // 测试或未初始化存储时降级为本地状态提示
    }
    return '本机独立媒体库';
  }

  void _open(MyDestination destination) =>
      context.pushNamed(switch (destination) {
        MyDestination.theme => '/settings/theme',
        MyDestination.player => '/settings/player',
        MyDestination.danmaku => '/settings/danmaku/',
        MyDestination.sourceHealth => '/settings/source-health',
        MyDestination.rules => '/settings/plugin/',
        MyDestination.history => '/settings/history/',
        MyDestination.downloads => '/settings/download/',
        MyDestination.sync => '/settings/sync',
        MyDestination.storage => '/settings/storage',
        MyDestination.about => '/settings/about/',
      });

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: SysAppBar(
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
                '我的',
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
        needTopOffset: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: MySettingsButton(
              onTap: () => context.pushNamed('/settings/'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        // 影视历史使用独立通知源，返回页面或进度更新后立即刷新摘要。
        child: AnimatedBuilder(
          animation: SourceMediaLibrary.instance,
          builder: (context, _) => Observer(
            builder: (context) => MySpaceView(
              stats: widget.controller.watchStats,
              syncStatusLabel: _readSyncStatusLabel(),
              sourceCollectionCount:
                  SourceMediaLibrary.instance.foldedCollections().length,
              sourceHistories: [
                for (final folded
                    in SourceMediaLibrary.instance.foldedHistories())
                  folded.primary,
              ],
              onOpen: _open,
            ),
          ),
        ),
      ),
    );
  }
}
