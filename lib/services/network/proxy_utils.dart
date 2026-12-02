import 'dart:convert';

/// 支持的上游代理协议。
enum ProxyProtocol {
  http('http', 'HTTP'),
  https('https', 'HTTPS'),
  socks5('socks5', 'SOCKS5');

  const ProxyProtocol(this.scheme, this.label);

  final String scheme;
  final String label;
}

/// 代理转发模式。
enum ProxyRoutingMode {
  /// 全局代理：所有非本地回环请求均经由代理服务器转发。
  global('global', '全局代理', '所有网络请求与视频流均经由代理服务器转发'),

  /// 按地址规则转发：仅命中的域名/地址经由代理转发和接收，其余直连。
  rules('rules', '按地址规则转发', '仅命中的视频/网站地址经由代理转发，其余保持直连');

  const ProxyRoutingMode(this.storageValue, this.label, this.description);

  final String storageValue;
  final String label;
  final String description;

  static ProxyRoutingMode parse(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    for (final mode in values) {
      if (mode.storageValue == normalized) {
        return mode;
      }
    }
    return ProxyRoutingMode.global;
  }
}

/// 解析后的上游代理服务器端点。
class ProxyEndpoint {
  const ProxyEndpoint({
    required this.protocol,
    required this.host,
    required this.port,
    this.username,
    this.password,
  });

  final ProxyProtocol protocol;
  final String host;
  final int port;
  final String? username;
  final String? password;

  bool get isSocks5 => protocol == ProxyProtocol.socks5;
  bool get isHttps => protocol == ProxyProtocol.https;
  bool get isPlainHttp => protocol == ProxyProtocol.http && !hasCredentials;
  bool get hasCredentials =>
      (username != null && username!.isNotEmpty) ||
      (password != null && password!.isNotEmpty);

  /// Dart 原生 `HttpClient.findProxy` 仅支持无认证的普通 HTTP 代理；
  /// SOCKS5、HTTPS 代理或带用户名密码认证的代理需通过本地转发网关桥接。
  bool get requiresLocalRelay => !isPlainHttp;

  String get formattedHost =>
      host.contains(':') && !host.startsWith('[') ? '[$host]' : host;

  String get authority => '$formattedHost:$port';

  /// 返回用于日志和界面展示的脱敏地址（不含明文密码）。
  String toDisplayUrl() {
    final authPrefix = (username != null && username!.isNotEmpty)
        ? '${Uri.encodeComponent(username!)}@'
        : '';
    return '${protocol.scheme}://$authPrefix$authority';
  }

  /// 返回包含协议与认证信息的完整上游地址。
  String toUpstreamUrl() {
    String authPrefix = '';
    if (hasCredentials) {
      final user = Uri.encodeComponent(username ?? '');
      final pass = Uri.encodeComponent(password ?? '');
      authPrefix = '$user:$pass@';
    }
    return '${protocol.scheme}://$authPrefix$authority';
  }

  /// HTTP `Proxy-Authorization` Basic 认证头值（无凭据时返回 null）。
  String? get basicProxyAuthHeader {
    if (!hasCredentials) return null;
    final token = base64Encode(utf8.encode('${username ?? ''}:${password ?? ''}'));
    return 'Basic $token';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ProxyEndpoint &&
            other.protocol == protocol &&
            other.host == host &&
            other.port == port &&
            other.username == username &&
            other.password == password);
  }

  @override
  int get hashCode => Object.hash(protocol, host, port, username, password);

  @override
  String toString() => toDisplayUrl();
}

/// 代理相关的工具函数。
class ProxyUtils {
  ProxyUtils._();

  /// 解析代理 URL 为结构化 [ProxyEndpoint]。
  ///
  /// 支持的格式:
  /// - `http://127.0.0.1:7890` / `127.0.0.1:7890`
  /// - `https://proxy.example.com:8443`
  /// - `socks5://127.0.0.1:1080` / `socks5h://127.0.0.1:1080`
  /// - `http://user:pass@127.0.0.1:7890`
  /// - `socks5://user:pass@[::1]:1080`
  static ProxyEndpoint? parseProxyEndpoint(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains(RegExp(r'\s'))) return null;

    var normalized = trimmed;
    if (!normalized.contains('://')) {
      normalized = 'http://$normalized';
    }

    final uri = Uri.tryParse(normalized);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    final ProxyProtocol protocol;
    switch (scheme) {
      case 'http':
        protocol = ProxyProtocol.http;
      case 'https':
        protocol = ProxyProtocol.https;
      case 'socks5':
      case 'socks5h':
      case 'socks':
        protocol = ProxyProtocol.socks5;
      default:
        return null;
    }

    // 禁止路径、查询参数或片段，避免误把普通网页 URL 当作代理服务器地址。
    if ((uri.path.isNotEmpty && uri.path != '/') ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }

    if (!uri.hasPort) return null;
    final port = uri.port;
    if (port < 1 || port > 65535) return null;

    var host = uri.host.trim();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.isEmpty) return null;

    String? username;
    String? password;
    if (uri.userInfo.isNotEmpty) {
      final colonIdx = uri.userInfo.indexOf(':');
      if (colonIdx >= 0) {
        username = Uri.decodeComponent(uri.userInfo.substring(0, colonIdx));
        password = Uri.decodeComponent(uri.userInfo.substring(colonIdx + 1));
      } else {
        username = Uri.decodeComponent(uri.userInfo);
        password = '';
      }
    }

    return ProxyEndpoint(
      protocol: protocol,
      host: host,
      port: port,
      username: username,
      password: password,
    );
  }

  /// 解析代理 URL，返回 (主机, 端口)。保留向后兼容签名。
  static (String, int)? parseProxyUrl(String url) {
    final endpoint = parseProxyEndpoint(url);
    if (endpoint == null) return null;
    return (endpoint.host, endpoint.port);
  }

  /// 获取格式化的代理 URL（用于 mpv 等直接消费方）。
  ///
  /// 注意：当代理为 SOCKS5、HTTPS 或含认证信息时，仍返回规范化 URL；
  /// 实际播放时应由 `ProxyRoutingService` 自动桥接为本地 HTTP 转发代理。
  static String? getFormattedProxyUrl(String url) {
    final endpoint = parseProxyEndpoint(url);
    if (endpoint == null) return null;
    return endpoint.toUpstreamUrl();
  }

  /// 验证代理 URL 是否有效。
  static bool isValidProxyUrl(String url) {
    return parseProxyEndpoint(url) != null;
  }

  /// 判断主机是否为本机回环地址（回环地址永远直连，防止本地代理自环）。
  static bool isLoopbackHost(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty) return false;
    final unwrapped =
        lower.startsWith('[') && lower.endsWith(']')
            ? lower.substring(1, lower.length - 1)
            : lower;
    if (unwrapped == 'localhost' ||
        unwrapped == '::1' ||
        unwrapped == '0:0:0:0:0:0:0:1') {
      return true;
    }
    return unwrapped.startsWith('127.');
  }
}
