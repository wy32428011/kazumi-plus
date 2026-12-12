import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 直播订阅源与 EPG 节目单管理页（支持启停预置源、添加远程 M3U/TXT、导入本地文件）。
class LiveSourcesPage extends StatefulWidget {
  const LiveSourcesPage({super.key, this.sourceService});

  final LiveSourceService? sourceService;

  @override
  State<LiveSourcesPage> createState() => _LiveSourcesPageState();
}

class _LiveSourcesPageState extends State<LiveSourcesPage> {
  late final LiveSourceService _service =
      widget.sourceService ?? inject<LiveSourceService>();
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_service.repository.tryEnsureInitialized());
  }

  Future<void> _showAddRemoteDialog() async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    var format = LivePlaylistFormat.auto;
    String? errorText;
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('添加直播订阅链接'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: '订阅名称（可选）',
                    hintText: '例如：家庭自定义源',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: '订阅地址 (M3U / M3U8 / TXT)',
                    hintText: 'https://example.com/live.m3u',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<LivePlaylistFormat>(
                  initialValue: format,
                  decoration: const InputDecoration(labelText: '列表格式'),
                  items: [
                    for (final item in LivePlaylistFormat.values)
                      DropdownMenuItem(value: item, child: Text(item.label)),
                  ],
                  onChanged: submitting
                      ? null
                      : (v) {
                          if (v != null) setDialogState(() => format = v);
                        },
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorText!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting
                  ? null
                  : () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      setDialogState(() {
                        submitting = true;
                        errorText = null;
                      });
                      try {
                        final sub = await _service.addRemoteSubscription(
                          name: nameController.text,
                          url: urlController.text,
                          format: format,
                        );
                        if (!dialogContext.mounted) return;
                        Navigator.of(dialogContext).pop();
                        KazumiDialog.showToast(
                          message:
                              '已添加「${sub.name}」，解析到 ${sub.cachedChannelCount} 条频道',
                        );
                      } catch (e) {
                        setDialogState(() {
                          submitting = false;
                          errorText = '$e';
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('校验并添加'),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    urlController.dispose();
  }

  Future<void> _importLocalFile() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['m3u', 'm3u8', 'txt'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      String content;
      if (picked.bytes != null) {
        content = utf8.decode(picked.bytes!, allowMalformed: true);
      } else if (picked.path != null) {
        content = await File(picked.path!).readAsString();
      } else {
        throw const FormatException('无法读取选中的文件内容');
      }
      final name = picked.name.replaceFirst(
        RegExp(r'\.(m3u8?|txt)$', caseSensitive: false),
        '',
      );
      final sub = await _service.importLocalPlaylist(
        name: name,
        content: content,
      );
      if (!mounted) return;
      KazumiDialog.showToast(
        message: '已导入「${sub.name}」，解析到 ${sub.cachedChannelCount} 条频道',
      );
    } catch (e) {
      if (mounted) {
        KazumiDialog.showToast(message: '导入失败：$e');
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _editCustomEpgDialog() async {
    final controller = TextEditingController(
      text: _service.repository.customEpgUrl,
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('自定义 EPG 节目单地址'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'XMLTV 地址（留空恢复默认内置源）',
            hintText: 'https://epg.112114.xyz/pp.xml',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              await _service.repository.setCustomEpgUrl(controller.text);
              if (!dialogContext.mounted) return;
              Navigator.of(dialogContext).pop();
              unawaited(_service.epgService.ensureLoaded(force: true));
            },
            child: const Text('保存并刷新'),
          ),
        ],
      ),
    );
    controller.dispose();
  }

  Future<void> _confirmDeleteSubscription(LiveSubscription sub) async {
    final confirmed = await KazumiDialog.show<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${sub.name}」？'),
        content: Text(
          sub.isPreset
              ? '删除后将移除该预置源的本地缓存，且后续版本升级不会强制恢复；您随时可以手动重新添加。'
              : '将删除该直播源及其本地缓存。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _service.repository.removeSubscription(sub.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _service,
        _service.repository,
        _service.epgService,
      ]),
      builder: (context, _) {
        final subs = _service.repository.subscriptions;
        final enabledCount = subs.where((s) => s.enabled).length;
        final epg = _service.epgService;
        final repo = _service.repository;
        return SettingsDetailScaffold(
          title: const Text('直播源与节目单'),
          actions: [
            IconButton(
              tooltip: '全部刷新',
              onPressed: _service.loading
                  ? null
                  : () => unawaited(_service.refreshAll(force: true)),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [tokens.surface2, tokens.surface1],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: tokens.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _badge(
                          tokens,
                          '启用 $enabledCount / ${subs.length} 源',
                          highlight: true,
                        ),
                        _badge(tokens, '聚合 ${_service.channels.length} 台'),
                        _badge(
                          tokens,
                          epg.indexedChannelCount > 0
                              ? 'EPG 覆盖 ${epg.indexedChannelCount} 台'
                              : (repo.epgEnabled ? 'EPG 待同步' : 'EPG 已关闭'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _showAddRemoteDialog,
                          icon: const Icon(Icons.add_link_rounded, size: 18),
                          label: const Text('添加链接'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _importing ? null : _importLocalFile,
                          icon: const Icon(
                            Icons.file_open_outlined,
                            size: 18,
                          ),
                          label: const Text('导入 M3U / TXT'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ContentSection(
                title: '直播订阅源 (${subs.length})',
                child: Column(
                  children: [
                    for (final sub in subs)
                      _buildSubscriptionTile(context, tokens, sub),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ContentSection(
                title: 'EPG 电子节目单与网络策略',
                child: Material(
                  color: tokens.surface1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: tokens.hairline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      SwitchListTile.adaptive(
                        title: const Text('启用 EPG 节目单'),
                        subtitle: Text(
                          epg.loading
                              ? '正在更新今日节目单…'
                              : epg.indexedChannelCount > 0
                              ? '已加载 ${epg.loadedDateKey} · 覆盖 ${epg.indexedChannelCount} 个频道标识'
                              : '展示频道当前正在播出的节目名称（失败自动静默降级）',
                        ),
                        value: repo.epgEnabled,
                        onChanged: (v) async {
                          await repo.setEpgEnabled(v);
                          if (v) unawaited(epg.ensureLoaded());
                        },
                      ),
                      Divider(height: 1, color: tokens.hairline),
                      ListTile(
                        leading: Icon(
                          Icons.event_note_rounded,
                          color: tokens.accent,
                        ),
                        title: const Text('自定义 EPG XMLTV 地址'),
                        subtitle: Text(
                          repo.customEpgUrl.isEmpty
                              ? '当前使用默认内置源（epg.112114.xyz 等三路回退）'
                              : repo.customEpgUrl,
                        ),
                        trailing: const Icon(Icons.edit_outlined, size: 18),
                        onTap: _editCustomEpgDialog,
                      ),
                      Divider(height: 1, color: tokens.hairline),
                      ListTile(
                        leading: Icon(
                          Icons.sync_rounded,
                          color: tokens.textSecondary,
                        ),
                        title: const Text('立即刷新今日节目单'),
                        trailing: const Icon(Icons.refresh_rounded, size: 18),
                        onTap: repo.epgEnabled
                            ? () => unawaited(epg.ensureLoaded(force: true))
                            : null,
                      ),
                      Divider(height: 1, color: tokens.hairline),
                      SwitchListTile.adaptive(
                        title: const Text('仅保留 IPv4 线路'),
                        subtitle: const Text(
                          '开启后自动过滤形如 [2409:...] 的 IPv6 直播地址',
                        ),
                        value: repo.hideIpv6WhenUnavailable,
                        onChanged: (v) =>
                            unawaited(repo.setHideIpv6WhenUnavailable(v)),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSubscriptionTile(
    BuildContext context,
    KazumiThemeTokens tokens,
    LiveSubscription sub,
  ) {
    final hasError = sub.lastError != null && sub.lastError!.isNotEmpty;
    final statusColor = !sub.enabled
        ? tokens.textMuted
        : hasError
        ? tokens.danger
        : tokens.healthy;
    final subtitleLines = <String>[
      if (sub.isLocalFile) '本地导入文件' else sub.url,
      if (sub.lastUpdatedAt != null)
        '已解析 ${sub.cachedChannelCount} 条 · 更新于 ${_formatTime(sub.lastUpdatedAt!)}'
      else if (sub.cachedChannelCount > 0)
        '已缓存 ${sub.cachedChannelCount} 条',
      if (hasError) '上次刷新失败：${sub.lastError}',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: tokens.surface1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: hasError
                ? tokens.danger.withValues(alpha: 0.45)
                : tokens.hairline,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 10),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          sub.name,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                        ),
                        _badge(tokens, sub.isPreset ? '预置' : '自定义'),
                        if (sub.requiresIpv6)
                          _badge(tokens, '需 IPv6', highlight: true),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitleLines.join('\n'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: hasError
                            ? Theme.of(context).colorScheme.error
                            : tokens.textSecondary,
                        height: 1.38,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch.adaptive(
                    value: sub.enabled,
                    onChanged: (value) => unawaited(
                      _service.repository.setSubscriptionEnabled(sub.id, value),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!sub.isLocalFile)
                        IconButton(
                          tooltip: '刷新此源',
                          iconSize: 18,
                          onPressed: _service.loading
                              ? null
                              : () => unawaited(
                                  _service.refreshSubscription(sub.id),
                                ),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      IconButton(
                        tooltip: '删除',
                        iconSize: 18,
                        onPressed: () =>
                            unawaited(_confirmDeleteSubscription(sub)),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(
    KazumiThemeTokens tokens,
    String text, {
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: highlight ? tokens.accentSoft : tokens.surface2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: highlight
              ? tokens.accent.withValues(alpha: 0.5)
              : tokens.hairline,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
          color: highlight ? tokens.accent : tokens.textSecondary,
        ),
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final local = time.toLocal();
    return '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }
}
