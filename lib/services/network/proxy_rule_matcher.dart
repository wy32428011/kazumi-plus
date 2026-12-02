import 'package:kazumi/services/network/proxy_utils.dart';

/// 代理规则类型，用于界面标签展示与匹配行为区分。
enum ProxyRuleKind {
  /// 域名及所有子域名（如 `example.com` 匹配 `example.com` 和 `cdn.example.com`）。
  domainSuffix('域名'),

  /// 仅精确主机名（如 `=example.com`）。
  exactHost('精确域名'),

  /// 主机与端口组合（如 `198.51.100.10:8080` 或 `example.com:8443`）。
  hostPort('主机:端口'),

  /// 含通配符的主机模式（如 `*.akamaized.net`、`*espn*`）。
  hostWildcard('通配符'),

  /// 含路径的 URL 前缀或通配符（如 `https://cdn.example.com/live/` 或 `example.com/hls/*`）。
  urlPrefix('地址前缀');

  const ProxyRuleKind(this.label);

  final String label;
}

/// 单条规范化后的代理转发规则。
class ProxyRule {
  ProxyRule._({
    required this.raw,
    required this.normalized,
    required this.kind,
    this.schemeFilter,
    this.hostPattern = '',
    this.portFilter,
    this.pathPattern = '',
    this.hostRegex,
    this.pathRegex,
  });

  /// 用户保存的规范化文本。
  final String raw;

  /// 用于去重与比较的小写规范键。
  final String normalized;

  final ProxyRuleKind kind;

  /// 仅 [ProxyRuleKind.urlPrefix] 可能携带的协议限定（`http` 或 `https`）。
  final String? schemeFilter;

  final String hostPattern;
  final int? portFilter;
  final String pathPattern;
  final RegExp? hostRegex;
  final RegExp? pathRegex;

  /// 解析单行用户输入。空行、注释行（以 `#` 或 `//` 开头）或非法规则返回 `null`。
  static ProxyRule? tryParse(String input) {
    var trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('#') || trimmed.startsWith('//')) return null;
    if (trimmed.contains(RegExp(r'\s'))) return null;

    // 精确主机语法：`=example.com`
    if (trimmed.startsWith('=')) {
      final exact = _stripBrackets(trimmed.substring(1).trim().toLowerCase());
      if (exact.isEmpty || exact.contains('/') || exact.contains('*')) {
        return null;
      }
      return ProxyRule._(
        raw: '=$exact',
        normalized: '=$exact',
        kind: ProxyRuleKind.exactHost,
        hostPattern: exact,
      );
    }

    String? schemeFilter;
    var rest = trimmed;
    final schemeIdx = rest.indexOf('://');
    if (schemeIdx > 0) {
      final scheme = rest.substring(0, schemeIdx).toLowerCase();
      if (scheme != 'http' && scheme != 'https') {
        return null;
      }
      schemeFilter = scheme;
      rest = rest.substring(schemeIdx + 3);
    }

    if (rest.isEmpty) return null;

    // 分离权威段（host[:port]）与路径/查询段。
    final slashIdx = rest.indexOf('/');
    final authorityRaw = slashIdx >= 0 ? rest.substring(0, slashIdx) : rest;
    final pathAndQueryRaw = slashIdx >= 0 ? rest.substring(slashIdx) : '';

    // 剥离可能的 userinfo（如用户误粘贴含认证的链接）。
    final atIdx = authorityRaw.lastIndexOf('@');
    final hostPortRaw =
        atIdx >= 0 ? authorityRaw.substring(atIdx + 1) : authorityRaw;
    if (hostPortRaw.isEmpty) return null;

    final parsedAuth = _splitHostAndPort(hostPortRaw);
    if (parsedAuth == null) return null;
    final host = parsedAuth.$1.toLowerCase();
    final port = parsedAuth.$2;
    if (host.isEmpty) return null;

    // 判断是否为 URL 前缀/路径规则（含非根路径或明确路径通配符）。
    final hasMeaningfulPath =
        pathAndQueryRaw.isNotEmpty && pathAndQueryRaw != '/';
    if (hasMeaningfulPath) {
      final pathWithoutFragment = pathAndQueryRaw.split('#').first;
      final normalizedPath = pathWithoutFragment;
      final canonicalHost = _formatHostForDisplay(host);
      final canonicalPort = port != null ? ':$port' : '';
      final canonicalScheme = schemeFilter != null ? '$schemeFilter://' : '';
      final canonicalRaw =
          '$canonicalScheme$canonicalHost$canonicalPort$normalizedPath';
      final hostRegex = host.contains('*') ? _wildcardToRegex(host) : null;
      final pathRegex =
          normalizedPath.contains('*')
              ? _wildcardToRegex(normalizedPath, caseSensitive: false)
              : null;
      return ProxyRule._(
        raw: canonicalRaw,
        normalized: canonicalRaw.toLowerCase(),
        kind: ProxyRuleKind.urlPrefix,
        schemeFilter: schemeFilter,
        hostPattern: host,
        portFilter: port,
        pathPattern: normalizedPath.toLowerCase(),
        hostRegex: hostRegex,
        pathRegex: pathRegex,
      );
    }

