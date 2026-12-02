import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 红果短剧源管理页：管理公开无加密短剧全集回源站点，支持启停、删除与自定义 MacCMS 源接入。
class ShortDramaSourcesPage extends StatefulWidget {
  const ShortDramaSourcesPage({super.key, this.sourceService});

  final ShortDramaSourceService? sourceService;

  @override
  State<ShortDramaSourcesPage> createState() => _ShortDramaSourcesPageState();
}

class _ShortDramaSourcesPageState extends State<ShortDramaSourcesPage> {
  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();

  Future<void> _showAddDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    String? errorText;
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('添加自定义短剧采集源'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '来源名称',
                    hintText: '例如：我的短剧高速源',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'MacCMS JSON API 接口地址',
                    hintText: 'https://example.com/api.php/provide/vod/',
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
              onPressed: submitting ? null : () => Navigator.of(dialogCtx).pop(),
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
                        final cfg = await _sourceService.addCustomSource(
                          name: nameCtrl.text,
                          apiBaseUrl: urlCtrl.text,
                        );
                        if (!dialogCtx.mounted) return;
                        Navigator.of(dialogCtx).pop();
                        KazumiDialog.showToast(
                          message: '已添加短剧源「${cfg.name}」',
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
                  : const Text('测试并添加'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();
    urlCtrl.dispose();
  }

  Future<void> _confirmDelete(ShortDramaSourceConfig cfg) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('删除短剧源'),
        content: Text('确定删除「${cfg.name}」吗？删除后应用升级不会自动恢复该预置源。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _sourceService.repository.removeSource(cfg.id);
      KazumiDialog.showToast(message: '已删除 ${cfg.name}');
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
        final sources = _sourceService.repository.sources;
        return SettingsDetailScaffold(
          title: const Text('红果短剧源管理'),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              ContentSection(
                title: '公开无加密短剧全集回源池',
                description:
                    '独立本机存储。红果官方热榜负责实时同步剧目热度与上新，播放时从此源池匹配标准无加密全集 HLS 流（自动剔除擦边内容）。',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          onPressed: _showAddDialog,
                          icon: const Icon(Icons.add_link_rounded, size: 17),
                          label: const Text('添加自定义短剧源'),
                        ),
                      ),
                    ),
                    for (final s in sources)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: tokens.surface1,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(color: tokens.hairline),
                          ),
                          child: ListTile(
                            title: Text(
                              s.name,
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              [
                                s.isPreset ? '内置源' : '自定义源',
                                s.isStandardPort ? '标准 443 端口' : '非标端口备选',
                                '白名单 ${s.allAllowedCategoryIds.length} 类',
                              ].join(' · '),
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: '删除',
                                  onPressed: () => unawaited(_confirmDelete(s)),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                                Switch(
                                  value: s.enabled,
                                  onChanged: (v) => unawaited(
                                    _sourceService.repository.setSourceEnabled(
                                      s.id,
                                      v,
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
            ],
          ),
        );
      },
    );
  }
}
