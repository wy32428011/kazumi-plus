import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/network/proxy_rule_matcher.dart';
import 'package:kazumi/services/network/proxy_utils.dart';

/// 本地代理转发网关配置快照。
class LocalProxyRelayConfig {
  const LocalProxyRelayConfig({
    this.upstream,
    this.routingMode = ProxyRoutingMode.global,
    this.matcher = const ProxyRuleMatcher.empty(),
  });

  final ProxyEndpoint? upstream;
  final ProxyRoutingMode routingMode;
  final ProxyRuleMatcher matcher;
}

/// 轻量级本机 HTTP/HTTPS 正向代理转发网关（监听 `127.0.0.1` 随机端口）。
///
/// 职责：
/// 1. 桥接上游 **SOCKS5**（含无认证与 RFC 1929 用户名密码认证，域名远程解析防 DNS 污染）、
///    **HTTPS 代理** 与 **带 Basic 认证的 HTTP 代理**，使 Dart `HttpClient`、`libmpv` 与
///    各平台 WebView 均可通过标准本地 HTTP 代理无缝转发与接收视频流；
/// 2. 在「按地址规则转发」模式下，为不具备逐请求规则回调的客户端（如 `libmpv`、WebView）
///    提供按 URL / `CONNECT host:port` 实时分流能力（命中走上游代理，未命中直连）。
class LocalProxyRelayService {
  LocalProxyRelayService({
    this.connectTimeout = const Duration(seconds: 15),
    this.headerReadTimeout = const Duration(seconds: 15),
  });

  static final LocalProxyRelayService instance = LocalProxyRelayService();

  final Duration connectTimeout;
  final Duration headerReadTimeout;

  LocalProxyRelayConfig _config = const LocalProxyRelayConfig();

  ServerSocket? _forceServer;
  Future<int>? _startingForce;

  ServerSocket? _ruleServer;
  Future<int>? _startingRule;

  LocalProxyRelayConfig get config => _config;

  int? get forceUpstreamPort => _forceServer?.port;
  int? get ruleBasedPort => _ruleServer?.port;

  String? get forceUpstreamProxyUrl {
    final port = forceUpstreamPort;
    return port == null ? null : 'http://127.0.0.1:$port';
  }

  String? get ruleBasedProxyUrl {
    final port = ruleBasedPort;
    return port == null ? null : 'http://127.0.0.1:$port';
  }

  /// 原地热更新上游代理与分流规则，已绑定的本地监听端口保持稳定，
  /// 使正在运行的 WebView/网络客户端无需重建即可生效。
  void updateConfig(LocalProxyRelayConfig config) {
    _config = config;
  }

  /// 确保「强制经上游代理转发」的本地网关已启动并返回监听端口。
  Future<int> ensureForceUpstreamPort() async {
    final existing = _forceServer;
    if (existing != null) return existing.port;
    return _startingForce ??= _bindServer(forceUpstream: true);
  }

  /// 确保「按规则动态分流」的本地网关已启动并返回监听端口。
  Future<int> ensureRuleBasedPort() async {
    final existing = _ruleServer;
    if (existing != null) return existing.port;
    return _startingRule ??= _bindServer(forceUpstream: false);
  }