    // 处理前导 `.example.com` 写法，等价于 `example.com` 域名后缀。
    final cleanedHost =
        host.startsWith('.') && !host.contains('*') ? host.substring(1) : host;
    if (cleanedHost.isEmpty) return null;

    if (cleanedHost.contains('*')) {
      final canonicalHost = _formatHostForDisplay(cleanedHost);
      final canonicalPort = port != null ? ':$port' : '';
      final canonicalRaw = '$canonicalHost$canonicalPort';
      return ProxyRule._(
        raw: canonicalRaw,
        normalized: canonicalRaw.toLowerCase(),
        kind: ProxyRuleKind.hostWildcard,
        hostPattern: cleanedHost,
        portFilter: port,
        hostRegex: _wildcardToRegex(cleanedHost),
      );
    }

    if (port != null) {
      final canonicalHost = _formatHostForDisplay(cleanedHost);
      final canonicalRaw = '$canonicalHost:$port';
      return ProxyRule._(
        raw: canonicalRaw,
        normalized: canonicalRaw.toLowerCase(),
        kind: ProxyRuleKind.hostPort,
        hostPattern: cleanedHost,
        portFilter: port,
      );
    }

    final canonicalHost = _formatHostForDisplay(cleanedHost);
    return ProxyRule._(
      raw: canonicalHost,
      normalized: canonicalHost.toLowerCase(),
      kind: ProxyRuleKind.domainSuffix,
      hostPattern: cleanedHost,
    );
  }

  /// 检查目标 [uri] 是否命中本规则。
  bool matchesUri(Uri uri) {
    final host = _stripBrackets(uri.host.toLowerCase());
    if (host.isEmpty || ProxyUtils.isLoopbackHost(host)) {
      return false;
    }

    final effectivePort = _effectivePort(uri);

    if (portFilter != null && effectivePort != portFilter) {
      return false;
    }

    switch (kind) {
      case ProxyRuleKind.domainSuffix:
        return host == hostPattern || host.endsWith('.$hostPattern');
      case ProxyRuleKind.exactHost:
        return host == hostPattern;
      case ProxyRuleKind.hostPort:
        return host == hostPattern || host.endsWith('.$hostPattern');
      case ProxyRuleKind.hostWildcard:
        return hostRegex?.hasMatch(host) ?? false;
      case ProxyRuleKind.urlPrefix:
        if (schemeFilter != null &&
            uri.scheme.isNotEmpty &&
            uri.scheme.toLowerCase() != schemeFilter) {
          return false;
        }
        final hostMatched =
            hostRegex != null
                ? hostRegex!.hasMatch(host)
                : (host == hostPattern || host.endsWith('.$hostPattern'));
        if (!hostMatched) return false;
        // CONNECT 隧道阶段只有 host:port，没有路径信息：
        // 为避免带路径规则在 HTTPS CONNECT 握手期被漏放导致无法建连，
        // 若传入无路径的 CONNECT 占位 URI（scheme == 'https' 且 path 为空），
        // 交由域名匹配决定是否通过上游隧道建立连接。
        final targetPathWithQuery = _pathWithQuery(uri).toLowerCase();
        if (targetPathWithQuery.isEmpty) {
          return true;
        }
        if (pathRegex != null) {
          return pathRegex!.hasMatch(targetPathWithQuery);
        }
        return targetPathWithQuery.startsWith(pathPattern);
    }
  }

  /// 检查原始主机与端口（典型用于 HTTPS `CONNECT host:port` 阶段）。
  bool matchesHostPort(String host, int port, {String scheme = 'https'}) {
    final uri = Uri(
      scheme: scheme,
      host: _stripBrackets(host),
      port: port,
    );
    return matchesUri(uri);
  }

  static int _effectivePort(Uri uri) {
    if (uri.hasPort) return uri.port;
    switch (uri.scheme.toLowerCase()) {
      case 'https':
        return 443;
      case 'http':
        return 80;
      default:
        return 0;
    }
  }

  static String _pathWithQuery(Uri uri) {
    if (uri.path.isEmpty && !uri.hasQuery) return '';
    final path = uri.path;
    return uri.hasQuery ? '$path?${uri.query}' : path;
  }

  static (String, int?)? _splitHostAndPort(String raw) {
    if (raw.startsWith('[')) {
      final endBracket = raw.indexOf(']');
      if (endBracket <= 1) return null;
      final ipv6Host = raw.substring(1, endBracket);
      final suffix = raw.substring(endBracket + 1);
      if (suffix.isEmpty) return (ipv6Host, null);
      if (!suffix.startsWith(':')) return null;
      final port = int.tryParse(suffix.substring(1));
      if (port == null || port < 1 || port > 65535) return null;
      return (ipv6Host, port);
    }

    final firstColon = raw.indexOf(':');
    final lastColon = raw.lastIndexOf(':');
    if (firstColon < 0) {
      return (raw, null);
    }
    // 多个冒号且未用 [] 包裹，视为裸 IPv6 地址（不带端口）。
    if (firstColon != lastColon) {
      return (raw, null);
    }
    final host = raw.substring(0, lastColon);
    final portStr = raw.substring(lastColon + 1);
    if (host.isEmpty || portStr.isEmpty) return null;
    final port = int.tryParse(portStr);
    if (port == null || port < 1 || port > 65535) return null;
    return (host, port);
  }

  static String _stripBrackets(String host) {
    if (host.startsWith('[') && host.endsWith(']')) {
      return host.substring(1, host.length - 1);
    }
    return host;
  }

  static String _formatHostForDisplay(String host) {
    if (host.contains(':') && !host.startsWith('[')) {
      return '[$host]';
    }
    return host;
  }

  static RegExp _wildcardToRegex(
    String pattern, {
    bool caseSensitive = false,
  }) {
    final escaped = RegExp.escape(pattern).replaceAll(r'\*', '.*');
    return RegExp('^$escaped\$', caseSensitive: caseSensitive);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ProxyRule && other.normalized == normalized);
  }

  @override
  int get hashCode => normalized.hashCode;

  @override
  String toString() => raw;
}

