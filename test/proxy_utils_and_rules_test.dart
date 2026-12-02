import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/network/proxy_rule_matcher.dart';
import 'package:kazumi/services/network/proxy_utils.dart';

void main() {
  group('ProxyUtils.parseProxyEndpoint', () {
    test('解析常见 HTTP / HTTPS / SOCKS5 代理地址与向后兼容接口', () {
      final plain = ProxyUtils.parseProxyEndpoint('127.0.0.1:7890');
      expect(plain, isNotNull);
      expect(plain!.protocol, ProxyProtocol.http);
      expect(plain.host, '127.0.0.1');
      expect(plain.port, 7890);
      expect(plain.isPlainHttp, isTrue);
      expect(plain.requiresLocalRelay, isFalse);
      expect(plain.toDisplayUrl(), 'http://127.0.0.1:7890');
      expect(ProxyUtils.parseProxyUrl('127.0.0.1:7890'), ('127.0.0.1', 7890));

      final httpsProxy = ProxyUtils.parseProxyEndpoint(
        'https://proxy.example.com:8443',
      );
      expect(httpsProxy, isNotNull);
      expect(httpsProxy!.protocol, ProxyProtocol.https);
      expect(httpsProxy.requiresLocalRelay, isTrue);

      final socks5 = ProxyUtils.parseProxyEndpoint('socks5://127.0.0.1:1080');
      expect(socks5, isNotNull);
      expect(socks5!.protocol, ProxyProtocol.socks5);
      expect(socks5.isSocks5, isTrue);
      expect(socks5.requiresLocalRelay, isTrue);

      final socks5h = ProxyUtils.parseProxyEndpoint('socks5h://[::1]:1080');
      expect(socks5h, isNotNull);
      expect(socks5h!.protocol, ProxyProtocol.socks5);
      expect(socks5h.host, '::1');
      expect(socks5h.port, 1080);
      expect(socks5h.authority, '[::1]:1080');
    });

    test('支持代理用户名密码认证并对展示地址脱敏', () {
      final ep = ProxyUtils.parseProxyEndpoint(
        'http://alice:p%40ssword@192.168.1.2:7890',
      );
      expect(ep, isNotNull);
      expect(ep!.hasCredentials, isTrue);
      expect(ep.requiresLocalRelay, isTrue);
      expect(ep.username, 'alice');
      expect(ep.password, 'p@ssword');
      expect(ep.toDisplayUrl(), 'http://alice@192.168.1.2:7890');
      expect(ep.toDisplayUrl(), isNot(contains('p@ssword')));
      expect(
        ep.basicProxyAuthHeader,
        'Basic ${base64Encode(utf8.encode('alice:p@ssword'))}',
      );
    });

    test('拒绝非法代理地址格式', () {
      expect(ProxyUtils.parseProxyEndpoint(''), isNull);
      expect(ProxyUtils.parseProxyEndpoint('http://127.0.0.1'), isNull);
      expect(ProxyUtils.parseProxyEndpoint('http://127.0.0.1:0'), isNull);
      expect(ProxyUtils.parseProxyEndpoint('http://127.0.0.1:70000'), isNull);
      expect(ProxyUtils.parseProxyEndpoint('ftp://127.0.0.1:21'), isNull);
      expect(
        ProxyUtils.parseProxyEndpoint('http://127.0.0.1:7890/live'),
        isNull,
      );
      expect(ProxyUtils.parseProxyEndpoint('http://127.0.0.1: 7890'), isNull);
    });
  });

  group('ProxyRuleMatcher', () {
    test('支持域名后缀、精确域名、主机端口、通配符与 URL 前缀匹配', () {
      final matcher = ProxyRuleMatcher.parseText('''
# 体育与海外流媒体规则
example.com
=exact.only.org
*.akamaized.net
*espn*
198.51.100.10:8080
https://cdn.stream.tv/live/
media.site.io/hls/*
// 重复项应自动去重
EXAMPLE.COM
''');

      expect(matcher.length, 7);

      // 域名后缀匹配自身与子域名，但不误匹配前缀拼接域名
      expect(matcher.matchUrl('https://example.com/a.m3u8')?.raw, 'example.com');
      expect(
        matcher.matchUrl('https://edge01.cdn.example.com/seg1.ts')?.raw,
        'example.com',
      );
      expect(matcher.matchUrl('https://myexample.com/a.m3u8'), isNull);

      // 精确域名仅匹配本体
      expect(
        matcher.matchUrl('https://exact.only.org/index.m3u8')?.raw,
        '=exact.only.org',
      );
      expect(matcher.matchUrl('https://sub.exact.only.org/index.m3u8'), isNull);

      // 通配符主机
      expect(
        matcher.matchUrl('https://live-us.akamaized.net/hls/live/1/master.m3u8')
            ?.raw,
        '*.akamaized.net',
      );
      expect(
        matcher.matchUrl('https://site.api.espn.com/apis/site/v2')?.raw,
        '*espn*',
      );

      // 主机:端口
      expect(
        matcher.matchUrl('http://198.51.100.10:8080/ch1.ts')?.raw,
        '198.51.100.10:8080',
      );
      expect(matcher.matchUrl('http://198.51.100.10:9090/ch1.ts'), isNull);

      // URL 前缀含协议与路径限定
      expect(
        matcher.matchUrl('https://cdn.stream.tv/live/f1/index.m3u8')?.raw,
        'https://cdn.stream.tv/live/',
      );
      expect(
        matcher.matchUrl('http://cdn.stream.tv/live/f1/index.m3u8'),
        isNull,
      );
      expect(
        matcher.matchUrl('https://cdn.stream.tv/vod/movie.mp4'),
        isNull,
      );
      // HTTPS CONNECT 阶段仅有 host:port，应允许路径规则建连避免阻断
      expect(
        matcher.matchHostPort('cdn.stream.tv', 443)?.raw,
        'https://cdn.stream.tv/live/',
      );

      // 路径通配符
      expect(
        matcher.matchUrl('https://media.site.io/hls/ch2/chunk.m3u8')?.raw,
        'media.site.io/hls/*',
      );
      expect(matcher.matchUrl('https://media.site.io/mp4/1.mp4'), isNull);
    });

    test('本地回环地址即使配置全通配符也永远保持直连', () {
      final matcher = ProxyRuleMatcher.parseText('*\n127.0.0.1\nlocalhost');
      expect(matcher.matchUrl('http://127.0.0.1:8080/s/1/playlist.m3u8'), isNull);
      expect(matcher.matchUrl('http://localhost:3000/test'), isNull);
      expect(matcher.matchHostPort('::1', 443), isNull);
      expect(matcher.matchUrl('https://foreign.tv/live.m3u8'), isNotNull);
    });

    test('智能从视频 URL 提取推荐域名规则与路径前缀规则', () {
      expect(
        ProxyRuleMatcher.suggestHostRuleForUrl(
          'https://edge.foreign.tv:443/live/f1/master.m3u8?token=1',
        ),
        'edge.foreign.tv',
      );
      expect(
        ProxyRuleMatcher.suggestHostRuleForUrl(
          'http://198.51.100.20:8888/hls/ch1.m3u8',
        ),
        '198.51.100.20:8888',
      );
      expect(
        ProxyRuleMatcher.suggestPathPrefixRuleForUrl(
          'https://edge.foreign.tv/live/f1/master.m3u8?token=1',
        ),
        'https://edge.foreign.tv/live/f1/',
      );
      expect(
        ProxyRuleMatcher.suggestHostRuleForUrl(
          'http://127.0.0.1:5000/local.m3u8',
        ),
        isNull,
      );
    });

    test('支持序列化与反序列化往返且保留含逗号参数的完整 URL 规则', () {
      const original = 'https://cdn.example.com/play?tags=a,b\n*.demo.org';
      final parsed = ProxyRuleMatcher.parseText(original);
      expect(parsed.length, 2);
      expect(parsed.serialize(), original);
    });
  });
}
