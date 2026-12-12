import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/network/proxy_rule_matcher.dart';
import 'package:kazumi/services/network/proxy_utils.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 需代理地址规则管理页。
class ProxyRulesPage extends StatefulWidget {
  const ProxyRulesPage({super.key});

  @override
  State<ProxyRulesPage> createState() => _ProxyRulesPageState();
}

class _ProxyRulesPageState extends State<ProxyRulesPage> {
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _addRuleFromInput() async {
    final raw = _inputController.text.trim();
    if (raw.isEmpty) return;

    final parsed = ProxyRule.tryParse(raw);
    if (parsed == null) {
      KazumiDialog.showToast(
        message: '规则格式无效，请输入域名（如 example.com）、通配符（*.cdn.net）或 URL 前缀',
      );
      return;
    }

    final existing = ProxyRoutingService.readRulesMatcher().rules;
    if (existing.any((r) => r.normalized == parsed.normalized)) {
      KazumiDialog.showToast(message: '规则「${parsed.raw}」已存在');
      _inputController.clear();
      return;
    }

    await ProxyRoutingService.addRule(parsed.raw);
    _inputController.clear();
    if (mounted) {
      KazumiDialog.showToast(message: '已添加代理规则：${parsed.raw}');
      setState(() {});
    }
  }

  Future<void> _removeRule(ProxyRule rule) async {
    await ProxyRoutingService.removeRule(rule);
    if (mounted) {
      KazumiDialog.showToast(message: '已移除规则：${rule.raw}');
      setState(() {});
    }
  }

  Future<void> _openBatchEditor() async {
    final currentText = ProxyRoutingService.readRulesMatcher().serialize();
    final controller = TextEditingController(text: currentText);
    try {
      final tokens = KazumiThemeTokens.of(context);
      final confirmed = await KazumiDialog.show<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: tokens.surface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: tokens.hairline),
          ),
          title: const Text('批量编辑需代理地址'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '每行一条规则，支持域名、通配符、主机:端口或 URL 前缀（# 开头为注释）：',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: controller,
                  maxLines: 10,
                  minLines: 6,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: InputDecoration(
                    hintText:
                        'example.com\n*.akamaized.net\nhttps://cdn.example.com/live/\n198.51.100.10:8080',
                    filled: true,
                    fillColor: tokens.surface1,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final parsedMatcher = ProxyRuleMatcher.parseText(controller.text);
      await ProxyRoutingService.saveRules(parsedMatcher.rules);
      if (mounted) {
        KazumiDialog.showToast(message: '已保存 ${parsedMatcher.length} 条代理规则');
        setState(() {});
      }
    } finally {
      controller.dispose();
    }
  }

  Future<void> _openMatchTester() async {
    final urlController = TextEditingController();
    try {
      await KazumiDialog.show<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) {
            final tokens = KazumiThemeTokens.of(context);
            final input = urlController.text.trim();
            final matcher = ProxyRoutingService.readRulesMatcher();
            final uri = Uri.tryParse(input);
            ProxyRule? matched;
            String? resultMessage;
            bool isMatch = false;

            if (input.isNotEmpty) {
              if (uri == null || uri.host.isEmpty) {
                final prefixed = Uri.tryParse('https://$input');
                if (prefixed != null && prefixed.host.isNotEmpty) {
                  matched = matcher.matchUri(prefixed);
                }
              } else {
                matched = matcher.matchUri(uri);
              }
              if (matched != null) {
                isMatch = true;
                resultMessage = '命中代理规则：${matched.raw}（${matched.kind.label}）';
              } else {
                resultMessage = '未命中规则，按规则模式下将保持直连';
              }
            }

            return AlertDialog(
              backgroundColor: tokens.surface2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: tokens.hairline),
              ),
              title: const Text('验证地址匹配'),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: urlController,
                      autofocus: true,
                      decoration: InputDecoration(
                        labelText: '输入待测试的视频或网站地址',
                        hintText: 'https://live.example.com/ch1/index.m3u8',
                        filled: true,
                        fillColor: tokens.surface1,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    if (resultMessage != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isMatch
                              ? tokens.accentSoft
                              : tokens.surface1,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isMatch
                                ? tokens.accent.withValues(alpha: 0.45)
                                : tokens.hairline,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isMatch
                                  ? Icons.vpn_key_rounded
                                  : Icons.public_rounded,
                              size: 18,
                              color: isMatch
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(resultMessage)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      urlController.dispose();
    }
  }

  Future<void> _confirmClearAll() async {
    final tokens = KazumiThemeTokens.of(context);
    final confirmed = await KazumiDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: tokens.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: tokens.hairline),
        ),
        title: const Text('清空代理规则'),
        content: const Text('确定清空全部需代理地址规则吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: tokens.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ProxyRoutingService.saveRules(const []);
    if (mounted) {
      KazumiDialog.showToast(message: '已清空需代理地址列表');
      setState(() {});
    }
  }

