import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/pages/plugin_editor/rule_management_widgets.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/plugin/plugin_import_parser.dart';
import 'package:kazumi/services/plugin/plugin_url_import_service.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/encoding.dart';

enum RuleAddSource { catalog, url, clipboard, file, create }

Future<RuleAddSource?> showRuleAddDialog(BuildContext context) =>
    KazumiDialog.show<RuleAddSource>(
      context: context,
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        final textTheme = Theme.of(context).textTheme;
        return _RuleDialog(
          title: '添加规则',
          icon: Icons.add_circle_outline_rounded,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '选择一种方式，添加新的播放来源。',
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              for (final option in [
                (
                  RuleAddSource.catalog,
                  Icons.travel_explore_rounded,
                  '浏览规则仓库',
                  '发现并安装社区规则',
                ),
                (RuleAddSource.url, Icons.link_rounded, '从网址导入', '下载规则并预览确认'),
                if (!PlatformEnvironmentService.isTelevision)
                  (
                    RuleAddSource.clipboard,
                    Icons.content_paste_rounded,
                    '从剪贴板导入',
                    '粘贴规则链接或 JSON',
                  ),
                if (!PlatformEnvironmentService.isTelevision)
                  (
                    RuleAddSource.file,
                    Icons.file_open_outlined,
                    '从文件导入',
                    '读取本地 JSON 规则文件',
                  ),
                if (!PlatformEnvironmentService.isTelevision)
                  (
                    RuleAddSource.create,
                    Icons.edit_note_rounded,
                    '新建规则',
                    '从模板开始编写',
                  ),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TvFocusFrame(
                    radius: 14,
                    child: Material(
                      color: option.$1 == RuleAddSource.catalog
                          ? tokens.accentSoft
                          : tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: option.$1 == RuleAddSource.catalog
                              ? tokens.accent.withValues(alpha: 0.45)
                              : tokens.hairline,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        leading: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: option.$1 == RuleAddSource.catalog
                                ? tokens.accent.withValues(alpha: 0.18)
                                : tokens.surface2,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            option.$2,
                            size: 18,
                            color: option.$1 == RuleAddSource.catalog
                                ? tokens.accent
                                : tokens.textSecondary,
                          ),
                        ),
                        title: Text(
                          option.$3,
                          style: textTheme.titleSmall?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          option.$4,
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: tokens.textMuted,
                        ),
                        onTap: () => Navigator.of(context).pop(option.$1),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );

Future<bool> confirmRuleDeletion(
  BuildContext context,
  Set<String> names,
) async =>
    await KazumiDialog.show<bool>(
      context: context,
      builder: (context) {
        final tokens = KazumiThemeTokens.of(context);
        return _RuleDialog(
          title: names.length == 1 ? '删除这条规则？' : '删除 ${names.length} 条规则？',
          icon: Icons.delete_outline_rounded,
          iconColor: tokens.danger,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                names.take(5).join('、') + (names.length > 5 ? ' 等' : ''),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '删除后，使用这些规则的频道将失去对应片源。你可以稍后重新导入规则。',
                style: TextStyle(color: tokens.textSecondary, fontSize: 13),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('保留'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: Colors.white,
                minimumSize: const Size(84, 42),
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('删除'),
            ),
          ],
        );
      },
    ) ??
    false;

Future<void> showRuleShareDialog(BuildContext context, Plugin plugin) async {
  final link = jsonToKazumiBase64(jsonEncode(plugin.toJson()));
  await KazumiDialog.show<void>(
    context: context,
    builder: (context) {
      final tokens = KazumiThemeTokens.of(context);
      final textTheme = Theme.of(context).textTheme;
      return _RuleDialog(
        title: '分享规则',
        icon: Icons.ios_share_rounded,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              plugin.name,
              style: textTheme.titleMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '复制规则链接，对方可在「添加规则」中从剪贴板导入。',
              style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: tokens.surface1,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: tokens.hairline),
              ),
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: SelectableText(
                  link,
                  style: textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 17),
            label: const Text('复制链接'),
            onPressed: () async {
              try {
                await Clipboard.setData(ClipboardData(text: link));
                if (!context.mounted) return;
                KazumiDialog.dismiss(context: context);
                KazumiDialog.showToast(message: '规则链接已复制');
              } catch (_) {
                if (context.mounted) {
                  KazumiDialog.showToast(
                    context: context,
                    message: '复制失败，请重试',
                  );
                }
              }
            },
          ),
        ],
      );
    },
  );
}

Future<void> showRuleImportDialog(
  BuildContext context,
  PluginsController controller, {
  String initialValue = '',
}) => KazumiDialog.show<void>(
  context: context,
  clickMaskDismiss: false,
  builder: (context) =>
      _RuleImportDialog(controller: controller, initialValue: initialValue),
);

class _RuleImportDialog extends StatefulWidget {
  const _RuleImportDialog({
    required this.controller,
    required this.initialValue,
  });
  final PluginsController controller;
  final String initialValue;

  @override
  State<_RuleImportDialog> createState() => _RuleImportDialogState();
}

Future<void> showRuleUrlImportDialog(
  BuildContext context,
  PluginsController controller,
) => KazumiDialog.show<void>(
  context: context,
  clickMaskDismiss: false,
  builder: (context) => _RuleUrlImportDialog(controller: controller),
);

class _RuleUrlImportDialog extends StatefulWidget {
  const _RuleUrlImportDialog({required this.controller});
  final PluginsController controller;

  @override
  State<_RuleUrlImportDialog> createState() => _RuleUrlImportDialogState();
}

