import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/network/local_proxy_relay_service.dart';
import 'package:kazumi/services/network/proxy_rule_matcher.dart';
import 'package:kazumi/services/network/proxy_utils.dart';
import 'package:kazumi/services/player/hls_proxy_service.dart';

void main() {
  group('LocalProxyRelayService 端到端转发测试', () {
    late HttpServer originServer;
    late int originPort;
    final List<String> originPaths = [];

    setUp(() async {
      originPaths.clear();
      originServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      originPort = originServer.port;
      originServer.listen((HttpRequest req) async {
        originPaths.add(req.uri.toString());
        if (req.uri.path == '/vod/playlist.m3u8') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.set('content-type', 'application/vnd.apple.mpegurl')
            ..write(
              '#EXTM3U\n'
              '#EXT-X-VERSION:3\n'
              '#EXT-X-TARGETDURATION:6\n'
              '#EXTINF:6.0,\n'
              'seg0.ts\n'
              '#EXT-X-ENDLIST\n',
            );
          await req.response.close();
          return;
        }
        if (req.uri.path == '/vod/seg0.ts') {
          req.response
            ..statusCode = HttpStatus.ok
            ..add(utf8.encode('TS_SEGMENT_PAYLOAD_OK'));
          await req.response.close();
          return;
        }
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.set('x-origin-path', req.uri.path)
          ..write('ORIGIN:${req.uri.path}:${req.headers.value('x-custom') ?? ''}');
        await req.response.close();
      });
    });

    tearDown(() async {
      await originServer.close(force: true);
    });

    test('支持通过带 Basic 认证的上游 HTTP 代理转发和接收请求', () async {
      final expectedAuth =
          'Basic ${base64Encode(utf8.encode('demoUser:demoPass'))}';
      var upstreamHits = 0;
      String? capturedAuth;

      final mockHttpProxy = await _MockHttpProxyServer.start(
        requiredAuthHeader: expectedAuth,
        redirectTargetHost: '127.0.0.1',
        redirectTargetPort: originPort,
        onRequest: (auth) {
          upstreamHits++;
          capturedAuth = auth;
        },
      );
      final relay = LocalProxyRelayService();

      try {
        relay.updateConfig(
          LocalProxyRelayConfig(
            upstream: ProxyEndpoint(
              protocol: ProxyProtocol.http,
              host: '127.0.0.1',
              port: mockHttpProxy.port,
              username: 'demoUser',
              password: 'demoPass',
            ),
            routingMode: ProxyRoutingMode.global,
          ),
        );
        final relayPort = await relay.ensureForceUpstreamPort();

        final client = HttpClient()
          ..findProxy = (_) => 'PROXY 127.0.0.1:$relayPort';
        try {
          final req = await client.getUrl(
            Uri.parse('http://video.foreign.test:$originPort/live/ch1'),
          );
          req.headers.set('x-custom', 'kazumi-plus');
          final resp = await req.close();
          final body = await utf8.decoder.bind(resp).join();

          expect(resp.statusCode, HttpStatus.ok);
          expect(body, 'ORIGIN:/live/ch1:kazumi-plus');
          expect(upstreamHits, 1);
          expect(capturedAuth, expectedAuth);
        } finally {
          client.close(force: true);
        }
      } finally {
        await relay.stop();
        await mockHttpProxy.close();
      }
    });

    test('支持通过带用户名密码认证的上游 SOCKS5 代理转发 HTTP 请求与 CONNECT 隧道', () async {
      final mockSocks5 = await _MockSocks5Server.start(
        expectedUsername: 'socksUser',
        expectedPassword: 'socksSecret',
        overrideConnectHost: '127.0.0.1',
        overrideConnectPort: originPort,
      );
      final relay = LocalProxyRelayService();

      try {
        relay.updateConfig(
          LocalProxyRelayConfig(
            upstream: ProxyEndpoint(
              protocol: ProxyProtocol.socks5,
              host: '127.0.0.1',
              port: mockSocks5.port,
              username: 'socksUser',
              password: 'socksSecret',
            ),
            routingMode: ProxyRoutingMode.global,
          ),
        );
        final relayPort = await relay.ensureForceUpstreamPort();

        // 1. 普通 HTTP 请求经 SOCKS5 代理
        final client = HttpClient()
          ..findProxy = (_) => 'PROXY 127.0.0.1:$relayPort';
        try {
          final req = await client.getUrl(
            Uri.parse('http://stream.blocked.tv:$originPort/f1/race'),
          );
          final resp = await req.close();
          final body = await utf8.decoder.bind(resp).join();
          expect(resp.statusCode, HttpStatus.ok);
          expect(body, 'ORIGIN:/f1/race:');
          expect(mockSocks5.requestedTargets, contains('stream.blocked.tv:$originPort'));
        } finally {
          client.close(force: true);
        }

        // 2. HTTPS CONNECT 隧道经 SOCKS5 代理（验证 200 Connection Established 与双向转发）
        final tunnelSocket = await Socket.connect('127.0.0.1', relayPort);
        try {
          tunnelSocket.add(
            latin1.encode(
              'CONNECT secure.blocked.tv:$originPort HTTP/1.1\r\n'
              'Host: secure.blocked.tv:$originPort\r\n\r\n',
            ),
          );
          final chunks = <int>[];
          final connected = Completer<void>();
          final bodyReceived = Completer<String>();
          var headerPassed = false;

          final sub = tunnelSocket.listen((data) {
            chunks.addAll(data);
            final text = latin1.decode(chunks, allowInvalid: true);
            if (!headerPassed && text.contains('\r\n\r\n')) {
              headerPassed = true;
              expect(text, startsWith('HTTP/1.1 200'));
              chunks.clear();
              connected.complete();
              // 隧道建立后直接发送原始 HTTP 请求验证双向字节流穿透
              tunnelSocket.add(
                latin1.encode(
                  'GET /tunnel/ok HTTP/1.1\r\nHost: secure.blocked.tv\r\nConnection: close\r\n\r\n',
                ),
              );
            } else if (headerPassed && text.contains('ORIGIN:/tunnel/ok:')) {
              if (!bodyReceived.isCompleted) {
                bodyReceived.complete(text);
              }
            }
          });

          await connected.future.timeout(const Duration(seconds: 5));
          final tunnelResp = await bodyReceived.future.timeout(
            const Duration(seconds: 5),
          );
          expect(tunnelResp, contains('ORIGIN:/tunnel/ok:'));
          expect(
            mockSocks5.requestedTargets,
            contains('secure.blocked.tv:$originPort'),
          );
          await sub.cancel();
        } finally {
          tunnelSocket.destroy();
        }
      } finally {
        await relay.stop();
        await mockSocks5.close();
      }
    });

    test('按地址规则转发模式下命中走上游代理、未命中直连，并支持原地热更新规则', () async {
      final mockSocks5 = await _MockSocks5Server.start(
        overrideConnectHost: '127.0.0.1',
        overrideConnectPort: originPort,
      );
      final relay = LocalProxyRelayService();

      try {
        final upstream = ProxyEndpoint(
          protocol: ProxyProtocol.socks5,
          host: '127.0.0.1',
          port: mockSocks5.port,
        );
        relay.updateConfig(
          LocalProxyRelayConfig(
            upstream: upstream,
            routingMode: ProxyRoutingMode.rules,
            matcher: ProxyRuleMatcher.parseText('blocked.example.com'),
          ),
        );
        final rulePort = await relay.ensureRuleBasedPort();

        final client = HttpClient()
          ..findProxy = (_) => 'PROXY 127.0.0.1:$rulePort';
        try {
          // 命中规则的海外域名 -> 经由 Mock SOCKS5（它将其重定向到 originServer）
          final req1 = await client.getUrl(
            Uri.parse('http://cdn.blocked.example.com:$originPort/proxied'),
          );
          final resp1 = await req1.close();
          final body1 = await utf8.decoder.bind(resp1).join();
          expect(body1, 'ORIGIN:/proxied:');
          expect(mockSocks5.requestedTargets.length, 1);

          // 未命中规则的地址 -> 本地网关直连目标（经 127.0.0.1 直连不走 SOCKS5）
          final req2 = await client.getUrl(
            Uri.parse('http://127.0.0.1:$originPort/direct'),
          );
          final resp2 = await req2.close();
          final body2 = await utf8.decoder.bind(resp2).join();
          expect(body2, 'ORIGIN:/direct:');
          expect(mockSocks5.requestedTargets.length, 1);

          // 原地热更新规则：新增 another.tv，监听端口保持不变
          relay.updateConfig(
            LocalProxyRelayConfig(
              upstream: upstream,
              routingMode: ProxyRoutingMode.rules,
              matcher: ProxyRuleMatcher.parseText(
                'blocked.example.com\nanother.tv',
              ),
            ),
          );
          expect(relay.ruleBasedPort, rulePort);

          final req3 = await client.getUrl(
            Uri.parse('http://live.another.tv:$originPort/hot-reloaded'),
          );
          final resp3 = await req3.close();
          final body3 = await utf8.decoder.bind(resp3).join();
          expect(body3, 'ORIGIN:/hot-reloaded:');
          expect(mockSocks5.requestedTargets.length, 2);
          expect(
            mockSocks5.requestedTargets.last,
            'live.another.tv:$originPort',
          );
        } finally {
          client.close(force: true);
        }
      } finally {
        await relay.stop();
        await mockSocks5.close();
      }
    });

    test('与 HlsProxyService 联动：通过 SOCKS5 本地转发网关拉取 M3U8 清单与 TS 分片', () async {
      final mockSocks5 = await _MockSocks5Server.start(
        expectedUsername: 'hls',
        expectedPassword: 'pwd',
        overrideConnectHost: '127.0.0.1',
        overrideConnectPort: originPort,
      );
      final relay = LocalProxyRelayService();
      final hlsProxy = HlsProxyService();

      try {
        relay.updateConfig(
          LocalProxyRelayConfig(
            upstream: ProxyEndpoint(
              protocol: ProxyProtocol.socks5,
              host: '127.0.0.1',
              port: mockSocks5.port,
              username: 'hls',
              password: 'pwd',
            ),
            routingMode: ProxyRoutingMode.global,
          ),
        );
        final relayPort = await relay.ensureForceUpstreamPort();

        final prepared = await hlsProxy.prepareSession(
          url: 'http://hls.foreign.test:$originPort/vod/playlist.m3u8',
          headers: const {},
          adBlockerEnabled: false,
          findProxy: (_) => 'PROXY 127.0.0.1:$relayPort',
        );
        expect(prepared, isNotNull);

        // 本地播放器拉取重写后的清单与分片
        final localClient = HttpClient();
        try {
          final plReq = await localClient.getUrl(
            Uri.parse(prepared!.localPlaylistUrl),
          );
          final plResp = await plReq.close();
          final plBody = await utf8.decoder.bind(plResp).join();
          expect(plResp.statusCode, HttpStatus.ok);
          expect(plBody, contains('/seg/0.ts'));

          final segUri = Uri.parse(prepared.localPlaylistUrl).resolve(
            plBody
                .split('\n')
                .map((e) => e.trim())
                .firstWhere((e) => e.endsWith('/seg/0.ts')),
          );
          final segReq = await localClient.getUrl(segUri);
          final segResp = await segReq.close();
          final segBody = await utf8.decoder.bind(segResp).join();
          expect(segResp.statusCode, HttpStatus.ok);
          expect(segBody, 'TS_SEGMENT_PAYLOAD_OK');
          expect(
            mockSocks5.requestedTargets,
            contains('hls.foreign.test:$originPort'),
          );
        } finally {
          localClient.close(force: true);
        }
      } finally {
        await hlsProxy.dispose();
        await relay.stop();
        await mockSocks5.close();
      }
    });
  });
}

