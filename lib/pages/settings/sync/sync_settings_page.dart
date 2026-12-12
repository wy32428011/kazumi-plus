import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/pages/settings/sync/sync_settings_widgets.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/sync/bangumi_sync_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum _SyncStatus {
  unconnected('未连接', Icons.link_off_rounded),
  unconfigured('未配置', Icons.settings_outlined),
  connecting('正在连接', Icons.sync_rounded),
  connectionError('连接异常', Icons.error_outline_rounded),
  enabled('已开启', Icons.check_circle_outline_rounded),
  disabled('已关闭', Icons.pause_circle_outline_rounded),
  contentRequired('待选择内容', Icons.tune_rounded);

  const _SyncStatus(this.label, this.icon);

  final String label;
  final IconData icon;
}

class SyncSettingsPage extends StatefulWidget {
  const SyncSettingsPage({super.key});

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  Future<void> _open(String route) async {
    await context.pushNamed(route);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
    title: const Text('同步设置'),
    body: ListenableBuilder(
      listenable: BangumiSyncService(),
      builder: (context, _) {
        final tokens = KazumiThemeTokens.of(context);
        final bangumi = BangumiSyncService();
        final hasToken = GStorage.getSetting(
          SettingsKeys.bangumiAccessToken,
        ).trim().isNotEmpty;
        final bangumiEnabled = GStorage.getSetting(
          SettingsKeys.bangumiSyncEnable,
        );
        final hasServer = GStorage.getSetting(
          SettingsKeys.webDavURL,
        ).trim().isNotEmpty;
        final webDavEnabled = GStorage.getSetting(SettingsKeys.webDavEnable);
        final hasSyncContent =
            GStorage.getSetting(SettingsKeys.webDavEnableHistory) ||
            GStorage.getSetting(SettingsKeys.webDavEnableCollect) ||
            GStorage.getSetting(SettingsKeys.webDavEnableDanmakuShield);

        final cards = [
          _SyncServiceCard(
            title: '追番同步',
            service: 'Bangumi',
            description: '双向关联 Bangumi 账号，自动对齐全站追番状态。',
            contentTags: const ['想看', '在看', '看过', '搁置', '抛弃'],
            icon: Icons.bookmarks_rounded,
            accentColor: const Color(0xFFF472B6),
            status: bangumi.isConnecting
                ? _SyncStatus.connecting
                : bangumi.lastError != null
                ? _SyncStatus.connectionError
                : !hasToken
                ? _SyncStatus.unconnected
                : bangumiEnabled
                ? _SyncStatus.enabled
                : _SyncStatus.disabled,
            action: hasToken ? '管理追番同步' : '连接 Bangumi',
            onPressed: () => _open('/settings/bangumi/'),
          ),
          _SyncServiceCard(
            title: '多设备同步',
            service: 'WebDAV',
            description: '接入私有云盘或 NAS，跨桌面、手机与电视无缝续播。',
            contentTags: const ['动漫观看记录', '动漫收藏', '弹幕屏蔽词'],
            icon: Icons.devices_rounded,
            accentColor: tokens.accent,
            status: !hasServer
                ? _SyncStatus.unconfigured
                : webDavEnabled
                ? hasSyncContent
                      ? _SyncStatus.enabled
                      : _SyncStatus.contentRequired
                : _SyncStatus.disabled,
            action: hasServer ? '管理多设备同步' : '设置 WebDAV',
            onPressed: () => _open('/settings/webdav/'),
          ),
        ];

        return SyncPageBody(
          children: [
            const SyncPageIntro(
              icon: Icons.cloud_sync_rounded,
              title: '让追番保持同步',
              description:
                  '可单独启用任一服务或同时组合使用；影视与直播本地表独立保存在本机，不进入动漫云端目录。',
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final largeText =
                    MediaQuery.textScalerOf(context).scale(16) > 22;
                if (constraints.maxWidth >= 660 && !largeText) {
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: cards[0]),
                        const SizedBox(width: 14),
                        Expanded(child: cards[1]),
                      ],
                    ),
                  );
                }
                return Column(spacing: 14, children: cards);
              },
            ),
          ],
        );
      },
    ),
  );
}

class _SyncServiceCard extends StatelessWidget {
  const _SyncServiceCard({
    required this.title,
    required this.service,
    required this.description,
    required this.contentTags,
    required this.icon,
    required this.accentColor,
    required this.status,
    required this.action,
    required this.onPressed,
  });

  final String title;
  final String service;
  final String description;
  final List<String> contentTags;
  final IconData icon;
  final Color accentColor;
  final _SyncStatus status;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);

    return TvFocusFrame(
      radius: 18,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: tokens.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accentColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: accentColor.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Icon(icon, size: 22, color: accentColor),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _SyncStatusChip(status: status),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  service,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: accentColor,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 4),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in contentTags)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surface2,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: tokens.hairline),
                        ),
                        child: Text(
                          tag,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: StateActionButton.tonal(
                onPressed: onPressed,
                text: action,
                icon: Icons.arrow_forward_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SyncStatusChip extends StatelessWidget {
  const _SyncStatusChip({required this.status});

  final _SyncStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final color = switch (status) {
      _SyncStatus.connectionError => tokens.danger,
      _SyncStatus.enabled => tokens.healthy,
      _SyncStatus.connecting || _SyncStatus.contentRequired => tokens.warning,
      _ => tokens.textMuted,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(status.icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              status.label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