class _RuleUrlImportDialogState extends State<_RuleUrlImportDialog> {
  final _url = TextEditingController();
  CancelToken? _cancelToken;
  PluginImportParseResult? _preview;
  bool _loading = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _cancelToken?.cancel('已关闭导入窗口');
    _url.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    if (_loading || _saving) return;
    final token = CancelToken();
    _cancelToken = token;
    setState(() {
      _loading = true;
      _error = null;
      _preview = null;
    });
    try {
      final result = await PluginUrlImportService.load(
        _url.text,
        cancelToken: token,
      );
      if (!mounted) return;
      setState(() {
        _preview = result;
        if (result.plugins.isEmpty) {
          _error = result.failures.isEmpty
              ? '网址中没有有效规则。'
              : result.failures.first;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is FormatException && error.message.trim().isNotEmpty
              ? error.message
              : '规则下载失败，请检查网络、网址或文件格式后重试。';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final preview = _preview;
    if (_loading || _saving || preview == null || preview.plugins.isEmpty) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.updatePlugins(preview.plugins);
      if (!mounted) return;
      KazumiDialog.dismiss(context: context);
      KazumiDialog.showToast(message: '已导入 ${preview.plugins.length} 条规则');
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，预览已保留，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final preview = _preview;
    return PopScope(
      canPop: !_saving,
      child: _RuleDialog(
        title: '从网址导入规则',
        icon: Icons.link_rounded,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '输入 JSON 或规则分享文本的网址，下载后预览确认。同身份规则会被替换。',
              style: TextStyle(color: tokens.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _url,
              enabled: !_loading && !_saving,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _download(),
              onChanged: (_) => setState(() {
                _preview = null;
                _error = null;
              }),
              decoration: ruleInputDecoration(
                context,
                label: '规则网址',
                hint: 'https://example.com/rules.json',
              ).copyWith(errorText: _error, errorMaxLines: 4),
            ),
            if (preview != null && preview.plugins.isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tokens.surface1,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: tokens.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '可导入 ${preview.plugins.length} 条，重复 ${preview.duplicateCount} 条，失败 ${preview.failureCount} 条',
                      style: TextStyle(
                        color: tokens.accent,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 140),
                      child: SingleChildScrollView(
                        child: Text(
                          preview.plugins.map((plugin) => plugin.name).join('\n'),
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                    if (preview.failureCount > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        preview.failures.join('\n'),
                        style: TextStyle(color: tokens.danger, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          OutlinedButton(
            onPressed: _loading || _saving || _url.text.trim().isEmpty
                ? null
                : _download,
            child: Text(_loading ? '正在下载' : '下载预览'),
          ),
          FilledButton(
            onPressed:
                _loading ||
                    _saving ||
                    preview == null ||
                    preview.plugins.isEmpty
                ? null
                : _save,
            child: Text(_saving ? '正在保存' : '确认导入'),
          ),
        ],
      ),
    );
  }
}

class _RuleImportDialogState extends State<_RuleImportDialog> {
  late final _text = TextEditingController(text: widget.initialValue);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    if (_saving) return;
    final result = PluginImportParser.parse(_text.text);
    if (result.plugins.isEmpty) {
      setState(
        () => _error = result.failures.isEmpty
            ? '没有识别到规则，请粘贴规则链接或 JSON。'
            : result.failures.first,
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.controller.updatePlugins(result.plugins);
      if (!mounted) return;
      KazumiDialog.dismiss(context: context);
      KazumiDialog.showToast(
        message:
            '已导入 ${result.plugins.length} 条规则'
            '，跳过重复 ${result.duplicateCount} 条，失败 ${result.failureCount} 条',
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，内容已保留，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return PopScope(
      canPop: !_saving,
      child: _RuleDialog(
        title: '导入规则',
        icon: Icons.content_paste_go_rounded,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '支持多条 kazumi:// 链接、单条 JSON 或 JSON 数组。同名规则会被替换。',
              style: TextStyle(color: tokens.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _text,
              enabled: !_saving,
              minLines: 4,
              maxLines: 8,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                color: tokens.textPrimary,
              ),
              onChanged: (_) => setState(() => _error = null),
              decoration: ruleInputDecoration(
                context,
                label: '规则内容',
                hint: '在这里粘贴规则链接或 JSON',
              ).copyWith(
                alignLabelWithHint: true,
                errorText: _error,
                errorMaxLines: 4,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton.icon(
            onPressed: _saving || _text.text.trim().isEmpty ? null : _import,
            icon: _saving
                ? const LoadingIndicator(size: 18)
                : const Icon(Icons.download_rounded, size: 18),
            label: Text(_saving ? '正在导入' : '导入规则'),
          ),
        ],
      ),
    );
  }
}

class _RuleDialog extends StatelessWidget {
  const _RuleDialog({
    required this.title,
    required this.icon,
    required this.content,
    required this.actions,
    this.iconColor,
  });

  final String title;
  final IconData icon;
  final Color? iconColor;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final tint = iconColor ?? tokens.accent;
    return AlertDialog(
      backgroundColor: tokens.surface2,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: tokens.hairline),
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      insetPadding: const EdgeInsets.all(20),
      scrollable: true,
      icon: Center(
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(icon, color: tint, size: 24),
        ),
      ),
      title: Text(
        title,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          color: tokens.textPrimary,
          fontWeight: FontWeight.w700,
        ),
      ),
      content: SizedBox(width: 460, child: content),
      actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      actionsOverflowButtonSpacing: 8,
      actions: actions,
    );
  }
}
