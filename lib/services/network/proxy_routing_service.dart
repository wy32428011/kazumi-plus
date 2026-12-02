import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/network/local_proxy_relay_service.dart';
import 'package:kazumi/services/network/proxy_manager.dart';
import 'package:kazumi/services/network/proxy_rule_matcher.dart';
import 'package:kazumi/services/network/proxy_utils.dart';
import 'package:kazumi/services/network/system_proxy_service.dart';
import 'package:kazumi/services/storage/storage.dart';

/// 当前代理配置快照。
class ProxyRoutingSnapshot {
  const ProxyRoutingSnapshot({
    required this.enabled,
    required this.endpoint,
    required this.routingMode,
    required this.matcher,
  });

  static const ProxyRoutingSnapshot disabled = ProxyRoutingSnapshot(
    enabled: false,
    endpoint: null,
    routingMode: ProxyRoutingMode.global,
    matcher: ProxyRuleMatcher.empty(),
  );

  final bool enabled;
  final ProxyEndpoint? endpoint;
  final ProxyRoutingMode routingMode;
  final ProxyRuleMatcher matcher;

  bool get isActive => enabled && endpoint != null;
  bool get isGlobal => isActive && routingMode == ProxyRoutingMode.global;
  bool get isRuleBased => isActive && routingMode == ProxyRoutingMode.rules;
}

/// 单个 URL 的代理路由判定结果（供播放器详情、快捷代理面板与规则测试工具展示）。
class ProxyRouteDecision {
  const ProxyRouteDecision({
    required this.usesManualProxy,
    required this.usesSystemProxy,
    required this.routingMode,
    this.endpoint,
    this.matchedRule,
    this.systemProxyAuthority,
  });

  final bool usesManualProxy;
  final bool usesSystemProxy;
  final ProxyRoutingMode routingMode;
  final ProxyEndpoint? endpoint;
  final ProxyRule? matchedRule;
  final String? systemProxyAuthority;

  bool get usesAnyProxy => usesManualProxy || usesSystemProxy;

  String get summaryLabel {
    if (usesManualProxy && endpoint != null) {
      if (routingMode == ProxyRoutingMode.global) {
        return '全局代理 · ${endpoint!.toDisplayUrl()}';
      }
      final ruleText = matchedRule?.raw ?? '规则匹配';
      return '代理转发（$ruleText）· ${endpoint!.toDisplayUrl()}';
    }
    if (usesSystemProxy && systemProxyAuthority != null) {
      return '系统代理 · http://$systemProxyAuthority';
    }
    return '直连';
  }
}

/// 全应用统一的代理路由中心。
///
/// 统一协调 `DioFactory`、`ProxyAwareImageCacheManager`、`HlsProxyService`、
/// `LiveStreamProber`、`CandidateProbeOrchestrator`、`libmpv` 与各端 WebView：
/// - 支持全局代理与「按地址规则转发」双模式；
/// - 支持 HTTP / HTTPS / SOCKS5 代理及可选用户名密码认证；
/// - 当视频入口 URL 命中代理规则时，整条播放与探测会话继承代理（保障 M3U8 跨域分片与 302 跳转）；
/// - 当入口未命中规则但规则列表非空时，依然对后续跳转或子分片逐跳动态匹配。
class ProxyRoutingService {
  ProxyRoutingService._();

  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// 2026-12-02 实网核验可用的海外一线/FAST 体育频道域名预设（供「按地址规则转发」一键导入）。
  static const List<String> overseasSportsProxyRules = [
    '*.amagi.tv',
    '*.cloudfront.net',
    '*.streamlock.net',
    'stream.bottledesk.net',
    'cdnlivetv.tv',
    'tvsen6.aynaott.com',
    '85.237.89.160:9590',
    '23.237.104.106:8080',
  ];

  /// 安全读取当前代理配置快照（单测未初始化 Hive 时回退为禁用态）。
  static ProxyRoutingSnapshot readSnapshot() {
    try {
      final enabled = GStorage.getSetting(SettingsKeys.proxyEnable);
      final rawUrl = GStorage.getSetting(SettingsKeys.proxyUrl);
      final endpoint = ProxyUtils.parseProxyEndpoint(rawUrl);
      final mode = ProxyRoutingMode.parse(
        GStorage.getSetting(SettingsKeys.proxyRoutingMode),
      );
      final rulesText = GStorage.getSetting(SettingsKeys.proxyRules);
      final matcher = ProxyRuleMatcher.parseText(rulesText);
      return ProxyRoutingSnapshot(
        enabled: enabled,
        endpoint: endpoint,
        routingMode: mode,
        matcher: matcher,
      );
    } catch (_) {
      return ProxyRoutingSnapshot.disabled;
    }
  }

