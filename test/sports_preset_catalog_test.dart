import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/media/source_detail_page.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/services/media/federated_catalog_coordinator.dart';
import 'package:kazumi/services/media/media_catalog.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:kazumi/services/media/source_fanout_service.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:kazumi/services/media/source_scoring_engine.dart';
import 'package:kazumi/services/media/vod_payload_cache.dart';
import 'package:kazumi/services/plugin/api_rule_engine.dart';

// 按来源保存抽查条目的编号、分类、标题、播放项数和题材。媒体 URL 仅用于离线测试。
const _rows = {
  'modu': [
    (52104, 24, '一级方程式：疾速争胜第七季', 10, 'f1'),
    (32946, 24, '救赎之队：2008美国男篮奥运梦', 1, 'basketball'),
    (80783, 24, '体坛秘史：棋逢敌手', 1, 'general_sports'),
    (73054, 24, '体坛秘史：恶魔交易', 1, 'general_sports'),
    (55675, 24, '体坛秘史：肝王', 1, 'general_sports'),
    (28966, 24, '体坛秘史：美洲杯世纪之战', 1, 'general_sports'),
    (25909, 24, '体坛秘史：暗号大盗', 1, 'general_sports'),
    (22548, 24, '体坛秘史：传奇四分卫命案', 1, 'general_sports'),
  ],
  'zy360': [
    (88303, 27, '体坛秘史：奥本山宫殿斗殴', 1, 'basketball'),
    (92177, 37, '一级方程式：疾速争胜第八季', 8, 'f1'),
  ],
  'iqiyi': [
    (32690, 24, '舒马赫', 1, 'f1'),
    (76316, 24, '体坛秘史：监狱拓荒者', 1, 'basketball'),
    (50705, 24, '体坛秘史：枪狂后卫', 1, 'basketball'),
  ],
  'hongniu': [
    (195761, 19, '舒马赫1994：传奇诞生', 1, 'f1'),
    (119238, 19, '先发五虎 第二季', 8, 'basketball'),
    (72500, 19, '比尔·拉塞尔：传奇中锋', 2, 'basketball'),
  ],
  'ikun': [
    (36601, 20, '一级方程式：疾速争胜第一季', 10, 'f1'),
    (36597, 20, '一级方程式：疾速争胜第二季', 10, 'f1'),
    (36598, 20, '一级方程式：疾速争胜第三季', 10, 'f1'),
    (41705, 20, '一级方程式：疾速争胜第四季', 10, 'f1'),
    (46923, 20, '一级方程式：疾速争胜第五季', 10, 'f1'),
    (53000, 20, '一级方程式：疾速争胜第六季', 10, 'f1'),
    (60809, 20, '先发五虎', 10, 'basketball'),
    (49129, 20, '斯蒂芬·库里：不容小觑', 1, 'basketball'),
    (66880, 20, '体坛秘史：AND1的兴衰', 1, 'basketball'),
    (52959, 20, '梅西的世界杯：传奇崛起', 4, 'football'),
    (50121, 20, '梅西降临：美国足球新时代', 6, 'football'),
    (49995, 20, '贝克汉姆', 4, 'football'),
    (45999, 20, '破发点：大满贯之路', 10, 'tennis'),
    (51683, 20, '破发点：大满贯之路第二季', 6, 'tennis'),
    (48643, 20, '环法自行车赛：逆风飞驰', 8, 'general_sports'),
    (64413, 20, '环法自行车赛：逆风飞驰第三季', 8, 'general_sports'),
    (29039, 20, '徒手攀岩', 1, 'general_sports'),
  ],
  'jinying': [
    (44073, 16, '最后的舞动', 10, 'basketball'),
    (54780, 16, '扬尼斯：传奇之旅', 1, 'basketball'),
    (46826, 16, '欢迎来到雷克瑟姆 第一季', 18, 'football'),
    (46729, 16, '欢迎来到雷克瑟姆 第二季', 15, 'football'),
    (59359, 16, '欢迎来到雷克瑟姆 第三季', 8, 'football'),
    (38227, 16, '内马尔：完美乱局', 3, 'football'),
    (39847, 16, '马拉多纳', 1, 'football'),
    (60614, 16, '费德勒 最后的12天', 1, 'tennis'),
    (78182, 16, '卡洛斯·阿尔卡拉斯：我的网球之道', 3, 'tennis'),
    (60201, 16, '环法自行车赛：逆风飞驰 第二季', 8, 'general_sports'),
    (54904, 16, '全力挥杆：高尔夫大满贯之路 第二季', 8, 'general_sports'),
    (45293, 16, '四分卫 第一季', 8, 'general_sports'),
    (82583, 16, '四分卫 第二季', 7, 'general_sports'),
    (3759, 16, '征服14座高峰：凡事皆可能', 1, 'general_sports'),
    (5942, 16, '体坛秘史：冰上曲棍球的罪与罚', 1, 'general_sports'),
  ],
  'ruyi': [
    (73955, 20, '体坛秘史：拉玛·奥多姆的生死边缘', 1, 'basketball'),
    (10252, 20, '菲戈往事：改变足坛的世纪转会', 1, 'football'),
    (44735, 20, '小维尼修斯：足坛新星成名传', 1, 'football'),
    (77672, 20, '体坛秘史：英国篇：利物浦的伊斯坦布尔奇迹', 1, 'football'),
    (77191, 20, '体坛秘史：英国篇：英超传奇杰米·瓦尔迪', 1, 'football'),
    (78168, 20, '体坛秘史：英国篇：维尼·琼斯', 1, 'football'),
    (13957, 20, '体坛秘史：金牌门将vs 美国足协', 1, 'football'),
    (7024, 28, '贝克汉姆：拯救我们的球队', 4, 'football'),
    (21968, 20, '体坛秘史：人生破发点', 1, 'tennis'),
    (13441, 20, '体坛秘史：凯特琳·詹纳', 1, 'general_sports'),
    (45613, 20, '体坛秘史：跌落神坛的明星四分卫', 1, 'general_sports'),
  ],
  'zuida': [
    (3576, 20, '永远的车神', 1, 'f1'),
    (3577, 20, '法拉利：不朽的竞速', 1, 'f1'),
    (81160, 20, '维修站的历史：两秒发车', 1, 'f1'),
    (84503, 20, '卡特效应', 1, 'basketball'),
    (62108, 20, '圣昆廷监狱篮球队', 1, 'basketball'),
    (3607, 20, '最后机会大学：篮球', 1, 'basketball'),
    (65477, 20, '体坛秘史：黑哨行动', 1, 'basketball'),
    (125408, 20, '欢迎来到雷克瑟姆 第五季', 7, 'football'),
    (67945, 20, '齐心协力：三冠王', 6, 'football'),
    (3552, 20, '皇家马德里：直到终点', 1, 'football'),
    (3716, 20, '孤注一掷：阿森纳', 1, 'football'),
    (81556, 20, 'LALIGA：西甲全纪录', 8, 'football'),
    (65540, 20, '球王贝利：巴西足球传奇', 1, 'football'),
    (86349, 20, '天才之击', 1, 'tennis'),
    (128117, 20, '四分卫 第三季', 7, 'general_sports'),
    (80847, 20, '外接手', 8, 'general_sports'),
    (63678, 20, '传奇之师：新英格兰爱国者', 8, 'general_sports'),
    (81892, 20, '西蒙·拜尔斯：再战奥运', 2, 'general_sports'),
    (55296, 20, '大谷翔平：超越梦想', 1, 'general_sports'),
    (62667, 20, '纳斯卡：全速狂飙', 5, 'general_sports'),
  ],
};

