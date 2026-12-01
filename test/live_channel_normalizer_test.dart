import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_channel_normalizer.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';

void main() {
  group('LiveChannelNormalizer', () {
    test('将不同源的 CCTV 与卫视别名归一化并剥离未证实画质词', () {
      final subA = const LiveSubscription(
        id: 'sub-a',
        name: '源A',
        url: 'https://a.example.com/a.m3u',
        priority: 1,
      );
      final subB = const LiveSubscription(
        id: 'sub-b',
        name: '源B',
        url: 'https://b.example.com/b.m3u',
        priority: 2,
      );

      final list = LiveChannelNormalizer.aggregate(
        sources: [
          (
            subscription: subA,
            playlist: LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1 group-title="央视",CCTV1高清
https://slow.example.com/c1.m3u8
#EXTINF:-1 group-title="卫视",湖南卫视4K
https://hlsal-ldvt.qing.mgtv.com/hunan.m3u8
'''),
          ),
          (
            subscription: subB,
            playlist: LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1 group-title="央视频道",CCTV-1 综合
https://ali-m-l.cztv.com/c1.m3u8
#EXTINF:-1 group-title="卫视频道",湖南卫视 [IPV6]
http://[2409:8087::1]/hunan.m3u8
'''),
          ),
        ],
      );

      expect(list, hasLength(2));
      final cctv1 = list.firstWhere((c) => c.id == 'cctv-1');
      expect(cctv1.name, 'CCTV-1 综合');
      expect(cctv1.group, LiveChannelNormalizer.groupCctv);
      expect(cctv1.lines, hasLength(2));
      // 已知国内广电域名 CDN 排在首位
      expect(cctv1.lines.first.url, 'https://ali-m-l.cztv.com/c1.m3u8');
      expect(cctv1.logoUrl, contains('CCTV1.png'));

      final hunan = list.firstWhere((c) => c.id == 'weishi:湖南卫视');
      expect(hunan.name, '湖南卫视');
      expect(hunan.group, LiveChannelNormalizer.groupSatellite);
      expect(hunan.lines, hasLength(2));
      // IPv4 优先于 IPv6
      expect(hunan.lines.first.isIpv6, isFalse);
      expect(hunan.lines.last.isIpv6, isTrue);
    });

    test('固定线路最优先、近期冷却线路垫底并去重相同 URL', () {
      const sub = LiveSubscription(
        id: 'sub',
        name: '测试源',
        url: 'https://test.example.com/m.m3u',
      );
      final channels = LiveChannelNormalizer.aggregate(
        sources: [
          (
            subscription: sub,
            playlist: LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1 group-title="卫视",浙江卫视
https://a.example.com/1.m3u8
#EXTINF:-1 group-title="卫视",浙江卫视 HD
https://a.example.com/1.m3u8
#EXTINF:-1 group-title="卫视",浙江卫视 备用
https://b.example.com/2.m3u8
#EXTINF:-1 group-title="卫视",浙江卫视 三线
https://c.example.com/3.m3u8
'''),
          ),
        ],
        pinnedLineProvider: (_) => 'https://c.example.com/3.m3u8',
        isCoolingDown: (url) => url == 'https://a.example.com/1.m3u8',
      );

      expect(channels, hasLength(1));
      final lines = channels.single.lines;
      expect(lines, hasLength(3));
      expect(lines.first.url, 'https://c.example.com/3.m3u8');
      expect(lines.last.url, 'https://a.example.com/1.m3u8');
    });

    test('实测高吞吐线路优先排在首位并过滤失效台标域 livecdn.zbds.org', () {
      const sub = LiveSubscription(
        id: 'sub',
        name: '综合源',
        url: 'https://test.example.com/m.m3u',
      );
      final channels = LiveChannelNormalizer.aggregate(
        sources: [
          (
            subscription: sub,
            playlist: LivePlaylistParser.parse('''
#EXTM3U
#EXTINF:-1 tvg-logo="https://livecdn.zbds.org/logo/CCTV1.png" group-title="央视频道",CCTV1
http://slow.example.com:12810/live.m3u8
#EXTINF:-1 group-title="央视频道",CCTV-1
http://fast.example.com:9901/live.m3u8
'''),
          ),
        ],
        throughputProvider: (url) =>
            url.contains('fast.example.com') ? 820 : 11,
      );

      expect(channels, hasLength(1));
      final cctv1 = channels.single;
      expect(cctv1.lines.first.url, 'http://fast.example.com:9901/live.m3u8');
      expect(cctv1.logoUrl, contains('cdn.jsdelivr.net'));
      expect(cctv1.logoUrl, isNot(contains('livecdn.zbds.org')));
    });
  });
}
