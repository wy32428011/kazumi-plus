import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_stream_prober.dart';

void main() {
  group('LiveStreamProber', () {
    late HttpServer server;
    late String baseUrl;

    setUpAll(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      final payload = Uint8List(256 * 1024);

      server.listen((HttpRequest req) async {
        final path = req.uri.path;
        if (path == '/slow.m3u8') {
          req.response
            ..headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            )
            ..write('#EXTM3U\n#EXTINF:5.0,\n$baseUrl/slow_seg.ts\n');
          await req.response.close();
          return;
        }
        if (path == '/slow_seg.ts') {
          req.response.statusCode = 200;
          req.response.add(Uint8List(8 * 1024));
          await Future<void>.delayed(const Duration(milliseconds: 900));
          try {
            req.response.add(Uint8List(8 * 1024));
            await req.response.close();
          } catch (_) {}
          return;
        }
        if (path == '/fast.m3u8') {
          req.response
            ..headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            )
            ..write('#EXTM3U\n#EXTINF:4.0,\n$baseUrl/fast_seg.ts\n');
          await req.response.close();
          return;
        }
        if (path == '/master.m3u8') {
          req.response
            ..headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            )
            ..write(
              '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=4000000\n/fast.m3u8\n',
            );
          await req.response.close();
          return;
        }
        if (path == '/fast_seg.ts' || path == '/direct.ts') {
          req.response.statusCode = 200;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        if (path == '/error.m3u8') {
          req.response.statusCode = 503;
          await req.response.close();
          return;
        }
        if (path == '/geo_block.m3u8') {
          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.html
            ..write('the content is not available in your area');
          await req.response.close();
          return;
        }
        if (path == '/short_junk.m3u8') {
          req.response
            ..statusCode = 200
            ..write('not exist');
          await req.response.close();
          return;
        }
        if (path == '/require_origin.m3u8') {
          if (req.headers.value('origin') != 'https://player.example.com') {
            req.response.statusCode = 403;
            await req.response.close();
            return;
          }
          req.response
            ..headers.contentType = ContentType(
              'application',
              'vnd.apple.mpegurl',
            )
            ..write('#EXTM3U\n#EXTINF:4.0,\n$baseUrl/fast_seg.ts\n');
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
    });

    test('竞速在慢速线路前快速选出高速 HLS 线路', () async {
      final prober = LiveStreamProber();
      final lines = [
        LiveStreamLine(
          id: 'slow',
          url: '$baseUrl/slow.m3u8',
          subscriptionId: 's',
          subscriptionName: '慢线',
          rawTitle: 'CCTV1',
        ),
        LiveStreamLine(
          id: 'err',
          url: '$baseUrl/error.m3u8',
          subscriptionId: 's',
          subscriptionName: '坏线',
          rawTitle: 'CCTV1',
        ),
        LiveStreamLine(
          id: 'fast',
          url: '$baseUrl/fast.m3u8',
          subscriptionId: 's',
          subscriptionName: '快线',
          rawTitle: 'CCTV1',
        ),
      ];

      final race = await prober.raceCandidates(lines);
      expect(race.bestIndex, 2);
      final fastResult = race.results.firstWhere((r) => r.url.endsWith('/fast.m3u8'));
      expect(fastResult.reachable, isTrue);
      expect(fastResult.throughputKbps, greaterThanOrEqualTo(550));
      expect(fastResult.isFastWinner, isTrue);
    });

    test('支持多码率主清单追踪、直连流测速与 HTTP 错误识别', () async {
      final prober = LiveStreamProber();
      final master = await prober.probeLine(
        LiveStreamLine(
          id: 'master',
          url: '$baseUrl/master.m3u8',
          subscriptionId: 's',
          subscriptionName: '主清单',
          rawTitle: 'CCTV1',
        ),
      );
      expect(master.reachable, isTrue);
      expect(master.throughputKbps, greaterThan(500));

      final direct = await prober.probeLine(
        LiveStreamLine(
          id: 'direct',
          url: '$baseUrl/direct.ts',
          subscriptionId: 's',
          subscriptionName: '直连流',
          rawTitle: 'CCTV1',
        ),
      );
      expect(direct.reachable, isTrue);
      expect(direct.throughputKbps, greaterThan(500));

      final failed = await prober.probeLine(
        LiveStreamLine(
          id: 'err',
          url: '$baseUrl/error.m3u8',
          subscriptionId: 's',
          subscriptionName: '错误流',
          rawTitle: 'CCTV1',
        ),
      );
      expect(failed.reachable, isFalse);
      expect(failed.errorReason, contains('503'));
    });

    test('过滤伪 HTTP 200 地区限制与短错误文本页，并为带 Referer 线路自动补齐 Origin', () async {
      final prober = LiveStreamProber();

      final geoBlock = await prober.probeLine(
        LiveStreamLine(
          id: 'geo',
          url: '$baseUrl/geo_block.m3u8',
          subscriptionId: 's',
          subscriptionName: '地区封锁假200',
          rawTitle: 'CCTV5',
        ),
      );
      expect(geoBlock.reachable, isFalse);

      final shortJunk = await prober.probeLine(
        LiveStreamLine(
          id: 'junk',
          url: '$baseUrl/short_junk.m3u8',
          subscriptionId: 's',
          subscriptionName: '短错误文本',
          rawTitle: 'CCTV5',
        ),
      );
      expect(shortJunk.reachable, isFalse);

      final withDerivedOrigin = await prober.probeLine(
        LiveStreamLine(
          id: 'origin',
          url: '$baseUrl/require_origin.m3u8',
          subscriptionId: 's',
          subscriptionName: '需Origin流',
          rawTitle: 'ESPN',
          headers: const {'Referer': 'https://player.example.com/live/1'},
        ),
      );
      expect(withDerivedOrigin.reachable, isTrue);
      expect(withDerivedOrigin.throughputKbps, greaterThan(500));
    });
  });
}