  Future<int> _bindServer({required bool forceUpstream}) async {
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen(
        (socket) {
          unawaited(_handleClient(socket, forceUpstream: forceUpstream));
        },
        onError: (Object error, StackTrace _) {
          KazumiLogger().w('ProxyRelay: server error', error: error);
        },
      );
      if (forceUpstream) {
        _forceServer = server;
      } else {
        _ruleServer = server;
      }
      return server.port;
    } finally {
      if (forceUpstream) {
        _startingForce = null;
      } else {
        _startingRule = null;
      }
    }
  }

  /// 停止所有本地监听端口。
  Future<void> stop() async {
    final force = _forceServer;
    final rule = _ruleServer;
    _forceServer = null;
    _ruleServer = null;
    if (force != null) {
      try {
        await force.close();
      } catch (_) {}
    }
    if (rule != null) {
      try {
        await rule.close();
      } catch (_) {}
    }
  }

  Future<void> _handleClient(
    Socket clientSocket, {
    required bool forceUpstream,
  }) async {
    _configureTcpSocket(clientSocket);
    final client = _BufferedSocket(clientSocket);
    try {
      final headerBytes = await client
          .readUntilHeaderEnd(maxBytes: 64 * 1024)
          .timeout(headerReadTimeout);
      if (headerBytes == null) {
        await client.close();
        return;
      }

      final request = _ParsedHttpRequest.parse(headerBytes);
      if (request == null) {
        await _sendSimpleResponse(clientSocket, 400, 'Bad Request');
        await client.close();
        return;
      }

      if (request.method == 'CONNECT') {
        await _handleConnect(
          client: client,
          request: request,
          forceUpstream: forceUpstream,
        );
      } else {
        await _handleHttpForward(
          client: client,
          request: request,
          forceUpstream: forceUpstream,
        );
      }
    } catch (_) {
      await _tryWriteBadGateway(clientSocket);
      await client.close();
    }
  }

  bool _shouldUseUpstream({
    required bool forceUpstream,
    required Uri targetUri,
    required bool isConnect,
  }) {
    if (ProxyUtils.isLoopbackHost(targetUri.host)) {
      return false;
    }
    final cfg = _config;
    if (cfg.upstream == null) return false;
    if (forceUpstream) return true;
    if (cfg.routingMode == ProxyRoutingMode.global) return true;
    if (isConnect) {
      final port = targetUri.hasPort ? targetUri.port : 443;
      return cfg.matcher.matchHostPort(targetUri.host, port) != null;
    }
    return cfg.matcher.matchUri(targetUri) != null;
  }

  Future<void> _handleConnect({
    required _BufferedSocket client,
    required _ParsedHttpRequest request,
    required bool forceUpstream,
  }) async {
    final target = _parseConnectAuthority(request.target);
    if (target == null) {
      await _sendSimpleResponse(client.socket, 400, 'Bad Request');
      await client.close();
      return;
    }
    final (targetHost, targetPort) = target;
    final targetUri = Uri(scheme: 'https', host: targetHost, port: targetPort);

    final cfg = _config;
    final useUpstream = _shouldUseUpstream(
      forceUpstream: forceUpstream,
      targetUri: targetUri,
      isConnect: true,
    );

    if (forceUpstream &&
        cfg.upstream == null &&
        !ProxyUtils.isLoopbackHost(targetHost)) {
      await _sendSimpleResponse(client.socket, 502, 'Proxy Not Configured');
      await client.close();
      return;
    }

    _BufferedSocket? upstream;
    try {
      if (useUpstream && cfg.upstream != null) {
        upstream = await _openTunnelViaUpstream(
          cfg.upstream!,
          targetHost: targetHost,
          targetPort: targetPort,
        );
      } else {
        final raw = await Socket.connect(
          targetHost,
          targetPort,
          timeout: connectTimeout,
        );
        _configureTcpSocket(raw);
        upstream = _BufferedSocket(raw);
      }
    } catch (_) {
      await _sendSimpleResponse(client.socket, 502, 'Bad Gateway');
      await client.close();
      return;
    }

    client.socket.add(
      latin1.encode('HTTP/1.1 200 Connection Established\r\n\r\n'),
    );
    await _bridgeBidirectional(client, upstream);
  }

  Future<void> _handleHttpForward({
    required _BufferedSocket client,
    required _ParsedHttpRequest request,
    required bool forceUpstream,
  }) async {
    final targetUri = _resolveHttpTargetUri(request);
    if (targetUri == null || targetUri.host.isEmpty) {
      await _sendSimpleResponse(client.socket, 400, 'Bad Request');
      await client.close();
      return;
    }
    final targetPort =
        targetUri.hasPort
            ? targetUri.port
            : (targetUri.scheme == 'https' ? 443 : 80);

    final cfg = _config;
    final useUpstream = _shouldUseUpstream(
      forceUpstream: forceUpstream,
      targetUri: targetUri,
      isConnect: false,
    );

    if (forceUpstream &&
        cfg.upstream == null &&
        !ProxyUtils.isLoopbackHost(targetUri.host)) {
      await _sendSimpleResponse(client.socket, 502, 'Proxy Not Configured');
      await client.close();
      return;
    }

    _BufferedSocket? upstream;
    try {
      if (useUpstream && cfg.upstream != null) {
        final proxy = cfg.upstream!;
        if (proxy.isSocks5) {
          upstream = await _openSocks5Connection(
            proxy,
            targetHost: targetUri.host,
            targetPort: targetPort,
          );
          final rewritten = _buildOriginFormHeaders(request, targetUri);
          upstream.socket.add(rewritten);
        } else {
          final raw = await _connectToHttpProxy(proxy);
          upstream = _BufferedSocket(raw);
          final forwarded = _buildProxyFormHeaders(
            request,
            targetUri,
            proxyAuthHeader: proxy.basicProxyAuthHeader,
          );
          upstream.socket.add(forwarded);
        }
      } else {
        final raw = await Socket.connect(
          targetUri.host,
          targetPort,
          timeout: connectTimeout,
        );
        _configureTcpSocket(raw);
        upstream = _BufferedSocket(raw);
        final rewritten = _buildOriginFormHeaders(request, targetUri);
        upstream.socket.add(rewritten);
      }
    } catch (_) {
      await _sendSimpleResponse(client.socket, 502, 'Bad Gateway');
      await client.close();
      return;
    }

    await _bridgeBidirectional(client, upstream);
  }

  Future<_BufferedSocket> _openTunnelViaUpstream(
    ProxyEndpoint proxy, {
    required String targetHost,
    required int targetPort,
  }) async {
    if (proxy.isSocks5) {
      return _openSocks5Connection(
        proxy,
        targetHost: targetHost,
        targetPort: targetPort,
      );
    }

    final raw = await _connectToHttpProxy(proxy);
    final upstream = _BufferedSocket(raw);
    try {
      final hostAuthority = _formatAuthority(targetHost, targetPort);
      final sb =
          StringBuffer()
            ..write('CONNECT $hostAuthority HTTP/1.1\r\n')
            ..write('Host: $hostAuthority\r\n');
      final auth = proxy.basicProxyAuthHeader;
      if (auth != null) {
        sb.write('Proxy-Authorization: $auth\r\n');
      }
      sb.write('Proxy-Connection: keep-alive\r\n\r\n');
      raw.add(latin1.encode(sb.toString()));

      final respHeaders = await upstream
          .readUntilHeaderEnd(maxBytes: 32 * 1024)
          .timeout(headerReadTimeout);
      if (respHeaders == null) {
        throw const SocketException('Upstream proxy closed during CONNECT');
      }
      final statusLine =
          latin1.decode(respHeaders, allowInvalid: true).split('\r\n').first;
      final parts = statusLine.split(' ');
      final statusCode = parts.length >= 2 ? int.tryParse(parts[1]) : null;
      if (statusCode == null || statusCode < 200 || statusCode >= 300) {
        throw HttpException('Upstream proxy rejected CONNECT: $statusLine');
      }
      return upstream;
    } catch (_) {
      await upstream.close();
      rethrow;
    }
  }

  Future<Socket> _connectToHttpProxy(ProxyEndpoint proxy) async {
    if (proxy.isHttps) {
      final socket = await SecureSocket.connect(
        proxy.host,
        proxy.port,
        timeout: connectTimeout,
        onBadCertificate: (_) => true,
      );
      _configureTcpSocket(socket);
      return socket;
    }
    final socket = await Socket.connect(
      proxy.host,
      proxy.port,
      timeout: connectTimeout,
    );
    _configureTcpSocket(socket);
    return socket;
  }

  /// 执行标准 RFC 1928 SOCKS5 握手与 CONNECT（支持无认证与 RFC 1929 用户名密码认证）。
  Future<_BufferedSocket> _openSocks5Connection(
    ProxyEndpoint proxy, {
    required String targetHost,
    required int targetPort,
  }) async {
    final raw = await Socket.connect(
      proxy.host,
      proxy.port,
      timeout: connectTimeout,
    );
    _configureTcpSocket(raw);
    final upstream = _BufferedSocket(raw);
    try {
      // 1. 协商认证方式
      if (proxy.hasCredentials) {
        raw.add(Uint8List.fromList([0x05, 0x02, 0x00, 0x02]));
      } else {
        raw.add(Uint8List.fromList([0x05, 0x01, 0x00]));
      }

      final methodReply = await upstream
          .readExact(2)
          .timeout(headerReadTimeout);
      if (methodReply == null ||
          methodReply[0] != 0x05 ||
          methodReply[1] == 0xFF) {
        throw const SocketException('SOCKS5 handshake rejected');
      }

      final chosenMethod = methodReply[1];
      if (chosenMethod == 0x02) {
        final userBytes = utf8.encode(proxy.username ?? '');
        final passBytes = utf8.encode(proxy.password ?? '');
        if (userBytes.length > 255 || passBytes.length > 255) {
          throw const FormatException('SOCKS5 credentials exceed 255 bytes');
        }
        final authPacket =
            BytesBuilder(copy: false)
              ..addByte(0x01)
              ..addByte(userBytes.length)
              ..add(userBytes)
              ..addByte(passBytes.length)
              ..add(passBytes);
        raw.add(authPacket.takeBytes());

        final authReply = await upstream
            .readExact(2)
            .timeout(headerReadTimeout);
        if (authReply == null || authReply[1] != 0x00) {
          throw const SocketException('SOCKS5 authentication failed');
        }
      } else if (chosenMethod != 0x00) {
        throw SocketException('Unsupported SOCKS5 auth method: $chosenMethod');
      }

      // 2. 发送 CONNECT 命令（域名统一采用 ATYP=0x03 远程解析，防 DNS 污染）
      final reqBuilder =
          BytesBuilder(copy: false)
            ..addByte(0x05)
            ..addByte(0x01) // CONNECT
            ..addByte(0x00); // RSV

      final unwrappedHost =
          targetHost.startsWith('[') && targetHost.endsWith(']')
              ? targetHost.substring(1, targetHost.length - 1)
              : targetHost;
      final ip = InternetAddress.tryParse(unwrappedHost);
      if (ip != null && ip.type == InternetAddressType.IPv4) {
        reqBuilder
          ..addByte(0x01)
          ..add(ip.rawAddress);
      } else if (ip != null && ip.type == InternetAddressType.IPv6) {
        reqBuilder
          ..addByte(0x04)
          ..add(ip.rawAddress);
      } else {
        final domainBytes = utf8.encode(unwrappedHost);
        if (domainBytes.isEmpty || domainBytes.length > 255) {
          throw const FormatException('Invalid SOCKS5 target host');
        }
        reqBuilder
          ..addByte(0x03)
          ..addByte(domainBytes.length)
          ..add(domainBytes);
      }
      reqBuilder
        ..addByte((targetPort >> 8) & 0xFF)
        ..addByte(targetPort & 0xFF);

      raw.add(reqBuilder.takeBytes());

      // 3. 解析 CONNECT 响应
      final head = await upstream.readExact(4).timeout(headerReadTimeout);
      if (head == null || head[0] != 0x05 || head[1] != 0x00) {
        throw SocketException(
          'SOCKS5 CONNECT failed (rep=${head != null ? head[1] : -1})',
        );
      }
      final atyp = head[3];
      int remainingAddrBytes;
      if (atyp == 0x01) {
        remainingAddrBytes = 4 + 2;
      } else if (atyp == 0x04) {
        remainingAddrBytes = 16 + 2;
      } else if (atyp == 0x03) {
        final lenBuf = await upstream.readExact(1).timeout(headerReadTimeout);
        if (lenBuf == null) {
          throw const SocketException('SOCKS5 truncated domain reply');
        }
        remainingAddrBytes = lenBuf[0] + 2;
      } else {
        throw SocketException('Unsupported SOCKS5 reply ATYP: $atyp');
      }
      final tail = await upstream
          .readExact(remainingAddrBytes)
          .timeout(headerReadTimeout);
      if (tail == null) {
        throw const SocketException('SOCKS5 truncated reply');
      }

      return upstream;
    } catch (_) {
      await upstream.close();
      rethrow;
    }
  }

  Future<void> _bridgeBidirectional(
    _BufferedSocket a,
    _BufferedSocket b,
  ) async {
    Future<void> pump(_BufferedSocket src, _BufferedSocket dst) async {
      try {
        await dst.socket.addStream(src.takeRemainderStream());
      } catch (_) {
        // 任一端主动断开（例如播放器 seek 或换线）属于正常流生命周期事件。
      } finally {
        try {
          await dst.socket.close();
        } catch (_) {}
      }
    }

    try {
      await Future.wait([pump(a, b), pump(b, a)]);
    } finally {
      await a.close();
      await b.close();
    }
  }

  static void _configureTcpSocket(Socket socket) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
  }

  static (String, int)? _parseConnectAuthority(String authority) {
    final trimmed = authority.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('[')) {
      final endBracket = trimmed.indexOf(']');
      if (endBracket <= 1) return null;
      final host = trimmed.substring(1, endBracket);
      final rest = trimmed.substring(endBracket + 1);
      if (!rest.startsWith(':')) return null;
      final port = int.tryParse(rest.substring(1));
      if (port == null || port < 1 || port > 65535) return null;
      return (host, port);
    }
    final colonIdx = trimmed.lastIndexOf(':');
    if (colonIdx <= 0) return null;
    final host = trimmed.substring(0, colonIdx);
    final port = int.tryParse(trimmed.substring(colonIdx + 1));
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return (host, port);
  }

  static Uri? _resolveHttpTargetUri(_ParsedHttpRequest request) {
    final rawTarget = request.target.trim();
    if (rawTarget.startsWith('http://') || rawTarget.startsWith('https://')) {
      return Uri.tryParse(rawTarget);
    }
    final hostHeader = request.headerValue('host');
    if (hostHeader == null || hostHeader.trim().isEmpty) return null;
    final path = rawTarget.startsWith('/') ? rawTarget : '/$rawTarget';
    return Uri.tryParse('http://${hostHeader.trim()}$path');
  }

  static Uint8List _buildOriginFormHeaders(
    _ParsedHttpRequest request,
    Uri targetUri,
  ) {
    final path = targetUri.path.isEmpty ? '/' : targetUri.path;
    final pathAndQuery =
        targetUri.hasQuery ? '$path?${targetUri.query}' : path;

    final sb =
        StringBuffer()
          ..write('${request.method} $pathAndQuery ${request.version}\r\n');

    var hasHost = false;
    for (final (name, value) in request.headers) {
      final lower = name.toLowerCase();
      if (lower == 'proxy-connection' ||
          lower == 'proxy-authorization' ||
          lower == 'connection') {
        continue;
      }
      if (lower == 'host') {
        hasHost = true;
      }
      sb.write('$name: $value\r\n');
    }
    if (!hasHost) {
      final defaultPort = targetUri.scheme == 'https' ? 443 : 80;
      final hostLine =
          targetUri.hasPort && targetUri.port != defaultPort
              ? _formatAuthority(targetUri.host, targetUri.port)
              : (targetUri.host.contains(':')
                  ? '[${targetUri.host}]'
                  : targetUri.host);
      sb.write('Host: $hostLine\r\n');
    }
    sb.write('Connection: close\r\n\r\n');
    return Uint8List.fromList(latin1.encode(sb.toString()));
  }

  static Uint8List _buildProxyFormHeaders(
    _ParsedHttpRequest request,
    Uri targetUri, {
    String? proxyAuthHeader,
  }) {
    final sb =
        StringBuffer()
          ..write('${request.method} $targetUri ${request.version}\r\n');

    var hasHost = false;
    for (final (name, value) in request.headers) {
      final lower = name.toLowerCase();
      if (lower == 'proxy-connection' ||
          lower == 'proxy-authorization' ||
          lower == 'connection') {
        continue;
      }
      if (lower == 'host') {
        hasHost = true;
      }
      sb.write('$name: $value\r\n');
    }
    if (!hasHost) {
      final defaultPort = targetUri.scheme == 'https' ? 443 : 80;
      final hostLine =
          targetUri.hasPort && targetUri.port != defaultPort
              ? _formatAuthority(targetUri.host, targetUri.port)
              : (targetUri.host.contains(':')
                  ? '[${targetUri.host}]'
                  : targetUri.host);
      sb.write('Host: $hostLine\r\n');
    }
    if (proxyAuthHeader != null) {
      sb.write('Proxy-Authorization: $proxyAuthHeader\r\n');
    }
    sb.write('Proxy-Connection: close\r\nConnection: close\r\n\r\n');
    return Uint8List.fromList(latin1.encode(sb.toString()));
  }

  static String _formatAuthority(String host, int port) {
    final formattedHost =
        host.contains(':') && !host.startsWith('[') ? '[$host]' : host;
    return '$formattedHost:$port';
  }

  static Future<void> _sendSimpleResponse(
    Socket socket,
    int code,
    String reason,
  ) async {
    try {
      socket.add(
        latin1.encode(
          'HTTP/1.1 $code $reason\r\nContent-Length: 0\r\nConnection: close\r\n\r\n',
        ),
      );
      await socket.flush();
    } catch (_) {}
  }

  static Future<void> _tryWriteBadGateway(Socket socket) async {
    try {
      socket.add(
        latin1.encode(
          'HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n',
        ),
      );
    } catch (_) {}
  }
}