  /// 读取当前保存的规则匹配器（无论代理总开关是否开启，供设置页与快捷面板使用）。
  static ProxyRuleMatcher readRulesMatcher() {
    try {
      return ProxyRuleMatcher.parseText(
        GStorage.getSetting(SettingsKeys.proxyRules),
      );
    } catch (_) {
      return const ProxyRuleMatcher.empty();
    }
  }

  /// 同步当前配置到本地代理转发网关；在应用启动与代理配置修改后调用。
  static Future<void> syncRelayWithSettings() async {
    final snapshot = readSnapshot();
    final relay = LocalProxyRelayService.instance;
    relay.updateConfig(
      LocalProxyRelayConfig(
        upstream: snapshot.isActive ? snapshot.endpoint : null,
        routingMode: snapshot.routingMode,
        matcher: snapshot.matcher,
      ),
    );

    if (!snapshot.isActive) {
      changes.value++;
      return;
    }

    final endpoint = snapshot.endpoint!;
    try {
      if (endpoint.requiresLocalRelay) {
        await relay.ensureForceUpstreamPort();
      }
      if (snapshot.isRuleBased && snapshot.matcher.isNotEmpty) {
        await relay.ensureRuleBasedPort();
      }
    } catch (e) {
      KazumiLogger().w('Proxy: 启动本地代理转发网关失败', error: e);
    } finally {
      changes.value++;
    }
  }

  /// 判断任意 URL 当前的实际网络路由（供 UI 展示与测试验证）。
  static ProxyRouteDecision describeRouteForUrl(String rawUrl) {
    final snapshot = readSnapshot();
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.isEmpty || ProxyUtils.isLoopbackHost(uri.host)) {
      return ProxyRouteDecision(
        usesManualProxy: false,
        usesSystemProxy: false,
        routingMode: snapshot.routingMode,
        endpoint: snapshot.endpoint,
      );
    }

    if (snapshot.isActive) {
      if (snapshot.isGlobal) {
        return ProxyRouteDecision(
          usesManualProxy: true,
          usesSystemProxy: false,
          routingMode: snapshot.routingMode,
          endpoint: snapshot.endpoint,
        );
      }
      final matched = snapshot.matcher.matchUri(uri);
      return ProxyRouteDecision(
        usesManualProxy: matched != null,
        usesSystemProxy: false,
        routingMode: snapshot.routingMode,
        endpoint: snapshot.endpoint,
        matchedRule: matched,
      );
    }

    if (Platform.isWindows && SystemProxyService.isActive) {
      final sys = SystemProxyService.findProxy(uri);
      if (sys.startsWith('PROXY ')) {
        return ProxyRouteDecision(
          usesManualProxy: false,
          usesSystemProxy: true,
          routingMode: snapshot.routingMode,
          systemProxyAuthority: sys.substring(6).trim(),
        );
      }
    }