  Future<void> _importOverseasSportsPreset() async {
    final before = ProxyRoutingService.readRulesMatcher().rules;
    final beforeSet = {for (final r in before) r.normalized};
    final toAdd = <ProxyRule>[];
    for (final raw in ProxyRoutingService.overseasSportsProxyRules) {
      final parsed = ProxyRule.tryParse(raw);
      if (parsed != null && !beforeSet.contains(parsed.normalized)) {
        toAdd.add(parsed);
      }
    }
    if (toAdd.isEmpty) {
      KazumiDialog.showToast(message: '常用海外体育台代理规则均已在列表中');
      return;
    }
    await ProxyRoutingService.saveRules([...before, ...toAdd]);
    if (mounted) {
      KazumiDialog.showToast(message: '已导入 ${toAdd.length} 条海外体育台代理规则');
      setState(() {});
    }
  }

  Future<void> _enableRuleRoutingNow() async {
    final ok = await ProxyRoutingService.enableWithMode(ProxyRoutingMode.rules);
    if (!mounted) return;
    if (!ok) {
      await context.pushNamed('/settings/proxy/editor');
      if (mounted) setState(() {});
      return;
    }
    KazumiDialog.showToast(message: '已开启按地址规则转发');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return ValueListenableBuilder<int>(
      valueListenable: ProxyRoutingService.changes,
      builder: (context, _, _) {
        final snapshot = ProxyRoutingService.readSnapshot();
        final rules = snapshot.matcher.rules;
        final needsServer = snapshot.endpoint == null;
        final needsActivate =
            !needsServer &&
            rules.isNotEmpty &&
            (!snapshot.enabled ||
                snapshot.routingMode != ProxyRoutingMode.rules);

        return SettingsDetailScaffold(
          title: const Text('需代理地址列表'),
          actions: [
            IconButton(
              tooltip: '验证地址匹配',
              onPressed: _openMatchTester,
              icon: const Icon(Icons.troubleshoot_rounded),
            ),
            IconButton(
              tooltip: '批量编辑',
              onPressed: _openBatchEditor,
              icon: const Icon(Icons.edit_note_rounded),
            ),
            if (rules.isNotEmpty)
              IconButton(
                tooltip: '清空列表',
                onPressed: _confirmClearAll,
                icon: Icon(
                  Icons.delete_sweep_outlined,
                  color: tokens.danger,
                ),
              ),
            const SizedBox(width: 4),
          ],
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                children: [
                  if (needsServer)
                    _BannerCard(
                      icon: Icons.warning_amber_rounded,
                      accentColor: tokens.danger,
                      title: '尚未配置代理服务器',
                      subtitle: '请先填写 HTTP / SOCKS5 代理服务器地址，再启用规则转发。',
                      actionLabel: '去配置',
                      onAction: () async {
                        await context.pushNamed('/settings/proxy/editor');
                        if (mounted) setState(() {});
                      },
                    )
                  else if (needsActivate)
                    _BannerCard(
                      icon: Icons.alt_route_rounded,
                      accentColor: tokens.accent,
                      title: !snapshot.enabled
                          ? '代理总开关尚未启用'
                          : '当前为“全局代理”模式',
                      subtitle: !snapshot.enabled
                          ? '代理服务器 ${snapshot.endpoint!.toDisplayUrl()} 已就绪，开启“按地址规则转发”即可仅转发下方列表。'
                          : '全局模式下所有地址都会走代理；切换为“按地址规则转发”后将仅转发下方地址列表。',
                      actionLabel: '开启按规则转发',
                      onAction: _enableRuleRoutingNow,
                    ),
                  if (needsServer || needsActivate) const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: tokens.surface1,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: tokens.hairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _inputController,
                                focusNode: _inputFocus,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 13,
                                  color: tokens.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  hintText:
                                      '如 example.com、*.akamaized.net 或 https://cdn.example.com/live/',
                                  hintStyle: TextStyle(color: tokens.textMuted),
                                  isDense: true,
                                  filled: true,
                                  fillColor: tokens.surface2,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 11,
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: tokens.hairline,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: tokens.accent,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                                onSubmitted: (_) => _addRuleFromInput(),
                              ),
                            ),
                            const SizedBox(width: 10),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: tokens.accent,
                                foregroundColor: tokens.onAccent,
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: _addRuleFromInput,
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text('添加'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '支持格式：域名（自动包含子域名，如 example.com）、精确域名（=example.com）、通配符（*.cdn.net）、主机:端口（1.2.3.4:8080）或 URL 前缀。命中视频入口后，其跳转与分片会自动继承代理。',
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              backgroundColor: tokens.surface2,
                              side: BorderSide(color: tokens.hairline),
                              avatar: Icon(
                                Icons.sports_soccer_rounded,
                                size: 16,
                                color: tokens.accent,
                              ),
                              label: Text(
                                '一键导入常用海外体育台规则',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: _importOverseasSportsPreset,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text(
                      '已配置规则（${rules.length}）',
                      style: textTheme.labelLarge?.copyWith(
                        color: tokens.textSecondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (rules.isEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 32,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface1,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: tokens.hairline),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.rule_folder_outlined,
                            size: 38,
                            color: tokens.textMuted,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '暂未添加需代理地址',
                            style: textTheme.titleSmall?.copyWith(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '可在上方手动输入域名/URL，或在任意频道播放页的「更多选项 / 无法连接提示」中一键将当前视频地址加入代理。',
                            textAlign: TextAlign.center,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Material(
                      color: tokens.surface1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: tokens.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: rules.length,
                        separatorBuilder: (_, _) => Divider(
                          height: 1,
                          indent: 56,
                          endIndent: 16,
                          color: tokens.hairline,
                        ),
                        itemBuilder: (context, index) {
                          final rule = rules[index];
                          return ListTile(
                            dense: true,
                            leading: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: tokens.accentSoft,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                switch (rule.kind) {
                                  ProxyRuleKind.domainSuffix =>
                                    Icons.language_rounded,
                                  ProxyRuleKind.exactHost => Icons.dns_rounded,
                                  ProxyRuleKind.hostPort =>
                                    Icons.settings_ethernet_rounded,
                                  ProxyRuleKind.hostWildcard =>
                                    Icons.pattern_rounded,
                                  ProxyRuleKind.urlPrefix => Icons.link_rounded,
                                },
                                size: 17,
                                color: tokens.accent,
                              ),
                            ),
                            title: Text(
                              rule.raw,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 13,
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              rule.kind.label,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: '移除规则',
                              onPressed: () => _removeRule(rule),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 19,
                                color: tokens.textMuted,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BannerCard extends StatelessWidget {
  const _BannerCard({
    required this.icon,
    required this.accentColor,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final Color accentColor;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accentColor.withValues(alpha: 0.45)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: accentColor),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          FilledButton.tonal(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }
}