class _ParsedHttpRequest {
  const _ParsedHttpRequest({
    required this.method,
    required this.target,
    required this.version,
    required this.headers,
  });

  final String method;
  final String target;
  final String version;
  final List<(String, String)> headers;

  String? headerValue(String lowerName) {
    for (final (name, value) in headers) {
      if (name.toLowerCase() == lowerName) {
        return value;
      }
    }
    return null;
  }

  static _ParsedHttpRequest? parse(Uint8List headerBytes) {
    final text = latin1.decode(headerBytes, allowInvalid: true);
    final lines = text.split('\r\n');
    if (lines.isEmpty) return null;
    final requestLine = lines.first.trim();
    final parts = requestLine.split(RegExp(r'\s+'));
    if (parts.length < 3) return null;

    final method = parts[0].toUpperCase();
    final target = parts[1];
    final version = parts[2];

    final headers = <(String, String)>[];
    for (var i = 1; i < lines.length; i++) {
      final line = lines[i];
      if (line.isEmpty) continue;
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0) continue;
      headers.add((
        line.substring(0, colonIdx).trim(),
        line.substring(colonIdx + 1).trim(),
      ));
    }

    return _ParsedHttpRequest(
      method: method,
      target: target,
      version: version,
      headers: headers,
    );
  }
}

