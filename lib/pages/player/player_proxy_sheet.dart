import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/network/proxy_rule_matcher.dart';
import 'package:kazumi/services/network/proxy_utils.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 播放页 / 线路抽屉 / 无法连接覆盖层共用的快捷代理转发弹层。
Future<void> showPlayerProxyQuickSheet(
  BuildContext context, {
  required String videoUrl,
  String? sourceName,
  Future<void> Function()? onRetry,
}) async {
  final targetRoute = await showAdaptiveBottomSheet<String>(
    context: context,
    maxHeightFactor: 0.84,
    compactLandscapeMaxHeightFactor: 0.94,
    builder: (context) => _PlayerProxyQuickSheet(
      videoUrl: videoUrl,
      sourceName: sourceName,
      onRetry: onRetry,
    ),
  );
  if (targetRoute != null && targetRoute.isNotEmpty && context.mounted) {
    await context.pushNamed(targetRoute);
  }
}

/// 复用于各频道播放失败覆盖层的紧凑代理转发快捷按钮。
class PlayerProxyQuickActionButton extends StatelessWidget {
  const PlayerProxyQuickActionButton({
    super.key,
    required this.videoUrl,
    this.sourceName,
    this.onRetry,
  });

  final String videoUrl;
  final String? sourceName;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: ProxyRoutingService.changes,
      builder: (context, _, _) {
        final decision = ProxyRoutingService.describeRouteForUrl(videoUrl);
        final active = decision.usesAnyProxy;
        return OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: active ? tokens.accent : tokens.textPrimary,
            backgroundColor: active ? tokens.accentSoft : tokens.surface2,
            side: BorderSide(
              color: active
                  ? tokens.accent.withValues(alpha: 0.65)
                  : tokens.hairline,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          onPressed: () => unawaited(
            showPlayerProxyQuickSheet(
              context,
              videoUrl: videoUrl,
              sourceName: sourceName,
              onRetry: onRetry,
            ),
          ),
          icon: Icon(
            active ? Icons.vpn_key_rounded : Icons.alt_route_rounded,
            size: 18,
          ),
          label: Text(
            active ? '代理已启用' : '代理转发',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        );
      },
    );
  }
}

class _PlayerProxyQuickSheet extends StatefulWidget {
  const _PlayerProxyQuickSheet({
    required this.videoUrl,
    this.sourceName,
    this.onRetry,
  });

  final String videoUrl;
  final String? sourceName;
  final Future<void> Function()? onRetry;

  @override
  State<_PlayerProxyQuickSheet> createState() => _PlayerProxyQuickSheetState();
}

class _PlayerProxyQuickSheetState extends State<_PlayerProxyQuickSheet> {
  bool _busy = false;

