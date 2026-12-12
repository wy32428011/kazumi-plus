import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/plugin_editor/rule_dialogs.dart';
import 'package:kazumi/plugins/api_rule_config.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/plugin/plugin_import_parser.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 红果短剧源管理页：复用统一 `Plugin` 规则体系，支持导入/导出/编辑/测试
/// API 直链与 XPath + 网页嗅探短剧规则，同时保留快捷 MacCMS 链接接入。
class ShortDramaSourcesPage extends StatefulWidget {
  const ShortDramaSourcesPage({
    super.key,
    this.sourceService,
    this.pluginsController,
  });

  final ShortDramaSourceService? sourceService;
  final PluginsController? pluginsController;

  @override
  State<ShortDramaSourcesPage> createState() => _ShortDramaSourcesPageState();
}

class _ShortDramaSourcesPageState extends State<ShortDramaSourcesPage> {
  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();

  PluginsController? get _pluginsController =>
      widget.pluginsController ?? _sourceService.pluginsController;

  @override
  void initState() {
    super.initState();
    unawaited(_sourceService.repository.tryEnsureInitialized());
  }

  Future<void> _showAddMacCmsDialog() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    String? errorText;
    var submitting = false;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('快捷添加 MacCMS 短剧源'),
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
              onPressed: submitting
                  ? null
                  : () => Navigator.of(dialogCtx).pop(),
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
                          message: '已添加短剧规则「${cfg.name}」',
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