/// 代理规则集合与匹配器。
class ProxyRuleMatcher {
  ProxyRuleMatcher(Iterable<ProxyRule> rules)
    : rules = List<ProxyRule>.unmodifiable(_deduplicate(rules));

  factory ProxyRuleMatcher.parseText(String rawText) {
    if (rawText.trim().isEmpty) {
      return const ProxyRuleMatcher.empty();
    }
    final parsed = <ProxyRule>[];
    for (final line in rawText.split(RegExp(r'\r?\n'))) {
      final rule = ProxyRule.tryParse(line);
      if (rule != null) {
        parsed.add(rule);
      }
    }
    return ProxyRuleMatcher(parsed);
  }

  const ProxyRuleMatcher.empty() : rules = const [];

  final List<ProxyRule> rules;

  bool get isEmpty => rules.isEmpty;
  bool get isNotEmpty => rules.isNotEmpty;
  int get length => rules.length;

  /// 返回首条命中 [uri] 的规则，未命中返回 `null`。
  ProxyRule? matchUri(Uri uri) {
    if (rules.isEmpty) return null;
    final host = uri.host;
    if (host.isEmpty || ProxyUtils.isLoopbackHost(host)) {
      return null;
    }
    for (final rule in rules) {
      if (rule.matchesUri(uri)) {
        return rule;
      }
    }
    return null;
  }

  /// 返回首条命中原始 URL 字符串的规则，非法或未命中返回 `null`。
  ProxyRule? matchUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return null;
    return matchUri(uri);
  }

  /// 返回首条命中 `host:port`（用于 HTTPS CONNECT）的规则。
  ProxyRule? matchHostPort(String host, int port, {String scheme = 'https'}) {
    if (rules.isEmpty || host.isEmpty || ProxyUtils.isLoopbackHost(host)) {
      return null;
    }
    for (final rule in rules) {
      if (rule.matchesHostPort(host, port, scheme: scheme)) {
        return rule;
      }
    }
    return null;
  }

  /// 序列化回换行分隔的持久化文本。
  String serialize() => rules.map((r) => r.raw).join('\n');

  /// 从视频/站点 URL 提取推荐的域名规则（如 `cdn.example.com` 或含非默认端口的 `host:port`）。
  static String? suggestHostRuleForUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty || ProxyUtils.isLoopbackHost(host)) return null;
    final displayHost =
        host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    final hasNonDefaultPort =
        uri.hasPort &&
        !((scheme == 'http' && uri.port == 80) ||
            (scheme == 'https' && uri.port == 443));
    return hasNonDefaultPort ? '$displayHost:${uri.port}' : displayHost;
  }

  /// 从视频/站点 URL 提取路径前缀规则（如 `https://cdn.example.com/live/`）。
  /// 仅当路径具备有意义的目录或资源段时返回。
  static String? suggestPathPrefixRuleForUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty || ProxyUtils.isLoopbackHost(host)) return null;
    final path = uri.path;
    if (path.isEmpty || path == '/') return null;

    final lastSlash = path.lastIndexOf('/');
    final prefixPath = lastSlash > 0 ? path.substring(0, lastSlash + 1) : path;
    if (prefixPath.isEmpty || prefixPath == '/') return null;

    final hostRule = suggestHostRuleForUrl(rawUrl);
    if (hostRule == null) return null;
    return '$scheme://$hostRule$prefixPath';
  }

  static List<ProxyRule> _deduplicate(Iterable<ProxyRule> input) {
    final seen = <String>{};
    final result = <ProxyRule>[];
    for (final rule in input) {
      if (seen.add(rule.normalized)) {
        result.add(rule);
      }
    }
    return result;
  }
}