  Future<void> _addRuleAndRetry(String rule) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final hasServer = ProxyRoutingService.readSnapshot().endpoint != null;
      final added = await ProxyRoutingService.addRule(
        rule,
        activateRuleMode: true,
      );
      if (!added) {
        KazumiDialog.showToast(message: '无法添加该地址规则');
        return;
      }
      if (!hasServer) {
        KazumiDialog.showToast(message: '已加入规则「$rule」，请先配置代理服务器地址');
        if (mounted) setState(() {});
        return;
      }
      KazumiDialog.showToast(message: '已将「$rule」加入代理转发，正在重新加载');
      if (mounted) {
        Navigator.of(context).pop();
      }
      if (widget.onRetry != null) {
        await widget.onRetry!();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeRuleAndRetry(ProxyRule rule) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ProxyRoutingService.removeRule(rule);
      KazumiDialog.showToast(message: '已将「${rule.raw}」移出代理列表，切换直连重试');
      if (mounted) {
        Navigator.of(context).pop();
      }
      if (widget.onRetry != null) {
        await widget.onRetry!();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _switchToRuleMode() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ProxyRoutingService.setRoutingMode(ProxyRoutingMode.rules);
      KazumiDialog.showToast(message: '已切换为“按地址规则转发”模式');
      if (mounted) setState(() {});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openRoute(String routePath) {
    if (!mounted) return;
    Navigator.of(context).pop(routePath);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return ValueListenableBuilder<int>(
      valueListenable: ProxyRoutingService.changes,
      builder: (context, _, _) {
        final snapshot = ProxyRoutingService.readSnapshot();
        final decision = ProxyRoutingService.describeRouteForUrl(
          widget.videoUrl,
        );
        final hostRule = ProxyRuleMatcher.suggestHostRuleForUrl(
          widget.videoUrl,
        );
        final pathRule = ProxyRuleMatcher.suggestPathPrefixRuleForUrl(
          widget.videoUrl,
        );
        final matchedSavedRule = ProxyRoutingService.readRulesMatcher()
            .matchUrl(widget.videoUrl);

        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Column(
            children: [
              MaterialBottomSheetHeader(
                title: '代理转发设置',
                onClose: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: ListView(
                  padding: materialBottomSheetContentPadding,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: decision.usesAnyProxy
                            ? tokens.accentSoft
                            : tokens.surface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: decision.usesAnyProxy
                              ? tokens.accent.withValues(alpha: 0.55)
                              : tokens.hairline,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: decision.usesAnyProxy
                                  ? tokens.accent
                                  : tokens.surface3,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              decision.usesAnyProxy
                                  ? Icons.vpn_key_rounded
                                  : Icons.public_rounded,
                              size: 18,
                              color: decision.usesAnyProxy
                                  ? tokens.onAccent
                                  : tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '当前路由：${decision.summaryLabel}',
                                  style: textTheme.titleSmall?.copyWith(
                                    color: tokens.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  snapshot.endpoint != null
                                      ? '代理服务器：${snapshot.endpoint!.protocol.label} · ${snapshot.endpoint!.toDisplayUrl()}'
                                      : '尚未配置代理服务器，请先在网络设置中填写 HTTP/SOCKS5 地址',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (widget.sourceName != null &&
                        widget.sourceName!.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Icon(
                              Icons.sensors_rounded,
                              size: 15,
                              color: tokens.accent,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '当前线路：${widget.sourceName}',
                                style: textTheme.labelMedium?.copyWith(
                                  color: tokens.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: tokens.surface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: tokens.hairline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '当前视频地址',
                            style: textTheme.labelMedium?.copyWith(
                              color: tokens.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            widget.videoUrl.isEmpty
                                ? '尚未解析出具体播放地址（可前往规则列表手动添加域名）'
                                : widget.videoUrl,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textPrimary,
                              fontFamily: 'monospace',
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (hostRule != null) ...[
                      if (matchedSavedRule == null) ...[
                        FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _addRuleAndRetry(hostRule),
                          icon: const Icon(Icons.vpn_key_rounded),
                          label: Text(
                            widget.onRetry != null
                                ? '将域名 $hostRule 加入代理并重试'
                                : '将域名 $hostRule 加入代理列表',
                          ),
                        ),
                        if (pathRule != null && pathRule != hostRule) ...[
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _addRuleAndRetry(pathRule),
                            icon: const Icon(Icons.link_rounded),
                            label: const Text(
                              '仅代理当前路径前缀',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 4, left: 4),
                            child: Text(
                              '前缀：$pathRule',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ],
                      ] else ...[
                        if (!snapshot.isActive ||
                            snapshot.routingMode != ProxyRoutingMode.rules)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: FilledButton.icon(
                              onPressed: _busy
                                  ? null
                                  : () => _addRuleAndRetry(
                                      matchedSavedRule.raw,
                                    ),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(
                                snapshot.endpoint != null
                                    ? '启用按规则代理转发并重试'
                                    : '规则已在列表（需先配置代理服务器）',
                              ),
                            ),
                          ),
                        OutlinedButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _removeRuleAndRetry(matchedSavedRule),
                          icon: const Icon(Icons.link_off_rounded),
                          label: Text(
                            widget.onRetry != null
                                ? '移出代理规则（${matchedSavedRule.raw}）并直连重试'
                                : '从代理列表移出 ${matchedSavedRule.raw}',
                          ),
                        ),
                      ],
                    ] else
                      Text(
                        '当前无可用的远程 HTTP/HTTPS 视频地址，可直接前往规则管理页添加来源域名。',
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    if (snapshot.isGlobal) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _switchToRuleMode,
                        icon: const Icon(Icons.alt_route_rounded),
                        label: const Text('切换为“仅按地址规则转发”（国内源直连）'),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Container(
                      decoration: BoxDecoration(
                        color: tokens.surface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: tokens.hairline),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          ListTile(
                            leading: Icon(
                              Icons.tune_rounded,
                              color: tokens.accent,
                            ),
                            title: const Text('代理服务器配置'),
                            subtitle: Text(
                              snapshot.endpoint != null
                                  ? snapshot.endpoint!.toDisplayUrl()
                                  : '填写 HTTP / HTTPS / SOCKS5 代理地址',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _openRoute('/settings/proxy/editor'),
                          ),
                          Divider(height: 1, color: tokens.hairline),
                          ListTile(
                            leading: Icon(
                              Icons.rule_folder_rounded,
                              color: tokens.accent,
                            ),
                            title: const Text('管理需代理地址列表'),
                            subtitle: Text('当前共 ${snapshot.matcher.length} 条规则'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _openRoute('/settings/proxy/rules'),
                          ),
                        ],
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