List<(String, String)> _expectedWorks(String topic) => [
  for (final entry in _rows.entries)
    for (final row in entry.value)
      if (topic == 'all' || row.$5 == topic)
        ('kazumi-plus.${entry.key}-sports', '${row.$1}'),
];

class _Catalog implements MediaCatalogService {
  _Catalog(this.providers);
  final List<RuleMediaProvider> providers;
  @override
  List<MediaProvider> providersFor(MediaKind kind) =>
      providers.where((p) => p.supportedKinds.contains(kind)).toList();
  @override
  MediaProvider? providerById(String id) =>
      providers.where((p) => p.ruleId == id).firstOrNull;
}

class _SampleExecutor implements RuleRequestExecutor {
  _SampleExecutor([this.source = 'modu']);
  final String source;

  @override
  Future<String> execute(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    CancelToken? cancelToken,
  }) async {
    final ids = (request.query['ids'] as String).split(',');
    expect(request.query['ac'], 'videolist');
    final expectedUrl = switch (source) {
      'hongniu' => '${config.baseUrl}/api.php/provide/vod/from/hnm3u8/',
      'ikun' => '${config.baseUrl}/api.php/provide/vod/from/ikm3u8/',
      'jinying' => '${config.baseUrl}/provide/vod/from/jinyingm3u8/',
      'ruyi' => '${config.baseUrl}/api.php/provide/vod/from/rym3u8/',
      'zuida' => '${config.baseUrl}/api.php/provide/vod/from/zuidam3u8/',
      _ => '${config.baseUrl}/api.php/provide/vod/',
    };
    expect(request.url, expectedUrl);
    return jsonEncode({
      'list': [
        for (final (id, category, title, count, _) in _rows[source]!)
          if (ids.contains('$id'))
            {
              'vod_id': id,
              'type_id': category,
              'vod_name': title,
              // 这两个赛季可能拿到相同的系列级豆瓣编号。
              if (id == 52104 || id == 92177) 'vod_douban_id': 1234567,
              if (count == 1) 'vod_remarks': '正片',
              'vod_play_from': 'source',
              'vod_play_url': [
                for (var n = 1; n <= count; n++)
                  '${count == 1 && id != 32690 ? '正片' : '第${n.toString().padLeft(2, '0')}集'}\$https://media.invalid/$source/$id/$n.m3u8',
              ].join('#'),
            },
      ],
    });
  }
}

