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
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// F1 频道独立源管理页：管理 F1 直播订阅、添加自定义 M3U/直链与配置回放补充引擎。
class F1SourcesPage extends StatefulWidget {
  const F1SourcesPage({
    super.key,
    this.liveService,
    this.replayService,
  });

  final F1LiveService? liveService;
  final F1ReplayService? replayService;

  @override
  State<F1SourcesPage> createState() => _F1SourcesPageState();
}

class _F1SourcesPageState extends State<F1SourcesPage> {
  late final F1LiveService _liveService =
      widget.liveService ?? inject<F1LiveService>();
  late final F1ReplayService _replayService =
      widget.replayService ?? inject<F1ReplayService>();
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_liveService.repository.tryEnsureInitialized());
  }

  Future<void> _showAddCustomDialog() async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    String? errorText;
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('添加自定义 F1 直播源'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: '频道 / 订阅名称',
                    hintText: '例如：Sky Sports F1 / 家庭高速五星源',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: 'M3U / TXT 订阅地址或直连 .m3u8 链接',
                    hintText: 'https://example.com/f1.m3u8',
                  ),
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
                        final sub = await _liveService.addCustomSource(
                          name: nameController.text,
                          url: urlController.text,
                        );
                        if (!dialogContext.mounted) return;
                        Navigator.of(dialogContext).pop();
                        KazumiDialog.showToast(
                          message:
                              '已添加「${sub.name}」（${sub.cachedChannelCount} 条线路）',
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
      final sub = await _liveService.importLocalPlaylist(
        name: name,
        content: content,
      );
      KazumiDialog.showToast(
        message: '已导入「${sub.name}」（${sub.cachedChannelCount} 条线路）',
      );
    } catch (e) {
      KazumiDialog.showToast(message: '导入失败：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _confirmDelete(LiveSubscription sub) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除 F1 直播源'),
        content: Text('确定删除「${sub.name}」吗？删除后应用升级不会自动重新安装该预置源。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _liveService.repository.removeSubscription(sub.id);
      _liveService.rebuildAggregation();
      KazumiDialog.showToast(message: '已删除 ${sub.name}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _liveService,
        _liveService.repository,
        _replayService,
      ]),
      builder: (context, _) {
        final subs = _liveService.repository.subscriptions;
        final enabledCount = subs.where((s) => s.enabled).length;
        return SettingsDetailScaffold(
          title: const Text('F1 直播与回放源管理'),
          actions: [
            IconButton(
              tooltip: '刷新直播源',
              onPressed: _liveService.loading
                  ? null
                  : () => unawaited(_liveService.refreshAll(force: true)),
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
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _pill(
                          tokens,
                          '启用 $enabledCount / ${subs.length} 直播源',
                          highlight: true,
                        ),
                        _pill(
                          tokens,
                          '提取 ${_liveService.broadcasters.length} 个转播台',
                        ),
                        _pill(
                          tokens,
                          '回放库 ${_replayService.items.length} 场',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _showAddCustomDialog,
                          icon: const Icon(Icons.add_link_rounded, size: 17),
                          label: const Text('添加链接 / 直链'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _importing ? null : _importLocalFile,
                          icon: const Icon(Icons.upload_file_rounded, size: 17),
                          label: const Text('导入 M3U / TXT'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ContentSection(
                title: 'F1 直播订阅池',
                description: '支持启停内置高可用源、添加自定义 M3U / 直链或导入本地播放列表',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final sub in subs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _buildSubTile(context, tokens, sub),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ContentSection(
                title: 'F1 回放引擎设置',
                child: Column(
                  children: [
                    Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      child: ListTile(
                        leading: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.verified_rounded,
                            color: tokens.accent,
                          ),
                        ),
                        title: Text(
                          '央视体育官方 F1 全场回放（主引擎）',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        subtitle: const Text(
                          '覆盖 2024–2026 正赛全场、排位赛、冲刺赛与官方集锦（采用公开未加密标清流，双 CDN 自动容灾）',
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      child: SwitchListTile.adaptive(
                        value: _liveService.repository.bilibiliReplayEnabled,
                        title: Text(
                          '启用哔哩哔哩 F1 回放补充源',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: tokens.textPrimary,
                          ),
                        ),
                        subtitle: const Text(
                          '提供 720P 未加密高清正赛、排位赛、冲刺赛及粤语/五星解说回放（推荐开启）',
                        ),
                        onChanged: (value) async {
                          await _liveService.repository
                              .setBilibiliReplayEnabled(value);
                        },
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

  Widget _buildSubTile(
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

    return Material(
      color: tokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: hasError
              ? tokens.danger.withValues(alpha: 0.45)
              : tokens.hairline,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
        ),
        title: Text(
          sub.name,
          style: TextStyle(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            hasError
                ? '同步异常：${sub.lastError}'
                : sub.isLocalFile
                ? '本地导入 · ${sub.cachedChannelCount} 条记录'
                : '已缓存 ${sub.cachedChannelCount} 条原始频道 · 自动提取 F1 转播台',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: hasError
                  ? Theme.of(context).colorScheme.error
                  : tokens.textSecondary,
            ),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!sub.isLocalFile)
              IconButton(
                tooltip: '刷新此源',
                onPressed: _liveService.loading
                    ? null
                    : () => unawaited(_liveService.refreshSubscription(sub.id)),
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            Switch.adaptive(
              value: sub.enabled,
              onChanged: (v) async {
                await _liveService.repository.setSubscriptionEnabled(sub.id, v);
                _liveService.rebuildAggregation();
              },
            ),
            IconButton(
              tooltip: '删除',
              onPressed: () => unawaited(_confirmDelete(sub)),
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: tokens.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(
    KazumiThemeTokens tokens,
    String label, {
    bool highlight = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
          color: highlight ? tokens.accent : tokens.textSecondary,
        ),
      ),
    );
  }
}