/// 轻量 Mock 上游 HTTP 代理，用于校验 `Proxy-Authorization` 并转发到测试源站。
class _MockHttpProxyServer {
  _MockHttpProxyServer._(this._server);

  final ServerSocket _server;
  int get port => _server.port;

  static Future<_MockHttpProxyServer> start({
    required String requiredAuthHeader,
    required String redirectTargetHost,
    required int redirectTargetPort,
    required void Function(String? authHeader) onRequest,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((Socket client) async {
      try {
        final buf = <int>[];
        final completer = Completer<String>();
        late StreamSubscription<Uint8List> sub;
        sub = client.listen((data) {
          buf.addAll(data);
          final text = latin1.decode(buf, allowInvalid: true);
          if (text.contains('\r\n\r\n') && !completer.isCompleted) {
            completer.complete(text);
          }
        });
        final rawReq = await completer.future.timeout(
          const Duration(seconds: 5),
        );
        await sub.cancel();

        final lines = rawReq.split('\r\n');
        final reqLine = lines.first.split(' ');
        final method = reqLine[0];
        final uri = Uri.parse(reqLine[1]);
        String? authHeader;
        String? customHeader;
        for (final line in lines.skip(1)) {
          final lower = line.toLowerCase();
          if (lower.startsWith('proxy-authorization:')) {
            authHeader = line.substring(line.indexOf(':') + 1).trim();
          } else if (lower.startsWith('x-custom:')) {
            customHeader = line.substring(line.indexOf(':') + 1).trim();
          }
        }
        onRequest(authHeader);
        if (authHeader != requiredAuthHeader) {
          client.add(
            latin1.encode(
              'HTTP/1.1 407 Proxy Authentication Required\r\nContent-Length: 0\r\nConnection: close\r\n\r\n',
            ),
          );
          await client.flush();
          client.destroy();
          return;
        }

        final target = await Socket.connect(
          redirectTargetHost,
          redirectTargetPort,
        );
        final pathWithQuery =
            uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
        final sb =
            StringBuffer()
              ..write('$method $pathWithQuery HTTP/1.1\r\n')
              ..write('Host: $redirectTargetHost:$redirectTargetPort\r\n');
        if (customHeader != null) {
          sb.write('x-custom: $customHeader\r\n');
        }
        sb.write('Connection: close\r\n\r\n');
        target.add(latin1.encode(sb.toString()));
        await client.addStream(target);
        await client.close();
        target.destroy();
      } catch (_) {
        client.destroy();
      }
    });
    return _MockHttpProxyServer._(server);
  }

  Future<void> close() => _server.close();
}

/// 轻量 Mock 上游 SOCKS5 代理（支持无认证 0x00 与 RFC 1929 用户名密码认证 0x02）。
class _MockSocks5Server {
  _MockSocks5Server._(this._server, this.requestedTargets);

