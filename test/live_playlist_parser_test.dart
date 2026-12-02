import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';

void main() {
  group('LivePlaylistParser', () {
    test('解析标准 M3U、x-tvg-url、#EXTVLCOPT 与尾标请求头', () {
      const m3u = '''
#EXTM3U x-tvg-url="https://epg.example.com/a.xml,https://epg.example.com/b.xml"
#EXTINF:-1 tvg-id="CCTV1" tvg-logo="https://img.example.com/c1.png" group-title="央视频道",CCTV-1 综合
#EXTVLCOPT:http-user-agent=CustomPlayer/1.0
#EXTVLCOPT:http-referrer=https://live.example.com/
https://cdn.example.com/cctv1.m3u8
#EXTINF:-1 group-title="卫视频道",湖南卫视
https://cdn.example.com/hunan.m3u8|User-Agent=TailUA&Referer=https%3A%2F%2Fhunan.example.com%2F
''';
      final parsed = LivePlaylistParser.parse(m3u);
      expect(parsed.epgUrls, [
        'https://epg.example.com/a.xml',
        'https://epg.example.com/b.xml',
      ]);
      expect(parsed.entries, hasLength(2));
      expect(parsed.entries[0].name, 'CCTV-1 综合');
      expect(parsed.entries[0].group, '央视频道');
      expect(parsed.entries[0].epgId, 'CCTV1');
      expect(parsed.entries[0].logoUrl, 'https://img.example.com/c1.png');
      expect(parsed.entries[0].headers['User-Agent'], 'CustomPlayer/1.0');
      expect(parsed.entries[0].headers['Referer'], 'https://live.example.com/');

      expect(parsed.entries[1].url, 'https://cdn.example.com/hunan.m3u8');
      expect(parsed.entries[1].headers['User-Agent'], 'TailUA');
      expect(
        parsed.entries[1].headers['Referer'],
        'https://hunan.example.com/',
      );
    });

    test('解析 TVBox TXT 格式与 # 多线路拆分', () {
      const txt = '''
央视频道,#genre#
CCTV-1,https://a.example.com/1.m3u8#https://b.example.com/1.m3u8
卫视频道,#genre#
浙江卫视,https://zhejiang.example.com/live.m3u8
''';
      final parsed = LivePlaylistParser.parse(txt);
      expect(parsed.entries, hasLength(3));
      expect(parsed.entries[0].group, '央视频道');
      expect(parsed.entries[0].url, 'https://a.example.com/1.m3u8');
      expect(parsed.entries[1].url, 'https://b.example.com/1.m3u8');
      expect(parsed.entries[2].group, '卫视频道');
    });

    test('默认过滤组播 rtp/udp 并识别 IPv6 地址', () {
      const m3u = '''
#EXTM3U
#EXTINF:-1 group-title="央视",CCTV-1
rtp://239.3.1.129:8008
#EXTINF:-1 group-title="央视",CCTV-1 IPv6
http://[2409:8087:8:21::18]:6610/cctv1.m3u8
#EXTINF:-1 group-title="央视",CCTV-1 IPv4
https://v4.example.com/cctv1.m3u8
''';
      final filtered = LivePlaylistParser.parse(m3u);
      expect(filtered.entries, hasLength(2));
      expect(LivePlaylistParser.isIpv6Url(filtered.entries[0].url), isTrue);
      expect(LivePlaylistParser.isIpv6Url(filtered.entries[1].url), isFalse);

      final withMulticast = LivePlaylistParser.parse(
        m3u,
        format: LivePlaylistFormat.m3u,
        includeMulticast: true,
      );
      expect(withMulticast.entries, hasLength(3));
    });

    test('支持 #EXTVLCOPT:http-origin 与基于 Referer 自动派生 Origin 请求头', () {
      const m3u = '''
#EXTM3U
#EXTINF:-1 group-title="Sports",ESPN
#EXTVLCOPT:http-referrer=https://play.example.org/watch/1
#EXTVLCOPT:http-origin=https://custom.origin.org
https://cdn.example.org/espn.m3u8
#EXTINF:-1 group-title="Sports",Sky Sports
#EXTVLCOPT:http-referrer=https://ref.example.net:8443/live
https://cdn.example.net/sky.m3u8
''';
      final parsed = LivePlaylistParser.parse(m3u);
      expect(parsed.entries, hasLength(2));
      expect(parsed.entries[0].headers['Origin'], 'https://custom.origin.org');

      final explicitHeaders = LivePlaylistParser.buildPlaybackHeaders(
        parsed.entries[0].headers,
        fallbackUserAgent: 'FallbackUA/1.0',
      );
      expect(explicitHeaders['User-Agent'], 'FallbackUA/1.0');
      expect(explicitHeaders['Origin'], 'https://custom.origin.org');

      final derivedHeaders = LivePlaylistParser.buildPlaybackHeaders(
        parsed.entries[1].headers,
        fallbackUserAgent: 'FallbackUA/1.0',
      );
      expect(derivedHeaders['Referer'], 'https://ref.example.net:8443/live');
      expect(derivedHeaders['Origin'], 'https://ref.example.net:8443');
    });
  });
}