  Future<void> _showImportRuleSheet(PluginsController controller) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => SimpleDialog(
        title: const Text('导入红果短剧规则'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogCtx).pop('url'),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.link_rounded),
              title: Text('从网址导入'),
              subtitle: Text('输入远程 JSON 规则地址并预览导入'),
            ),
          ),
          if (!PlatformEnvironmentService.isTelevision)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogCtx).pop('clipboard'),
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.content_paste_rounded),
                title: Text('从剪贴板导入'),
                subtitle: Text('粘贴 JSON 或 kazumi:// 规则链接（支持 XPath / API）'),
              ),
            ),
          if (!PlatformEnvironmentService.isTelevision)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogCtx).pop('file'),
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.file_open_outlined),
                title: Text('从本地文件导入'),
                subtitle: Text('读取本地 .json 短剧规则文件'),
              ),
            ),
          if (!PlatformEnvironmentService.isTelevision)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogCtx).pop('xpath_template'),
              child: const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.code_rounded),
                title: Text('新建 XPath + 网页嗅探规则'),
                subtitle: Text('从短剧 XPath 模板进入规则编辑器编写并测试'),
              ),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case 'url':
        await showRuleUrlImportDialog(context, controller);
      case 'clipboard':
        String? initialValue;
        try {
          initialValue = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
        } catch (_) {
          initialValue = null;
        }
        if (mounted) {
          await showRuleImportDialog(
            context,
            controller,
            initialValue: initialValue ?? '',
          );
        }
      case 'file':
        await _importFromFile(controller);
      case 'xpath_template':
        context.pushNamed(
          '/settings/plugin/editor',
          arguments: Plugin.fromShortDramaXPathTemplate(),
        );
    }
  }

  Future<void> _importFromFile(PluginsController controller) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        withData: true,
      );
      if (result == null) return;
      final file = result.files.single;
      final bytes =
          file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null) throw const FileSystemException('无法读取所选文件');
      final parsed = PluginImportParser.parse(utf8.decode(bytes));
      if (parsed.plugins.isEmpty) {
        KazumiDialog.showToast(
          message: parsed.failures.isEmpty
              ? '文件中没有可导入的规则'
              : parsed.failures.first,
        );
        return;
      }
      await controller.updatePlugins(parsed.plugins);
      KazumiDialog.showToast(
        message:
            '已导入 ${parsed.plugins.length} 条规则，'
            '跳过重复 ${parsed.duplicateCount} 条，失败 ${parsed.failureCount} 条',
      );
    } catch (error, stackTrace) {
      KazumiLogger().e(
        'ShortDramaSourcesPage: failed to import rule file',
        error: error,
        stackTrace: stackTrace,
      );
      KazumiDialog.showToast(message: '导入规则文件失败：$error');
    }
  }

  Future<void> _togglePlugin(
    PluginsController controller,
    Plugin plugin,
    bool enabled,
  ) async {
    final updated = Plugin.fromJson(plugin.toJson())..enabled = enabled;
    try {
      await controller.updatePlugin(updated, previous: plugin);
    } catch (e) {
      KazumiDialog.showToast(message: '更新规则状态失败：$e');
    }
  }

  Future<void> _confirmDeletePlugin(
    PluginsController controller,
    Plugin plugin,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('删除短剧规则'),
        content: Text('确定删除「${plugin.name}」吗？删除后应用升级不会自动恢复该预置规则。'),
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
      await controller.removePlugin(plugin);
      KazumiDialog.showToast(message: '已删除 ${plugin.name}');
    }
  }

  Future<void> _confirmDeleteLegacy(ShortDramaSourceConfig cfg) async {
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

  String _pluginSubtitle(Plugin plugin) {
    final isXPath =
        plugin.searchMode == RuleMode.xpath ||
        plugin.chapterMode == RuleMode.xpath;
    final channel = plugin.catalog?.channels[MediaKind.shortDrama.name];
    final modeLabel = isXPath
        ? 'XPath + 网页嗅探'
        : (plugin.useWebview ? 'API + 网页嗅探' : 'API 直链');
    final catalogLabel = channel != null
        ? '含最新目录 · 白名单 ${channel.categoryIds.length} 类'
        : '按剧名回源';
    final portLabel = isXPath
        ? null
        : (channel?.isStandardPort ?? true)
        ? '标准 443 端口'
        : '非标端口备选';
    return [
      modeLabel,
      catalogLabel,
      ?portLabel,
      if (plugin.version.isNotEmpty) 'v${plugin.version}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final controller = _pluginsController;

    if (controller != null) {
      return Observer(
        builder: (context) {
          final plugins = [
            for (final p in controller.pluginList)
              if (ShortDramaSourceService.isShortDramaPlugin(p)) p,
          ];
          final enabledCount = plugins.where((p) => p.enabled).length;

          return SettingsDetailScaffold(
            title: const Text('红果短剧规则管理'),
            actions: [
              TextButton.icon(
                onPressed: () => context.pushNamed('/settings/plugin'),
                icon: const Icon(Icons.extension_outlined, size: 18),
                label: const Text('全部规则'),
              ),
              const SizedBox(width: 8),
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
                            '启用 $enabledCount / ${plugins.length} 条规则',
                            highlight: true,
                          ),
                          _pill(tokens, '兼容 API 直链与 XPath 嗅探'),
                          _pill(tokens, '自动剔除擦边分类'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: () =>
                                unawaited(_showImportRuleSheet(controller)),
                            icon: const Icon(Icons.download_rounded, size: 17),
                            label: const Text('导入短剧规则'),
                          ),
                          if (!PlatformEnvironmentService.isTelevision)
                            FilledButton.tonalIcon(
                              onPressed: () => context.pushNamed(
                                '/settings/plugin/editor',
                                arguments:
                                    Plugin.fromShortDramaXPathTemplate(),
                              ),
                              icon: const Icon(Icons.code_rounded, size: 17),
                              label: const Text('新建 XPath 嗅探规则'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _showAddMacCmsDialog,
                            icon: const Icon(Icons.add_link_rounded, size: 17),
                            label: const Text('快捷添加 MacCMS'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                ContentSection(
                  title: '短剧播放与目录规则池（兼容 API 与 XPath 网页嗅探）',
                  description:
                      '已接入统一规则中心。红果官方实时榜单负责同步热度与上新，播放时按顺序从下方已启用的短剧规则回源；'
                      '支持通过 JSON、网址或 kazumi:// 链接导入任意 XPath 网页嗅探短剧规则，且自动过滤擦边内容。',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (plugins.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Text(
                            '当前尚未安装红果短剧规则，请点击上方「导入短剧规则」或「新建 XPath 嗅探规则」。',
                            style: TextStyle(color: tokens.textSecondary),
                          ),
                        ),
                      for (final plugin in plugins)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _buildPluginCard(
                            context,
                            tokens,
                            controller,
                            plugin,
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

    // 回退模式：未注入 PluginsController 时（例如独立旧单测）沿用本地短剧源仓库视图。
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
                    '红果官方热榜负责实时同步剧目热度与上新，播放时从此源池匹配标准无加密全集 HLS 流（自动剔除擦边内容）。',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          onPressed: _showAddMacCmsDialog,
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
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(color: tokens.hairline),
                          ),
                          child: ListTile(
                            title: Text(
                              s.name,
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w700,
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
                                  onPressed: () =>
                                      unawaited(_confirmDeleteLegacy(s)),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                                Switch.adaptive(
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

  Widget _buildPluginCard(
    BuildContext context,
    KazumiThemeTokens tokens,
    PluginsController controller,
    Plugin plugin,
  ) {
    final isXPath =
        plugin.searchMode == RuleMode.xpath ||
        plugin.chapterMode == RuleMode.xpath;
    return Material(
      color: tokens.surface1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tokens.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        onTap: () => context.pushNamed(
          '/settings/plugin/editor',
          arguments: plugin,
        ),
        leading: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: isXPath ? tokens.accentSoft : tokens.surface2,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isXPath
                  ? tokens.accent.withValues(alpha: 0.45)
                  : tokens.hairline,
            ),
          ),
          child: Icon(
            isXPath ? Icons.travel_explore_rounded : Icons.bolt_rounded,
            size: 19,
            color: isXPath ? tokens.accent : tokens.healthy,
          ),
        ),
        title: Text(
          plugin.name,
          style: TextStyle(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            _pluginSubtitle(plugin),
            style: TextStyle(
              fontSize: 12,
              color: tokens.textSecondary,
            ),
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '测试规则',
              onPressed: () => context.pushNamed(
                '/settings/plugin/test',
                arguments: plugin,
              ),
              icon: const Icon(Icons.science_outlined, size: 20),
            ),
            IconButton(
              tooltip: '分享规则',
              onPressed: () => unawaited(showRuleShareDialog(context, plugin)),
              icon: const Icon(Icons.ios_share_rounded, size: 19),
            ),
            IconButton(
              tooltip: '删除',
              onPressed: () =>
                  unawaited(_confirmDeletePlugin(controller, plugin)),
              icon: const Icon(Icons.delete_outline, size: 20),
            ),
            Switch.adaptive(
              value: plugin.enabled,
              onChanged: (v) =>
                  unawaited(_togglePlugin(controller, plugin, v)),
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