/// 单订阅安全缓冲读取器：对同一 `Socket` 仅建立一次订阅，
/// 支持协议握手阶段按定界符/精确字节数读取，随后无缝保留首包余量并带背压转发剩余流。
class _BufferedSocket {
  _BufferedSocket(this.socket) {
    _sub = socket.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: true,
    );
  }

  final Socket socket;
  late final StreamSubscription<Uint8List> _sub;

  final List<int> _buffer = <int>[];
  bool _done = false;
  Object? _error;
  bool _closed = false;

  Completer<void>? _waiter;
  StreamController<List<int>>? _remainderController;

  void _onData(Uint8List data) {
    if (_remainderController != null) {
      if (!_remainderController!.isClosed) {
        _remainderController!.add(data);
      }
      return;
    }
    _buffer.addAll(data);
    _wakeWaiter();
  }

  void _onError(Object error, StackTrace stackTrace) {
    _error = error;
    _done = true;
    if (_remainderController != null) {
      if (!_remainderController!.isClosed) {
        _remainderController!.addError(error, stackTrace);
        unawaited(_remainderController!.close());
      }
      return;
    }
    _wakeWaiter();
  }

  void _onDone() {
    _done = true;
    if (_remainderController != null) {
      if (!_remainderController!.isClosed) {
        unawaited(_remainderController!.close());
      }
      return;
    }
    _wakeWaiter();
  }

  void _wakeWaiter() {
    final waiter = _waiter;
    if (waiter != null && !waiter.isCompleted) {
      _waiter = null;
      waiter.complete();
    }
  }

  Future<void> _waitForMore() {
    if (_done) return Future<void>.value();
    final waiter = _waiter ??= Completer<void>();
    return waiter.future;
  }

  /// 读取 HTTP 头部直到 `\r\n\r\n`（不含末尾分隔符），剩余字节保留供后续转发。
  Future<Uint8List?> readUntilHeaderEnd({required int maxBytes}) async {
    while (true) {
      final idx = _indexOfCrlfCrlf(_buffer);
      if (idx >= 0) {
        final header = Uint8List.fromList(_buffer.sublist(0, idx));
        _buffer.removeRange(0, idx + 4);
        return header;
      }
      if (_buffer.length > maxBytes) {
        throw const FormatException('HTTP header exceeds max size');
      }
      if (_error != null) throw _error!;
      if (_done) return null;
      await _waitForMore();
    }
  }

  /// 精确读取 [count] 字节（用于 SOCKS5 二进制握手协议）。
  Future<Uint8List?> readExact(int count) async {
    while (_buffer.length < count) {
      if (_error != null) throw _error!;
      if (_done) return null;
      await _waitForMore();
    }
    final result = Uint8List.fromList(_buffer.sublist(0, count));
    _buffer.removeRange(0, count);
    return result;
  }

  /// 将剩余缓冲字节与后续实时数据拼接为支持背压的 `Stream<List<int>>`。
  Stream<List<int>> takeRemainderStream() {
    final controller = StreamController<List<int>>(
      onPause: () {
        if (!_done) _sub.pause();
      },
      onResume: () {
        if (!_done) _sub.resume();
      },
      onCancel: () {
        unawaited(_sub.cancel());
      },
    );
    _remainderController = controller;

    if (_buffer.isNotEmpty) {
      controller.add(Uint8List.fromList(_buffer));
      _buffer.clear();
    }
    if (_error != null) {
      controller.addError(_error!);
      unawaited(controller.close());
    } else if (_done) {
      unawaited(controller.close());
    }
    return controller.stream;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _sub.cancel();
    } catch (_) {}
    try {
      socket.destroy();
    } catch (_) {}
    final controller = _remainderController;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }

  static int _indexOfCrlfCrlf(List<int> buf) {
    for (var i = 0; i <= buf.length - 4; i++) {
      if (buf[i] == 13 &&
          buf[i + 1] == 10 &&
          buf[i + 2] == 13 &&
          buf[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }
}