    return ProxyRouteDecision(
      usesManualProxy: false,
      usesSystemProxy: false,
      routingMode: snapshot.routingMode,
      endpoint: snapshot.endpoint,
    );
  }

  /// 供 `HttpClient.findProxy` 使用的同步 PAC 风格回调。
  static String findProxyForUri(Uri uri) {
    if (uri.host.isEmpty || ProxyUtils.isLoopbackHost(uri.host)) {
      return 'DIRECT';
    }
    final snapshot = readSnapshot();
    if (snapshot.isActive) {
      final shouldProxy =
          snapshot.isGlobal || snapshot.matcher.matchUri(uri) != null;
      if (!shouldProxy) {
        return 'DIRECT';
      }
      return _httpClientProxyDirective(snapshot.endpoint!);
    }

    if (Platform.isWindows && SystemProxyService.isActive) {
      return SystemProxyService.findProxy(uri);
    }
    return 'DIRECT';
  }

  /// 供 `EchClient` 等需要 `Uri?` 形式代理地址的调用方使用。
  static Uri? proxyUriFor(Uri uri) {
    final directive = findProxyForUri(uri);
    if (directive.startsWith('PROXY ')) {
      return Uri.tryParse('http://${directive.substring(6).trim()}');
    }
    return null;
  }

  /// 为单次媒体播放 / 探针会话构建 `findProxy` 回调。
  ///
  /// 若 [initialUrl] 本身已命中代理规则（或当前为全局代理），整条会话（包括 302 跳转与
  /// 跨域 HLS `.ts`/`.key` 分片）统一经由上游代理转发；否则对后续每个子请求动态匹配规则。
  static String Function(Uri uri) buildSessionProxyFinder({
    String? initialUrl,
  }) {
    final snapshot = readSnapshot();
    if (snapshot.isActive) {
      final endpoint = snapshot.endpoint!;
      final forceWholeSession =
          snapshot.isGlobal ||
          (initialUrl != null && snapshot.matcher.matchUrl(initialUrl) != null);
      if (forceWholeSession) {
        final directive = _httpClientProxyDirective(endpoint);
        return (Uri uri) {
          if (uri.host.isEmpty || ProxyUtils.isLoopbackHost(uri.host)) {
            return 'DIRECT';
          }
          return directive;
        };
      }
      if (snapshot.matcher.isEmpty) {
        return (_) => 'DIRECT';
      }
      return findProxyForUri;
    }

    if (Platform.isWindows && SystemProxyService.isActive) {
      return SystemProxyService.findProxy;
    }
    return (_) => 'DIRECT';
  }

  /// 在启动依赖同步 `findProxy` 的播放/探测会话前，确保本地转发网关（如需要）已绑定就绪。
  static Future<void> ensureRelayReadyForUrl(String? rawUrl) async {
    final snapshot = readSnapshot();
    if (!snapshot.isActive) return;

    final relay = LocalProxyRelayService.instance;
    relay.updateConfig(
      LocalProxyRelayConfig(
        upstream: snapshot.endpoint,
        routingMode: snapshot.routingMode,
        matcher: snapshot.matcher,
      ),
    );

    final endpoint = snapshot.endpoint!;
    if (endpoint.requiresLocalRelay) {
      await relay.ensureForceUpstreamPort();
    }
    if (snapshot.isRuleBased && snapshot.matcher.isNotEmpty) {
      await relay.ensureRuleBasedPort();
    }
  }

  /// 为 `libmpv` 解析指定视频地址的 `http-proxy` 属性值（返回 `null` 表示直连）。
  static Future<String?> resolveMpvProxyForUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri != null && ProxyUtils.isLoopbackHost(uri.host)) {
      return null;
    }

    final snapshot = readSnapshot();
    if (snapshot.isActive) {
      final endpoint = snapshot.endpoint!;
      final relay = LocalProxyRelayService.instance;
      relay.updateConfig(
        LocalProxyRelayConfig(
          upstream: endpoint,
          routingMode: snapshot.routingMode,
          matcher: snapshot.matcher,
        ),
      );

      if (snapshot.isGlobal) {
        if (!endpoint.requiresLocalRelay) {
          return endpoint.toUpstreamUrl();
        }
        final port = await relay.ensureForceUpstreamPort();
        return 'http://127.0.0.1:$port';
      }

      // 按地址规则转发模式
      if (snapshot.matcher.isEmpty) {
        return null;
      }

      final initialMatched = snapshot.matcher.matchUrl(rawUrl) != null;
      if (initialMatched) {
        // 入口已命中：整条播放链（含跨域 302 / M3U8 分片）强制经由上游代理。
        if (!endpoint.requiresLocalRelay) {
          return endpoint.toUpstreamUrl();
        }
        final port = await relay.ensureForceUpstreamPort();
        return 'http://127.0.0.1:$port';
      }

      // 入口未命中但存在代理规则：经由本地规则分流网关，直连普通请求，
      // 一旦发生 302 跳转或子清单指向规则内域名即自动切入代理。
      final port = await relay.ensureRuleBasedPort();
      return 'http://127.0.0.1:$port';
    }

    if (Platform.isWindows && SystemProxyService.isActive) {
      final scheme = uri?.scheme == 'http' ? 'http' : 'https';
      final proxy = SystemProxyService.proxyFor(scheme);
      if (proxy != null) {
        return 'http://${proxy.$1}:${proxy.$2}';
      }
    }
    return null;
  }

  /// 为各平台 WebView 解析代理配置（返回 `(host, port)` 或 `null` 表示直连）。
  static Future<(String, int)?> resolveWebViewProxy() async {
    final snapshot = readSnapshot();
    if (!snapshot.isActive) return null;

    final endpoint = snapshot.endpoint!;
    final relay = LocalProxyRelayService.instance;
    relay.updateConfig(
      LocalProxyRelayConfig(
        upstream: endpoint,
        routingMode: snapshot.routingMode,
        matcher: snapshot.matcher,
      ),
    );

    if (snapshot.isGlobal) {
      if (!endpoint.requiresLocalRelay) {
        return (endpoint.host, endpoint.port);
      }
      final port = await relay.ensureForceUpstreamPort();
      return ('127.0.0.1', port);
    }

    if (snapshot.matcher.isEmpty) {
      return null;
    }
    final port = await relay.ensureRuleBasedPort();
    return ('127.0.0.1', port);
  }

  /// 将规则列表持久化并立即应用刷新全部网络客户端与本地转发网关。
  static Future<void> saveRules(Iterable<ProxyRule> rules) async {
    final matcher = ProxyRuleMatcher(rules);
    await GStorage.putSetting(SettingsKeys.proxyRules, matcher.serialize());
    await ProxyManager.applyProxyAsync();
  }

  /// 添加单条规则。若 [activateRuleMode] 为 true 且已配置有效代理服务器，
  /// 则自动开启代理并切换为「按地址规则转发」模式。
  ///
  /// 返回 `true` 表示添加/激活成功；返回 `false` 表示规则非法。
  static Future<bool> addRule(
    String rawRule, {
    bool activateRuleMode = false,
  }) async {
    final parsed = ProxyRule.tryParse(rawRule);
    if (parsed == null) return false;

    final existing = readRulesMatcher().rules;
    final next = <ProxyRule>[...existing, parsed];
    await GStorage.putSetting(
      SettingsKeys.proxyRules,
      ProxyRuleMatcher(next).serialize(),
    );

    if (activateRuleMode) {
      final hasServer =
          ProxyUtils.parseProxyEndpoint(
            GStorage.getSetting(SettingsKeys.proxyUrl),
          ) !=
          null;
      await GStorage.putSetting(
        SettingsKeys.proxyRoutingMode,
        ProxyRoutingMode.rules.storageValue,
      );
      if (hasServer) {
        await GStorage.putSetting(SettingsKeys.proxyConfigured, true);
        await GStorage.putSetting(SettingsKeys.proxyEnable, true);
      }
    }

    await ProxyManager.applyProxyAsync();
    return true;
  }

  /// 移除指定规则并刷新代理配置。
  static Future<bool> removeRule(ProxyRule target) async {
    final existing = readRulesMatcher().rules;
    final next = [
      for (final item in existing)
        if (item.normalized != target.normalized) item,
    ];
    if (next.length == existing.length) return false;
    await saveRules(next);
    return true;
  }

  /// 切换转发模式并刷新代理配置。
  static Future<void> setRoutingMode(ProxyRoutingMode mode) async {
    await GStorage.putSetting(SettingsKeys.proxyRoutingMode, mode.storageValue);
    await ProxyManager.applyProxyAsync();
  }

  /// 在已配置有效代理服务器的前提下启用代理并切换至指定转发模式。
  static Future<bool> enableWithMode(ProxyRoutingMode mode) async {
    final hasServer =
        ProxyUtils.parseProxyEndpoint(
          GStorage.getSetting(SettingsKeys.proxyUrl),
        ) !=
        null;
    if (!hasServer) return false;
    await GStorage.putSetting(SettingsKeys.proxyConfigured, true);
    await GStorage.putSetting(SettingsKeys.proxyRoutingMode, mode.storageValue);
    await GStorage.putSetting(SettingsKeys.proxyEnable, true);
    await ProxyManager.applyProxyAsync();
    return true;
  }

  static String _httpClientProxyDirective(ProxyEndpoint endpoint) {
    if (!endpoint.requiresLocalRelay) {
      return 'PROXY ${endpoint.authority}';
    }
    final port = LocalProxyRelayService.instance.forceUpstreamPort;
    if (port != null) {
      return 'PROXY 127.0.0.1:$port';
    }
    // 网关尚未完成异步启动时回退直连并后台拉起，避免抛出异常。
    unawaited(LocalProxyRelayService.instance.ensureForceUpstreamPort());
    return 'DIRECT';
  }
}
