import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/network_mirror_settings.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/network/proxy_manager.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/network/proxy_utils.dart';
import 'package:kazumi/services/storage/storage.dart';

class ProxySettingsPage extends StatefulWidget {
  const ProxySettingsPage({super.key});

  @override
  State<ProxySettingsPage> createState() => _ProxySettingsPageState();
}

class _ProxySettingsPageState extends State<ProxySettingsPage> {
  Future<void> _setProxyEnabled(bool value) async {
    final endpoint = ProxyUtils.parseProxyEndpoint(
      GStorage.getSetting(SettingsKeys.proxyUrl),
    );
    if (value && endpoint == null) {
      KazumiDialog.showToast(message: '请先在代理服务器配置中填写有效的代理地址');
      return;
    }
    if (value && !GStorage.getSetting(SettingsKeys.proxyConfigured)) {
      await GStorage.putSetting(SettingsKeys.proxyConfigured, true);
    }
    await GStorage.putSetting(SettingsKeys.proxyEnable, value);
    if (value) {
      await ProxyManager.applyProxyAsync();
    } else {
      await ProxyManager.clearProxyAsync();
    }
    if (mounted) setState(() {});
  }

  Future<void> _selectRoutingMode(
    BuildContext context,
    ProxyRoutingMode current,
  ) async {
    final selected = await KazumiDialog.show<ProxyRoutingMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('转发模式'),
        children: [
          RadioGroup<ProxyRoutingMode>(
            groupValue: current,
            onChanged: (value) => Navigator.of(context).pop(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in ProxyRoutingMode.values)
                  RadioListTile<ProxyRoutingMode>(
                    value: mode,
                    title: Text(mode.label),
                    subtitle: Text(mode.description),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!mounted || selected == null || selected == current) return;
    await ProxyRoutingService.setRoutingMode(selected);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ProxyRoutingService.changes,
      builder: (context, _, _) {
        final snapshot = ProxyRoutingService.readSnapshot();
        final proxyEnabled = snapshot.enabled;
        final endpoint = snapshot.endpoint;
        final routingMode = snapshot.routingMode;
        final rulesCount = snapshot.matcher.length;

        final enableDescription = switch ((proxyEnabled, routingMode)) {
          (true, ProxyRoutingMode.rules) =>
            rulesCount > 0
                ? '仅将命中列表的 $rulesCount 条规则地址经由代理转发和接收'
                : '当前规则列表为空，请添加需要走代理的域名或视频地址',
          (true, ProxyRoutingMode.global) => '全部网络请求与视频流均经由代理服务器转发',
          _ => '开启后可全局代理或仅对指定视频/域名地址转发',
        };

        final serverDescription =
            endpoint != null
                ? '${endpoint.protocol.label} · ${endpoint.toDisplayUrl()}'
                : '支持 HTTP / HTTPS / SOCKS5 及用户名密码认证';

        final rulesDescription =
            rulesCount > 0
                ? (routingMode == ProxyRoutingMode.rules
                    ? '已配置 $rulesCount 条规则（按规则转发已生效）'
                    : '已配置 $rulesCount 条规则（切换为“按地址规则转发”后生效）')
                : '配置需要通过代理观看的视频域名、通配符或 URL 前缀';

        return SettingsDetailScaffold(
          title: const Text('网络设置'),
          body: SettingsList(
            sections: [
              const NetworkMirrorSettings(),
              SettingsSection(
                title: const Text('代理'),
                bottomInfo: const Text(
                  '使用“按地址规则转发”时，命中的视频源、直播流、线路测速、订阅与图片将经代理转发和接收，国内源保持直连；播放失败时也可在播放器中一键将当前地址加入代理。',
                ),
                tiles: [
                  SettingsTile.switchTile(
                    leading: Icons.vpn_key_rounded,
                    onToggle: (value) =>
                        _setProxyEnabled(value ?? !proxyEnabled),
                    title: const Text('启用代理'),
                    description: Text(enableDescription),
                    initialValue: proxyEnabled,
                  ),
                  SettingsTile(
                    leading: Icons.alt_route_rounded,
                    title: const Text('转发模式'),
                    description: Text(routingMode.description),
                    value: Text(
                      routingMode == ProxyRoutingMode.rules ? '按规则' : '全局',
                    ),
                    onPressed: (context) =>
                        _selectRoutingMode(context, routingMode),
                  ),
                  SettingsTile(
                    leading: Icons.tune_rounded,
                    onPressed: (_) async {
                      await context.pushNamed('/settings/proxy/editor');
                      if (mounted) setState(() {});
                    },
                    title: const Text('代理服务器配置'),
                    description: Text(serverDescription),
                  ),
                  SettingsTile(
                    leading: Icons.rule_folder_rounded,
                    onPressed: (_) async {
                      await context.pushNamed('/settings/proxy/rules');
                      if (mounted) setState(() {});
                    },
                    title: const Text('需代理地址列表'),
                    description: Text(rulesDescription),
                    value: rulesCount > 0 ? Text('$rulesCount 条') : null,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
