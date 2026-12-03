import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/services/media/media_catalog.dart';
import 'package:kazumi/services/media/media_text_normalizer.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:kazumi/services/media/source_fanout_service.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/media/source_scoring_engine.dart';
import 'package:kazumi/services/media/source_traffic_guard.dart';
import 'package:kazumi/services/media/vod_payload_cache.dart';
import 'package:kazumi/services/media/work_cluster_matcher.dart';
import 'package:kazumi/services/player/playback_audio_track.dart';
import 'package:kazumi/services/plugin/rule_engine.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart';

void main() {
  group('MediaTextNormalizer', () {
    test('decodes multi-encoded HTML entities up to 4 rounds', () {
      expect(
        MediaTextNormalizer.decodeHtmlRecursive(
          '&amp;amp;amp;quot;Dune&amp;amp;amp;quot; &amp;amp; Part Two',
        ),
        '"Dune" & Part Two',
      );
      expect(
        MediaTextNormalizer.decodeHtmlRecursive('A&nbsp;&nbsp;B'),
        'A B',
      );
    });

    test('cleans malformed years and rejects invalid values', () {
      expect(MediaTextNormalizer.cleanYear('2026–'), '2026');
      expect(MediaTextNormalizer.cleanYear('(2025年)'), '2025');
      expect(MediaTextNormalizer.cleanYear('1984'), '1984');
      expect(MediaTextNormalizer.cleanYear('0'), '');
      expect(MediaTextNormalizer.cleanYear('未知'), '');
    });

    test('filters fake MacCMS vod_score and keeps honest douban score', () {
      expect(
        MediaTextNormalizer.parseHonestRating(
          doubanScore: '0.0',
          rawRating: '9.0',
          isMacCmsVodScore: true,
        ),
        '',
      );
      expect(
        MediaTextNormalizer.parseHonestRating(
          doubanScore: '8.3',
          rawRating: '9.0',
          isMacCmsVodScore: true,
        ),
        '8.3',
      );
      expect(
        MediaTextNormalizer.parseHonestRating(
          doubanScore: '11.5',
          rawRating: '9.0',
          isMacCmsVodScore: true,
        ),
        '',
      );
    });

    test('folds traditional Chinese and parses strict episode numbers', () {
      expect(
        MediaTextNormalizer.toSimplifiedChinese('慶餘年 進擊的巨人 粵語版'),
        '庆余年 进击的巨人 粤语版',
      );
      expect(MediaTextNormalizer.parseEpisodeNumber('第01集'), 1);
      expect(MediaTextNormalizer.parseEpisodeNumber('EP08'), 8);
      expect(MediaTextNormalizer.parseEpisodeNumber('e12'), 12);
      expect(MediaTextNormalizer.parseEpisodeNumber('1080P'), isNull);
      expect(MediaTextNormalizer.parseEpisodeNumber('4K'), isNull);
      expect(MediaTextNormalizer.parseEpisodeNumber('S02E03'), isNull);
      expect(MediaTextNormalizer.parseEpisodeNumber('TC抢先版'), isNull);
    });

    test('detects dub variants without false splitting domestic dramas', () {
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '庆余年',
          statusText: 'HD国语',
          region: '中国大陆',
        ),
        AudioDubVariant.original,
      );
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '沙丘2',
          statusText: 'HD国语',
          region: '美国',
        ),
        AudioDubVariant.mandarinDub,
      );
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '沙丘2(粤语)',
          statusText: 'HD',
          region: '美国',
        ),
        AudioDubVariant.cantoneseDub,
      );
    });

    test('extracts explicit season tokens and never infers season 1', () {
      expect(MediaTextNormalizer.extractExplicitSeasonToken('庆余年'), isNull);
      expect(
        MediaTextNormalizer.extractExplicitSeasonToken('庆余年 第二季'),
        2,
      );
      expect(
        MediaTextNormalizer.extractExplicitSeasonToken('Silo Season 2'),
        2,
      );
    });
  });

  group('WorkClusterMatcher', () {
    const matcher = WorkClusterMatcher();

    MediaCandidate makeCandidate({
      required String ruleId,
      required String id,
      required String title,
      MediaKind kind = MediaKind.movie,
      String year = '',
      String region = '',
      String statusText = '',
      String detailSource = '',
      RichMediaMeta richMeta = RichMediaMeta.empty,
      double score = 0.7,
    }) {
      return MediaCandidate(
        summary: MediaSummary(
          ref: MediaRef.source(ruleId: ruleId, kind: kind, id: id),
          title: title,
          detailSource: detailSource.isEmpty ? id : detailSource,
          sourceName: ruleId,
          year: year,
          region: region,
          statusText: statusText,
        ),
        richMeta: richMeta,
        score: score,
      );
    }

    test('clusters Tier-1 doubanId and separates dubbed sibling clusters', () {
      final orig1 = makeCandidate(
        ruleId: 'kazumi-plus.iqiyi',
        id: '101',
        title: '沙丘2',
        year: '2024',
        richMeta: const RichMediaMeta(
          doubanId: '35575567',
          dubVariant: AudioDubVariant.original,
        ),
        score: 0.9,
      );
      final orig2 = makeCandidate(
        ruleId: 'kazumi-plus.zy360',
        id: '202',
        title: '沙丘2',
        year: '2024',
        richMeta: const RichMediaMeta(
          doubanId: '35575567',
          dubVariant: AudioDubVariant.original,
        ),
        score: 0.85,
      );
      final dubCn = makeCandidate(
        ruleId: 'kazumi-plus.hongniu',
        id: '303',
        title: '沙丘2(国语)',
        year: '2024',
        richMeta: const RichMediaMeta(
          doubanId: '35575567',
          dubVariant: AudioDubVariant.mandarinDub,
        ),
        score: 0.88,
      );

      final clusters = matcher.cluster([orig1, orig2, dubCn]);
      expect(clusters.length, 1);
      expect(clusters.single.candidates.length, 2);
      expect(clusters.single.dubVariant, AudioDubVariant.original);
      expect(clusters.single.siblingDubClusters.length, 1);
      expect(
        clusters.single.siblingDubClusters.single.dubVariant,
        AudioDubVariant.mandarinDub,
      );
      expect(
        clusters.single.siblingDubClusters.single.candidates.single.ruleId,
        'kazumi-plus.hongniu',
      );
    });

    test('blocks Tier-1 mislabeled doubanId when year and title diverge', () {
      final a = makeCandidate(
        ruleId: 'kazumi-plus.iqiyi',
        id: '1',
        title: '沙丘2',
        year: '2024',
        richMeta: const RichMediaMeta(doubanId: '1234567'),
      );
      final b = makeCandidate(
        ruleId: 'kazumi-plus.zy360',
        id: '2',
        title: '霸王别姬',
        year: '1993',
        richMeta: const RichMediaMeta(doubanId: '1234567'),
      );
      expect(matcher.cluster([a, b]).length, 2);
    });

    test('prevents remake false merge (Dune 2024 vs Dune 1984)', () {
      final dune2024 = makeCandidate(
        ruleId: 'kazumi-plus.iqiyi',
        id: '1',
        title: '沙丘',
        year: '2024',
        richMeta: const RichMediaMeta(directors: ['丹尼斯·维伦纽瓦']),
      );
      final dune1984 = makeCandidate(
        ruleId: 'kazumi-plus.zy360',
        id: '2',
        title: '沙丘',
        year: '1984',
        richMeta: const RichMediaMeta(directors: ['大卫·林奇']),
      );
      expect(matcher.cluster([dune2024, dune1984]).length, 2);
    });

    test('prevents multi-season and explicit-season false merge', () {
      final sUnmarked = makeCandidate(
        ruleId: 'kazumi-plus.iqiyi',
        id: '10',
        kind: MediaKind.tv,
        title: '庆余年',
        year: '2019',
      );
      final s2 = makeCandidate(
        ruleId: 'kazumi-plus.zy360',
        id: '20',
        kind: MediaKind.tv,
        title: '庆余年 第二季',
        year: '2024',
        richMeta: const RichMediaMeta(seasonToken: 2),
      );
      final multiSeason = makeCandidate(
        ruleId: 'kazumi-plus.hongniu',
        id: '30',
        kind: MediaKind.tv,
        title: '庆余年',
        year: '2019',
        richMeta: const RichMediaMeta(hasExplicitSeasons: true),
      );
      expect(matcher.cluster([sUnmarked, s2, multiSeason]).length, 3);
    });

    test('enforces strict 4K-AV bidirectional CJK + English and exact year', () {
      final mac = makeCandidate(
        ruleId: 'kazumi-plus.iqiyi',
        id: '101',
        title: '沙丘2',
        year: '2024',
        richMeta: const RichMediaMeta(
          aliases: ['Dune: Part Two'],
          directors: ['丹尼斯·维伦纽瓦'],
        ),
      );
      final fourKavMatch = makeCandidate(
        ruleId: 'kazumi-plus.4kav',
        id: 'https://www.4k-av.com/movie/009163-dune-part-two',
        detailSource: 'https://www.4k-av.com/movie/009163-dune-part-two',
        title: '沙丘2',
        year: '2024',
      );
      final fourKavWrongYear = makeCandidate(
        ruleId: 'kazumi-plus.4kav',
        id: 'https://www.4k-av.com/movie/009163-dune-part-two-2023',
        detailSource: 'https://www.4k-av.com/movie/009163-dune-part-two',
        title: '沙丘2',
        year: '2023',
      );

      expect(matcher.cluster([mac, fourKavMatch]).length, 1);
      expect(matcher.cluster([mac, fourKavWrongYear]).length, 2);
    });

    test('splits completed TV shows when episode count diverges > 20%', () {
      final tvA = makeCandidate(
        ruleId: 'kazumi-plus.iqiyi',
        id: '1',
        kind: MediaKind.tv,
        title: '测试剧集名',
        year: '2024',
        richMeta: const RichMediaMeta(
          isCompleted: true,
          reportedEpisodeCount: 40,
        ),
      );
      final tvB = makeCandidate(
        ruleId: 'kazumi-plus.zy360',
        id: '2',
        kind: MediaKind.tv,
        title: '测试剧集名',
        year: '2024',
        richMeta: const RichMediaMeta(
          isCompleted: true,
          reportedEpisodeCount: 24,
        ),
      );
      expect(matcher.cluster([tvA, tvB]).length, 2);
    });
  });

  group('VodPayloadCache 3->1 reuse', () {
    test('reuses MacCMS ac=videolist payload for detail and playlist with 0 extra requests', () async {
      final jsonMap =
          jsonDecode(File('assets/plugins/iqiyi.json').readAsStringSync())
              as Map<String, dynamic>;
      final plugin = Plugin.fromJson(jsonMap);
      final cache = VodPayloadCache();
      final executor = _CountingExecutor([
        jsonEncode({
          'page': 1,
          'pagecount': 2,
          'list': [
            {
              'vod_id': 98765,
              'type_id': 10,
              'vod_name': '测试电影 &amp;amp;amp; 特别版',
              'vod_pic': 'https://img.example.com/poster.jpg',
              'vod_year': '2026–',
              'vod_area': '美国',
              'vod_remarks': 'HD中字',
              'vod_score': '9.0',
              'vod_douban_id': '35575567',
              'vod_douban_score': '0.0',
              'vod_director': '克里斯托弗·诺兰',
              'vod_actor': '演员甲,演员乙',
              'vod_sub': 'Test Movie',
              'vod_class': '科幻,动作',
              'vod_content': '<p>完整简介内容</p>',
              'vod_play_from': 'iqiyi',
              'vod_play_url': r'HD中字$https://cdn.example.com/1/index.m3u8',
            },
          ],
        }),
      ]);
      final provider = RuleMediaProvider(
        plugin,
        engine: RuleEngine(requestExecutor: executor, logFailures: false),
        payloadCache: cache,
      );

      final page = await provider.queryDiscover(MediaKind.movie);
      expect(executor.callCount, 1);
      expect(page.items.length, 1);
      final summary = page.items.single;
      expect(summary.title, '测试电影 & 特别版');
      expect(summary.year, '2026');
      // 伪 vod_score=9.0 已屏蔽，无有效豆瓣分时置空
      expect(summary.ratingText, '');

      // 详情与播放列表均直接命中 VodPayloadCache，零额外网络请求
      final detail = await provider.queryDetail(summary);
      final playlist = await provider.queryPlaylist(summary);
      expect(executor.callCount, 1);
      expect(detail.description, '完整简介内容');
      expect(detail.aliases, ['Test Movie']);
      expect(playlist.roads.length, 1);
      expect(playlist.roads.single.episodes.single.id, 'feature');
      expect(
        playlist.roads.single.episodes.single.url,
        'https://cdn.example.com/1/index.m3u8',
      );
      expect(cache.getRichMeta(summary.ref)?.doubanId, '35575567');
    });

    test('evicts LRU entries and expires entries past TTL', () {
      var clock = DateTime(2026, 1, 1, 12, 0, 0);
      final cache = VodPayloadCache(
        maxEntries: 2,
        ttl: const Duration(minutes: 15),
        now: () => clock,
      );
      CachedVodPayload entry(String id) {
        final ref = MediaRef.source(
          ruleId: 'r1',
          kind: MediaKind.movie,
          id: id,
        );
        return CachedVodPayload(
          ref: ref,
          summary: MediaSummary(ref: ref, title: id, detailSource: id),
          richMeta: RichMediaMeta.empty,
          cachedAt: clock,
        );
      }

      cache.put(entry('1'));
      cache.put(entry('2'));
      // Touch 1 so 2 becomes oldest
      expect(cache.get(entry('1').ref), isNotNull);
      cache.put(entry('3'));
      expect(cache.get(entry('2').ref), isNull);
      expect(cache.get(entry('1').ref), isNotNull);

      clock = clock.add(const Duration(minutes: 16));
      expect(cache.get(entry('1').ref), isNull);
    });
  });

  group('SourceTrafficGuard', () {
    test('enforces global & per-host concurrency and deduplicates in-flight GETs', () async {
      var constrained = false;
      final guard = SourceTrafficGuard(
        hostMinInterval: Duration.zero,
        maxPerHostConcurrency: 2,
        defaultGlobalConcurrency: 4,
        constrainedGlobalConcurrency: 2,
        isConstrainedResolver: () => constrained,
      );

      // 1. Concurrent identical GETs deduplicate
      var execCount = 0;
      final gate = Completer<String>();
      final f1 = guard.run<String>(
        url: 'https://a.example.com/api?t=1&pg=1',
        action: (_) {
          execCount++;
          return gate.future;
        },
      );
      final cancelA = CancelToken();
      final f2 = guard.run<String>(
        url: 'https://a.example.com/api?pg=1&t=1',
        cancelToken: cancelA,
        action: (_) {
          execCount++;
          return gate.future;
        },
      );
      expect(guard.deduplicatedHits, 1);

      // Cancelling f2 must not abort f1
      cancelA.cancel('caller2 cancelled');
      await expectLater(f2, throwsA(anything));
      gate.complete('ok');
      expect(await f1, 'ok');
      expect(execCount, 1);

      // 2. Constrained mode caps global concurrency to 2
      constrained = true;
      expect(guard.currentGlobalLimit, 2);
      var concurrent = 0;
      var maxConcurrent = 0;
      await Future.wait(
        List.generate(5, (i) {
          return guard.run<void>(
            url: 'https://host$i.example.com/vod',
            deduplicate: false,
            action: (_) async {
              concurrent++;
              if (concurrent > maxConcurrent) maxConcurrent = concurrent;
              await Future<void>.delayed(const Duration(milliseconds: 20));
              concurrent--;
            },
          );
        }),
      );
      expect(maxConcurrent, lessThanOrEqualTo(2));
    });

    test('re-entrant run calls on the same guard do not deadlock when slots are saturated', () async {
      final guard = SourceTrafficGuard(
        hostMinInterval: Duration.zero,
        maxPerHostConcurrency: 2,
        defaultGlobalConcurrency: 2,
        constrainedGlobalConcurrency: 2,
        isConstrainedResolver: () => false,
      );

      final results = await Future.wait(
        List.generate(6, (i) {
          final url = 'https://source$i.example.com/api';
          return guard.run<String>(
            url: url,
            deduplicate: true,
            action: (_) => guard.run<String>(
              url: '$url/inner',
              deduplicate: true,
              action: (_) async {
                await Future<void>.delayed(const Duration(milliseconds: 10));
                return 'ok-$i';
              },
            ),
          );
        }),
      ).timeout(const Duration(seconds: 2));

      expect(results, List.generate(6, (i) => 'ok-$i'));
      expect(guard.activeGlobalRequests, 0);
    });

    test('re-entrant run bypasses queued in-flight deduplication to prevent deadlock', () async {
      final guard = SourceTrafficGuard(
        hostMinInterval: Duration.zero,
        maxPerHostConcurrency: 2,
        defaultGlobalConcurrency: 1,
        constrainedGlobalConcurrency: 1,
        isConstrainedResolver: () => false,
      );

      final outerStarted = Completer<void>();
      final queuedStarted = Completer<void>();

      final outer = guard.run<String>(
        url: 'https://outer.example.com/start',
        deduplicate: false,
        action: (_) async {
          outerStarted.complete();
          await queuedStarted.future;
          // 此时已有外部调用排队等待相同 key，重入调用必须绕过单飞等待直接执行
          return guard.run<String>(
            url: 'https://shared.example.com/vod',
            deduplicate: true,
            action: (_) async => 'reentrant-ok',
          );
        },
      );

      await outerStarted.future;
      final queued = guard.run<String>(
        url: 'https://shared.example.com/vod',
        deduplicate: true,
        action: (_) async => 'queued-ok',
      );
      queuedStarted.complete();

      final both = await Future.wait([outer, queued]).timeout(
        const Duration(seconds: 2),
      );
      expect(both, ['reentrant-ok', 'queued-ok']);
      expect(guard.activeGlobalRequests, 0);
    });
  });

  group('Bilingual Audio Variant & Fan-out', () {
    test('detects dub variants with vod_lang and prevents bilingual false splitting', () {
      // 欧美影片 + vod_lang="国语" 应识别为国语配音
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '沙丘2',
          statusText: 'HD',
          region: '美国',
          language: '国语',
        ),
        AudioDubVariant.mandarinDub,
      );
      // 国产剧 + vod_lang="国语" 保持原声不误分裂
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '庆余年',
          statusText: 'HD',
          region: '中国大陆',
          language: '国语',
        ),
        AudioDubVariant.original,
      );
      // 非英语原生地区 + vod_lang="英语" 识别为英语配音
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '流浪地球2',
          statusText: 'HD',
          region: '中国大陆',
          language: '英语',
        ),
        AudioDubVariant.englishDub,
      );
      // 双语混写不强拆
      expect(
        MediaTextNormalizer.detectDubVariant(
          title: '沙丘2',
          statusText: 'HD',
          region: '美国',
          language: '国语/英语',
        ),
        AudioDubVariant.original,
      );
    });

    test('infers audio language without misreading subtitles or title words', () {
      expect(
        MediaTextNormalizer.inferAudioLanguage(
          dubVariant: AudioDubVariant.original,
          title: '沙丘2',
          statusText: 'HD中字',
          region: '美国',
        ),
        AudioTrackLanguage.english,
      );
      expect(
        MediaTextNormalizer.inferAudioLanguage(
          dubVariant: AudioDubVariant.mandarinDub,
          title: '沙丘2(国语)',
          statusText: 'HD',
          region: '美国',
        ),
        AudioTrackLanguage.chinese,
      );
      // 正文片名含"英文"不误判为英文原声
      expect(
        MediaTextNormalizer.inferAudioLanguage(
          dubVariant: AudioDubVariant.original,
          title: '英文老师',
          statusText: 'HD',
          region: '中国大陆',
        ),
        AudioTrackLanguage.chinese,
      );
      // 模糊/缺失地区诚实返回 null
      expect(
        MediaTextNormalizer.inferAudioLanguage(
          dubVariant: AudioDubVariant.original,
          title: '未知纪录片',
          statusText: 'HD中字',
          region: '加拿大',
        ),
        isNull,
      );

      expect(
        MediaTextNormalizer.detectRoadOrEpisodeLanguage('国语m3u8'),
        AudioTrackLanguage.chinese,
      );
      expect(
        MediaTextNormalizer.detectRoadOrEpisodeLanguage('英语线路'),
        AudioTrackLanguage.english,
      );
      expect(
        MediaTextNormalizer.detectRoadOrEpisodeLanguage('HD中字'),
        isNull,
      );
      expect(
        MediaTextNormalizer.displayDubVariantLabel(
          AudioDubVariant.original,
          inferredLanguage: AudioTrackLanguage.english,
        ),
        '英文原声',
      );
      expect(
        MediaTextNormalizer.displayDubVariantLabel(AudioDubVariant.mandarinDub),
        '中文（国语）',
      );
    });

    test('enrichWorkCluster discovers same-source bilingual siblings and respects sports boundary', () async {
      final cache = VodPayloadCache();
      final health = SourceHealthRepository(clock: () => DateTime(2026, 12, 3));
      final scoring = SourceScoringEngine(healthRepository: health);

      final moviePlugin = Plugin.fromJson({
        'api': '1',
        'type': 'movie',
        'name': '测试影视源',
        'version': '1.0',
        'ruleId': 'kazumi-plus.test-bilingual',
        'plusSchemaVersion': 1,
        'supportedMediaTypes': ['movie'],
        'baseURL': 'https://bilingual.example.com',
        'searchURL': 'https://bilingual.example.com/search?wd=@keyword',
        'searchList': '',
        'searchName': '',
        'searchResult': '',
        'chapterRoads': '',
        'chapterResult': '',
      });

      final origRef = MediaRef.source(
        ruleId: 'kazumi-plus.test-bilingual',
        kind: MediaKind.movie,
        id: '101',
      );
      final dubRef = MediaRef.source(
        ruleId: 'kazumi-plus.test-bilingual',
        kind: MediaKind.movie,
        id: '102',
      );
      final origSummary = MediaSummary(
        ref: origRef,
        title: '沙丘2',
        detailSource: '101',
        sourceName: '测试影视源',
        year: '2024',
        region: '美国',
        statusText: 'HD中字',
      );
      final dubSummary = MediaSummary(
        ref: dubRef,
        title: '沙丘2(国语)',
        detailSource: '102',
        sourceName: '测试影视源',
        year: '2024',
        region: '美国',
        statusText: 'HD国语',
      );
      cache.put(
        CachedVodPayload(
          ref: origRef,
          summary: origSummary,
          richMeta: const RichMediaMeta(
            doubanId: '35575567',
            dubVariant: AudioDubVariant.original,
            language: '英语',
          ),
          cachedAt: DateTime(2026, 12, 3),
        ),
      );
      cache.put(
        CachedVodPayload(
          ref: dubRef,
          summary: dubSummary,
          richMeta: const RichMediaMeta(
            doubanId: '35575567',
            dubVariant: AudioDubVariant.mandarinDub,
            language: '国语',
          ),
          cachedAt: DateTime(2026, 12, 3),
        ),
      );

      final movieProvider = _FanoutStubProvider(
        plugin: moviePlugin,
        supportedKinds: const [MediaKind.movie],
        searchResults: [origSummary, dubSummary],
      );
      final fanOut = SourceFanOutService(
        catalog: _FanoutStubCatalog([movieProvider]),
        healthRepository: health,
        scoringEngine: scoring,
        payloadCache: cache,
      );

      // 从配音副簇出发补源，也应补全同源站原声兄弟簇并保留当前配音簇为顶层
      final dubSeed = fanOut.seedClusterFromSummary(dubSummary);
      final enriched = await fanOut.enrichWorkCluster(seedCluster: dubSeed);
      expect(movieProvider.searchCalls, 1);
      expect(enriched.dubVariant, AudioDubVariant.mandarinDub);
      expect(enriched.siblingDubClusters.length, 1);
      expect(
        enriched.siblingDubClusters.single.dubVariant,
        AudioDubVariant.original,
      );
      expect(enriched.siblingDubClusters.single.candidates.single.refKey, origRef.key);

      // 体育精选来源已有同 ruleId 时不得越界再次补搜
      final sportsPlugin = Plugin.fromJson({
        'api': '9',
        'type': 'sports',
        'name': '体育精选',
        'version': '1.0',
        'ruleId': 'kazumi-plus.sports-curated',
        'plusSchemaVersion': 1,
        'supportedMediaTypes': ['sports'],
        'baseURL': 'https://sports.example.com',
        'searchURL': '',
        'searchList': '',
        'searchName': '',
        'searchResult': '',
        'chapterRoads': '',
        'chapterResult': '',
        'catalog': {
          'channels': {
            'sports': {
              'categoryIds': ['24'],
              'defaultCategoryId': '24',
              'curatedWorks': {
                '52104': ['F1'],
              },
              'categories': {
                'mode': 'api',
                'request': {'method': 'GET', 'url': 'https://sports.example.com'},
                'listPath': r'$.class[*]',
                'fields': {'id': r'$.id', 'name': r'$.name'},
              },
              'discover': {
                'mode': 'api',
                'request': {'method': 'GET', 'url': 'https://sports.example.com'},
                'listPath': r'$.list[*]',
                'fields': {'id': r'$.id', 'title': r'$.title', 'source': r'$.id', 'categoryId': r'$.cid'},
              },
              'search': {
                'mode': 'api',
                'request': {'method': 'GET', 'url': 'https://sports.example.com'},
                'listPath': r'$.list[*]',
                'fields': {'id': r'$.id', 'title': r'$.title', 'source': r'$.id', 'categoryId': r'$.cid'},
              },
              'detail': {
                'mode': 'api',
                'request': {'method': 'GET', 'url': 'https://sports.example.com'},
                'listPath': r'$.list[*]',
                'fields': {'id': r'$.id', 'title': r'$.title', 'source': r'$.id', 'categoryId': r'$.cid'},
              },
            },
          },
        },
      });
      final sportsProvider = _FanoutStubProvider(
        plugin: sportsPlugin,
        supportedKinds: const [MediaKind.sports],
        searchResults: const [],
      );
      final sportsFanOut = SourceFanOutService(
        catalog: _FanoutStubCatalog([sportsProvider]),
        healthRepository: health,
        scoringEngine: scoring,
        payloadCache: cache,
      );
      final sportsSeed = sportsFanOut.seedClusterFromSummary(
        MediaSummary(
          ref: MediaRef.source(
            ruleId: 'kazumi-plus.sports-curated',
            kind: MediaKind.sports,
            id: '52104',
          ),
          title: '一级方程式：疾速争胜',
          detailSource: '52104',
          region: '英国',
        ),
      );
      await sportsFanOut.enrichWorkCluster(seedCluster: sportsSeed);
      expect(sportsProvider.searchCalls, 0);
    });
  });
}