  final ServerSocket _server;
  final List<String> requestedTargets;
  int get port => _server.port;

  static Future<_MockSocks5Server> start({
    String? expectedUsername,
    String? expectedPassword,
    required String overrideConnectHost,
    required int overrideConnectPort,
  }) async {
    final targets = <String>[];
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((Socket client) async {
      final reader = _TestSocketReader(client);
      Socket? target;
      try {
        final greet = await reader.readExact(2);
        if (greet == null || greet[0] != 0x05) {
          client.destroy();
          return;
        }
        final methods = await reader.readExact(greet[1]);
        if (methods == null) {
          client.destroy();
          return;
        }

        final requiresAuth = expectedUsername != null;
        if (requiresAuth) {
          if (!methods.contains(0x02)) {
            client.add([0x05, 0xFF]);
            await client.flush();
            client.destroy();
            return;
          }
          client.add([0x05, 0x02]);
          final authVer = await reader.readExact(2);
          if (authVer == null || authVer[0] != 0x01) {
            client.destroy();
            return;
          }
          final userBytes = await reader.readExact(authVer[1]);
          final passLenBuf = await reader.readExact(1);
          if (userBytes == null || passLenBuf == null) {
            client.destroy();
            return;
          }
          final passBytes = await reader.readExact(passLenBuf[0]);
          if (passBytes == null) {
            client.destroy();
            return;
          }
          final user = utf8.decode(userBytes);
          final pass = utf8.decode(passBytes);
          if (user != expectedUsername || pass != (expectedPassword ?? '')) {
            client.add([0x01, 0x01]);
            await client.flush();
            client.destroy();
            return;
          }
          client.add([0x01, 0x00]);
        } else {
          client.add([0x05, 0x00]);
        }

        final reqHead = await reader.readExact(4);
        if (reqHead == null || reqHead[0] != 0x05 || reqHead[1] != 0x01) {
          client.destroy();
          return;
        }
        final atyp = reqHead[3];
        late String host;
        if (atyp == 0x01) {
          final ipBytes = await reader.readExact(4);
          host = InternetAddress.fromRawAddress(ipBytes!).address;
        } else if (atyp == 0x03) {
          final len = (await reader.readExact(1))![0];
          host = utf8.decode((await reader.readExact(len))!);
        } else if (atyp == 0x04) {
          final ipBytes = await reader.readExact(16);
          host = InternetAddress.fromRawAddress(ipBytes!).address;
        } else {
          client.destroy();
          return;
        }
        final portBytes = await reader.readExact(2);
        final port = (portBytes![0] << 8) | portBytes[1];
        targets.add('$host:$port');

        target = await Socket.connect(overrideConnectHost, overrideConnectPort);
        client.add([0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);

        await Future.wait([
          target.addStream(reader.takeRemainder()).catchError((_) {}),
          client.addStream(target).catchError((_) {}),
        ]);
      } catch (_) {
      } finally {
        await reader.close();
        target?.destroy();
        client.destroy();
      }
    });
    return _MockSocks5Server._(server, targets);
  }

  Future<void> close() => _server.close();
}

class _TestSocketReader {
  _TestSocketReader(this.socket) {
    _sub = socket.listen(
      (data) {
        if (_controller != null) {
          if (!_controller!.isClosed) _controller!.add(data);
          return;
        }
        _buf.addAll(data);
        _wake();
      },
      onDone: () {
        _done = true;
        if (_controller != null && !_controller!.isClosed) {
          unawaited(_controller!.close());
        }
        _wake();
      },
      onError: (_) {
        _done = true;
        if (_controller != null && !_controller!.isClosed) {
          unawaited(_controller!.close());
        }
        _wake();
      },
    );
  }

  final Socket socket;
  late final StreamSubscription<Uint8List> _sub;
  final List<int> _buf = [];
  bool _done = false;
  Completer<void>? _waiter;
  StreamController<List<int>>? _controller;

  void _wake() {
    final w = _waiter;
    if (w != null && !w.isCompleted) {
      _waiter = null;
      w.complete();
    }
  }

  Future<Uint8List?> readExact(int count) async {
    while (_buf.length < count) {
      if (_done) return null;
      _waiter ??= Completer<void>();
      await _waiter!.future;
    }
    final out = Uint8List.fromList(_buf.sublist(0, count));
    _buf.removeRange(0, count);
    return out;
  }

  Stream<List<int>> takeRemainder() {
    final c = StreamController<List<int>>();
    _controller = c;
    if (_buf.isNotEmpty) {
      c.add(Uint8List.fromList(_buf));
      _buf.clear();
    }
    if (_done) {
      unawaited(c.close());
    }
    return c.stream;
  }

  Future<void> close() async {
    try {
      await _sub.cancel();
    } catch (_) {}
    if (_controller != null && !_controller!.isClosed) {
      await _controller!.close();
    }
  }
}