class _UnusedDownloads extends Fake implements DownloadController {}

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.directory);
  final Directory directory;
  @override
  Future<String> getApplicationSupportPath() async => directory.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('随包精选从放映室题材和聚合搜索进入正确的作品、季及正片', () async {
    final cache = VodPayloadCache();
    final health = SourceHealthRepository();
    final scoring = SourceScoringEngine(healthRepository: health);
    final catalog = _Catalog([
      for (final source in _rows.keys)
        RuleMediaProvider(
          Plugin.fromJson(
            jsonDecode(
                  File('assets/plugins/$source-sports.json').readAsStringSync(),
                )
                as Map<String, dynamic>,
          ),
          engine: RuleEngine(
            requestExecutor: _SampleExecutor(source),
            logFailures: false,
          ),
          payloadCache: cache,
        ),
    ]);
    for (final p in catalog.providers) {
      health.recordSuccess(
        pluginIdentityKey: SourceHealthRepository.pluginIdentityKey(p.plugin),
        kind: MediaKind.sports,
        verifiedProfile: VerifiedStreamProfile(
          width: 3840,
          height: 2160,
          provenance: StreamProfileProvenance.mpvTrackList,
          verifiedAt: DateTime(2026),
        ),
      );
    }
    final browser = FederatedCatalogCoordinator(
      catalog: catalog,
      healthRepository: health,
      scoringEngine: scoring,
      payloadCache: cache,
    );
    for (final category in [
      'all',
      'f1',
      'basketball',
      'football',
      'tennis',
      'general_sports',
    ]) {
      final expected = _expectedWorks(category);
      final page = await browser.loadFederatedPage(
        kind: MediaKind.sports,
        category: SemanticMediaCategory.byId(MediaKind.sports, category),
        page: 1,
      );
      expect(page.hasMore, isFalse);
      expect(
        page.clusters.map((cluster) => cluster.clusterKey).toSet(),
        hasLength(expected.length),
      );
      expect(
        page.clusters.map((c) {
          final ref = c.candidates.single.summary.ref;
          return (ref.ruleId, ref.id);
        }),
        unorderedEquals(expected),
      );
      for (final cluster in page.clusters) {
        final candidate = cluster.candidates.single;
        expect(candidate.streamProfile, isNull, reason: '不显示由其他作品借来的 4K 徽章');
        final item = candidate.summary;
        expect(item.ref.kind, MediaKind.sports);
        final provider = catalog.providerById(item.ref.ruleId)!;
        final detail = await provider.queryDetail(item);
        expect(detail.summary.ref, item.ref);
        expect(detail.seasons, isEmpty);
        final road = (await provider.queryPlaylist(item)).roads.single;
        final source = _rows.keys.singleWhere(
          (s) => 'kazumi-plus.$s-sports' == item.ref.ruleId,
        );
        final row = _rows[source]!.singleWhere((r) => '${r.$1}' == item.ref.id);
        expect(road.episodes.length, row.$4);
        // 《舒马赫》的唯一播放项由源站明确标作「第01集」。
        final feature = row.$4 == 1 && row.$1 != 32690;
        expect(road.episodes.first.id, feature ? 'feature' : 'episode:1');
      }
    }
    final search = SourceFanOutService(
      catalog: catalog,
      healthRepository: health,
      scoringEngine: scoring,
      payloadCache: cache,
    );
    final nba = await search.searchClustered(
      kind: MediaKind.sports,
      keyword: 'nba',
    );
    expect(
      nba.clusters.map((c) {
        final ref = c.candidates.single.summary.ref;
        return (ref.ruleId, ref.id);
      }),
      unorderedEquals(_expectedWorks('basketball')),
    );
    expect(
      nba.clusters.every((c) => c.candidates.single.streamProfile == null),
      isTrue,
    );

    final messi = await search.searchClustered(
      kind: MediaKind.sports,
      keyword: '梅西',
    );
    expect(
      messi.clusters.map((c) => c.candidates.single.summary.ref.id),
      unorderedEquals(['52959', '50121']),
    );
    final federer = await search.searchClustered(
      kind: MediaKind.sports,
      keyword: '费德勒',
    );
    expect(
      federer.clusters.map((c) => c.candidates.single.summary.ref.id),
      unorderedEquals(['60614', '86349']),
    );
    final tour = await search.searchClustered(
      kind: MediaKind.sports,
      keyword: '环法',
    );
    expect(
      tour.clusters.map((c) => c.candidates.single.summary.ref.id),
      unorderedEquals(['48643', '60201', '64413']),
    );

    for (final provider in catalog.providers) {
      health.recordFailure(
        pluginIdentityKey: provider.ruleId,
        kind: MediaKind.sports,
        failureKind: SourceFailureKind.captchaRequired,
      );
    }
    expect(browser.selectAnchors(MediaKind.sports), isEmpty);
  });

  test('题材入口支持仅含 NBA 标签或仅含一级方程式片名的作品', () async {
    final rule = jsonDecode(
      File('assets/plugins/modu-sports.json').readAsStringSync(),
    );
    rule['catalog']['channels']['sports']['curatedWorks'] = {
      '52104': [],
      '32946': ['nBa'],
    };
    final provider = RuleMediaProvider(
      Plugin.fromJson(rule),
      engine: RuleEngine(
        requestExecutor: _SampleExecutor(),
        logFailures: false,
      ),
      payloadCache: VodPayloadCache(),
    );
    final browser = FederatedCatalogCoordinator(
      catalog: _Catalog([provider]),
      healthRepository: SourceHealthRepository(),
    );
    for (final (topic, id) in [('f1', '52104'), ('basketball', '32946')]) {
      final page = await browser.loadFederatedPage(
        kind: MediaKind.sports,
        category: SemanticMediaCategory.byId(MediaKind.sports, topic),
        page: 1,
      );
      expect(page.clusters.single.candidates.single.summary.ref.id, id);
    }
  });

  group('从片单进入精选作品详情', () {
    late Directory temp;
    late PathProviderPlatform originalPaths;
    final library = SourceMediaLibrary.instance;
    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('sports-detail-test-');
      originalPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPaths(temp);
      Hive.init(temp.path);
      await GStorage.init();
      // 详情页会异步写作品分组。使用内存盒，使 Widget 测试的虚拟时钟可收束该写入。
      await Hive.openBox<String>(
        SourceMediaLibrary.workLinksBoxName,
        bytes: Uint8List(0),
      );
      await library.init();
    });
    tearDownAll(() async {
      await library.resetForTesting();
      await Hive.close();
      PathProviderPlatform.instance = originalPaths;
      await temp.delete(recursive: true);
    });

    testWidgets('作品移出精选后保留片单，同时禁用旧缓存中的播放入口', (tester) async {
      final raw = jsonDecode(
        File('assets/plugins/modu-sports.json').readAsStringSync(),
      );
      RuleMediaProvider provider() => RuleMediaProvider(
        Plugin.fromJson(raw),
        engine: RuleEngine(
          requestExecutor: _SampleExecutor(),
          logFailures: false,
        ),
      );
      final old = provider();
      final item = (await old.queryDiscover(
        MediaKind.sports,
      )).items.firstWhere((s) => s.ref.id == '52104');
      await tester.runAsync(() => library.setCollection(item));
      expect(VodPayloadCache.instance.get(item.ref)?.playlist, isNotNull);
      raw['catalog']['channels']['sports']['curatedWorks'].remove('52104');
      final catalog = _Catalog([provider()]);
      await tester.pumpWidget(
        ModularApp(
          module: createModule(
            register: (binds) => binds
              ..addInstance<MediaCatalogService>(catalog)
              ..addInstance<DownloadController>(_UnusedDownloads()),
          ),
          child: MaterialApp(home: SourceDetailPage(media: item)),
        ),
      );
      await tester.pumpAndSettle();
      expect(library.isCollected(item.ref), isTrue);
      final play = find.widgetWithIcon(FilledButton, Icons.play_arrow_rounded);
      expect(tester.widget<FilledButton>(play).onPressed, isNull);
      expect(find.textContaining('无法获取当前片源资料或播放列表'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