class _FanoutStubProvider implements MediaProvider {
  _FanoutStubProvider({
    required this.plugin,
    required this.supportedKinds,
    required this.searchResults,
  });

  @override
  final Plugin plugin;
  @override
  String get ruleId => plugin.ruleId;
  @override
  final List<MediaKind> supportedKinds;

  final List<MediaSummary> searchResults;
  int searchCalls = 0;

  @override
  Future<List<MediaCategory>> queryCategories(
    MediaKind kind, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<MediaPage> queryDiscover(
    MediaKind kind, {
    String? categoryId,
    MediaSort? sort,
    int page = 1,
    CancelToken? cancelToken,
  }) async => const MediaPage(items: [], page: 1, hasMore: false);

  @override
  Future<MediaPage> searchMedia(
    MediaKind kind,
    String keyword, {
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    searchCalls++;
    return MediaPage(items: searchResults, page: page, hasMore: false);
  }

  @override
  Future<MediaDetail> queryDetail(
    MediaSummary item, {
    CancelToken? cancelToken,
  }) async => MediaDetail(summary: item);

  @override
  Future<SourcePlaylist> queryPlaylist(
    MediaSummary item, {
    MediaSeason? season,
    CancelToken? cancelToken,
  }) async => const SourcePlaylist(roads: []);
}

class _FanoutStubCatalog implements MediaCatalogService {
  _FanoutStubCatalog(this._providers);
  final List<MediaProvider> _providers;

  @override
  List<MediaProvider> providersFor(MediaKind kind) =>
      _providers.where((p) => p.supportedKinds.contains(kind)).toList();

  @override
  MediaProvider? providerById(String ruleId) =>
      _providers.where((p) => p.ruleId == ruleId).firstOrNull;
}

class _CountingExecutor implements RuleRequestExecutor {
  _CountingExecutor(this._responses);

  final List<String> _responses;
  int callCount = 0;

  @override
  Future<String> execute(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    CancelToken? cancelToken,
  }) async {
    callCount++;
    return _responses.removeAt(0);
  }
}
