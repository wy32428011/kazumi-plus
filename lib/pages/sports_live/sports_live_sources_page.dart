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
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 体育赛事直播源管理页：支持启停内置源、添加自定义 M3U / TXT 订阅或直链。
class SportsLiveSourcesPage extends StatefulWidget {
  const SportsLiveSourcesPage({super.key, this.sourceService});

  final SportsLiveSourceService? sourceService;

  @override
  State<SportsLiveSourcesPage> createState() => _SportsLiveSourcesPageState();
}

class _SportsLiveSourcesPageState extends State<SportsLiveSourcesPage> {
  late final SportsLiveSourceService _sourceService =
      widget.sourceService ?? inject<SportsLiveSourceService>();
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_sourceService.repository.tryEnsureInitialized());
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
          title: const Text('添加自定义体育直播源'),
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
                    hintText: '例如：个人高速足球源 / 英超专线',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: 'M3U / TXT 订阅地址或直连 .m3u8 链接',
                    hintText: 'https://example.com/sports.m3u',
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
                        final sub = await _sourceService.addCustomSource(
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
      final sub = await _sourceService.importLocalPlaylist(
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
        title: const Text('删除体育直播源'),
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
      await _sourceService.repository.removeSubscription(sub.id);
      _sourceService.rebuildAggregation();
      KazumiDialog.showToast(message: '已删除 ${sub.name}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _sourceService,
        _sourceService.repository,
      ]),
      builder: (context, _) {
        final subs = _sourceService.repository.subscriptions;
        final enabledCount = subs.where((s) => s.enabled).length;
        return SettingsDetailScaffold(
          title: const Text('体育赛事直播源管理'),
          actions: [
            IconButton(
              tooltip: '全部刷新',
              onPressed: _sourceService.loading
                  ? null
                  : () => unawaited(_sourceService.refreshAll(force: true)),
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
                          '启用 $enabledCount / ${subs.length} 源',
                          highlight: true,
                        ),
                        _pill(tokens, '聚合 ${_sourceService.entries.length} 路信号'),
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
                        OutlinedButton.icon(
                          onPressed: _sourceService.loading
                              ? null
                              : () => unawaited(
                                  _sourceService.refreshAll(force: true),
                                ),
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const Text('全部刷新'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ContentSection(
                title: '全品类体育直播订阅池',
                description:
                    '独立本机存储。内置国内体育台、全球单场赛事流、国际台与海外 FAST 台；可按需开启全球扩展池或导入自定义源。',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final sub in subs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _buildSubCard(context, tokens, sub),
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

  Widget _buildSubCard(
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
        title: Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              sub.name,
              style: TextStyle(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            _pill(tokens, sub.isPreset ? '内置源' : '自定义源'),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            [
              if (sub.cachedChannelCount > 0) '${sub.cachedChannelCount} 条条目',
              if (hasError)
                '错误：${sub.lastError}'
              else if (sub.lastUpdatedAt != null)
                '已缓存就绪',
            ].join(' · '),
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
                onPressed: _sourceService.loading
                    ? null
                    : () => unawaited(
                        _sourceService.refreshSubscription(sub.id),
                      ),
                icon: const Icon(Icons.sync_rounded),
              ),
            IconButton(
              tooltip: '删除',
              onPressed: () => unawaited(_confirmDelete(sub)),
              icon: const Icon(Icons.delete_outline),
            ),
            Switch.adaptive(
              value: sub.enabled,
              onChanged: (v) async {
                await _sourceService.repository.setSubscriptionEnabled(
                  sub.id,
                  v,
                );
                _sourceService.rebuildAggregation();
              },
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
