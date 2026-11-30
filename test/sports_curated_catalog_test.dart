import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/plugins/catalog_rule_config.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:kazumi/services/media/vod_payload_cache.dart';
import 'package:kazumi/services/plugin/rule_engine.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart';

const _kind = MediaKind.sports;
const _works = {
  '101': ['F1', '赛车'],
  'hoops-2': ['NBA', '篮球'],
};

void main() {
  group('精选规则配置', () {
    test('缺省不写字段；站内编号和标签可往返 JSON', () {
      final ordinary = CatalogChannel.fromJson(_channel(curated: false));
      expect(ordinary.curatedWorks, isNull);
      expect(ordinary.toJson().containsKey('curatedWorks'), isFalse);
      final saved = CatalogChannel.fromJson(_channel()).toJson();
      expect(
        CatalogChannel.fromJson(jsonDecode(jsonEncode(saved))).curatedWorks,
        _works,
      );
      expect(
        CatalogChannel.fromJson({
          'curatedWorks': {'any-id': []},
        }).curatedWorks,
        {'any-id': []},
      );
    });

    test('显式 null、空表和错误编号/标签类型不能退成全站目录', () {
      for (final bad in <Object?>[
        null,
        [],
        '',
        {},
        {'': []},
        {'a,b': []},
        {123: []},
        {'101': 'F1'},
        {'101': null},
        {
          '101': [7],
        },
        {
          '101': [' '],
        },
      ]) {
        expect(
          () => CatalogChannel.fromJson({'curatedWorks': bad}),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });

    test('精选操作必须是无分页 API 且有独立声明的 id', () {
      for (final key in ['discover', 'search', 'detail']) {
        final xpath = _channel();
        xpath[key]['mode'] = 'xpath';
        expect(_rule(xpath).validateCatalog, throwsFormatException);
        final paged = _channel();
        paged[key]['totalPagesPath'] = r'$.pagecount';
        expect(_rule(paged).validateCatalog, throwsFormatException);
        final noId = _channel();
        noId[key]['fields'].remove('id');
        expect(_rule(noId).validateCatalog, throwsFormatException);
      }
    });
  });

  group('真实 RuleMediaProvider 的精选目录', () {
    late _Executor executor;
    late VodPayloadCache cache;
    late RuleMediaProvider provider;
    setUp(() {
      executor = _Executor((_) => _mixedRows());
      cache = VodPayloadCache();
      provider = _provider(executor, cache: cache);
    });

    test('编号和分类取交集：缺省合并 27/37，显式分类才进一步过滤', () async {
      final page = await provider.queryDiscover(_kind);
      expect(page.items.map((item) => item.ref.id), _works.keys);
      expect(page.items.map((item) => item.detailSource), _works.keys);
      expect(page.hasMore, isFalse);
      expect(
        (await provider.queryDiscover(
          _kind,
          categoryId: '37',
        )).items.single.ref.id,
        'hoops-2',
      );
      expect(cache.get(_item('outside').ref), isNull);
      expect(
        executor.requests.map((r) => r.query),
        everyElement({'ac': 'videolist', 'ids': '101,hoops-2'}),
      );
      await expectLater(
        provider.queryDiscover(_kind, categoryId: '99'),
        throwsFormatException,
      );
      expect(executor.requests, hasLength(2));
    });

    test('按源标题、映射或 MacCMS 别名、规则标签过滤；关键词不发往源站', () async {
      for (final query in {
        'f1': '101',
        ' 赛车 ': '101',
        'grand PRIX': '101',
        'moNaCo': '101',
        'finals': 'hoops-2',
        'nBa': 'hoops-2',
      }.entries) {
        final page = await provider.searchMedia(_kind, query.key);
        expect(page.items.single.ref.id, query.value);
        expect(page.items.single.detailSource, query.value);
        expect(page.hasMore, isFalse);
      }
      expect((await provider.searchMedia(_kind, 'outside')).items, isEmpty);
      expect(executor.requests, hasLength(7));
      expect(
        executor.requests.map((r) => r.query),
        everyElement({'ac': 'videolist', 'ids': '101,hoops-2'}),
      );
    });

    test('非第一页以及空搜索不请求', () async {
      for (final page in [0, 2, 99]) {
        for (final result in [
          await provider.queryDiscover(_kind, page: page),
          await provider.searchMedia(_kind, 'NBA', page: page),
        ]) {
          expect(result.page, page);
          expect(result.items, isEmpty);
          expect(result.hasMore, isFalse);
        }
      }
      expect((await provider.searchMedia(_kind, '  ')).items, isEmpty);
      expect(executor.requests, isEmpty);
    });

    test('完整载荷复用；预缓存后也不能伪造编号或详情入口', () async {
      final items = (await provider.queryDiscover(_kind)).items;
      final valid = await provider.queryDetail(items.first);
      expect(valid.summary.title, 'Grand Prix');
      final feature = (await provider.queryPlaylist(
        items.first,
      )).roads.single.episodes.single;
      expect(feature.id, 'feature');
      expect(feature.url, 'https://media.invalid/race');
      final episode = (await provider.queryPlaylist(
        items.last,
      )).roads.single.episodes.single;
      expect(episode.id, 'episode:3');
      expect(episode.title, '第03集');
      for (final fake in [
        _item('outside'),
        _item('101', source: 'hoops-2'),
        _item('101', source: 'outside'),
      ]) {
        await expectLater(provider.queryDetail(fake), throwsFormatException);
        await expectLater(provider.queryPlaylist(fake), throwsFormatException);
      }
      expect(executor.requests, hasLength(1));
    });
  });

  test('拒绝布尔、列表或缺失 id/source，即使字符串化后恰好在表内', () async {
    final channel = _channel()
      ..['curatedWorks'] = {'true': [], '[101]': [], '101': []};
    final executor = _Executor(
      (_) => [
        _row(true, 'bad'),
        _row('true', 'bad')..['source'] = true,
        _row([101], 'bad'),
        _row('101', 'no id')..remove('vod_id'),
        _row('101', 'no source')..remove('source'),
        _row(101, 'valid')..['source'] = '101',
      ],
    );
    expect(
      (await _provider(
        executor,
        channel: channel,
      ).queryDiscover(_kind)).items.single.title,
      'valid',
    );
  });

  test('预缓存用详情映射重新核对编号、入口和分类，不采用其它作品的线路', () async {
    final channel = _channel();
    channel['detail']['fields'].addAll({
      'id': r'$.detailId',
      'source': r'$.detailSource',
      'categoryId': r'$.detailType',
    });
    final executor = _Executor(
      (request) => request.url.endsWith('/detail')
          ? [
              _row(101, '真详情', play: r'正片$https://media.invalid/verified')
                ..addAll({
                  'detailId': 101,
                  'detailSource': '101',
                  'detailType': 27,
                }),
            ]
          : [
              for (final identity in [
                {
                  'detailId': 'hoops-2',
                  'detailSource': 'hoops-2',
                  'detailType': 27,
                },
                {'detailId': 101, 'detailSource': 'hoops-2', 'detailType': 27},
                {'detailId': 101, 'detailSource': '101', 'detailType': 99},
              ])
                _row(101, '候选行', play: r'正片$https://media.invalid/wrong')
                  ..addAll(identity),
            ],
    );
    final cache = VodPayloadCache();
    final provider = _provider(executor, channel: channel, cache: cache);
    final item = (await provider.queryDiscover(_kind)).items.single;
    expect(cache.get(item.ref)?.detail, isNull);
    expect((await provider.queryDetail(item)).summary.title, '真详情');
    expect(
      (await provider.queryPlaylist(item)).roads.single.episodes.single.url,
      'https://media.invalid/verified',
    );
    expect(executor.requests.map((r) => r.query['ids']), [
      '101,hoops-2',
      '101',
    ]);
  });

  test('冷启动直达播放验证详情，只从正确节点取线路；未匹配仍报详情异常', () async {
    final executor = _Executor((_) => _mixedRows().reversed.toList());
    final provider = _provider(executor);
    final episode = (await provider.queryPlaylist(
      _item('101'),
    )).roads.single.episodes.single;
    expect(episode.url, 'https://media.invalid/race');
    expect(executor.requests.single.url, endsWith('/detail'));
    expect(executor.requests.single.query['ids'], '101');

    final outside = _Executor(
      (_) => [
        _row(101, '错误分类', category: 99),
        _row('hoops-2', '另一作品'),
        _row(101, '伪造入口')..['source'] = 'hoops-2',
      ],
    );
    final cold = _provider(outside);
    await expectLater(
      cold.queryPlaylist(_item('101')),
      throwsA(isA<CatalogErrorException>()),
    );
    expect(outside.requests, hasLength(1));
  });

  test('精选分季只从已匹配作品读取，伪造分季入口不会触发章节请求', () async {
    final channel = _channel();
    channel['detail'].addAll({
      'seasonsPath': r'$.seasons[*]',
      'seasonFields': {'id': r'$.id', 'name': r'$.name', 'source': r'$.source'},
    });
    final executor = _Executor(
      (_) => [
        _row('hoops-2', '另一作品')
          ..['seasons'] = [
            {'id': 's', 'name': '其它赛季', 'source': 'wrong'},
          ],
        _row(101, '正确节目')
          ..['seasons'] = [
            {'id': 's', 'name': '源端赛季', 'source': 'valid'},
          ],
      ],
    );
    final provider = _provider(executor, channel: channel);
    final item = _item('101');
    expect(
      (await provider.queryDetail(item)).seasons.single.detailSource,
      'valid',
    );
    await expectLater(
      provider.queryPlaylist(
        item,
        season: const MediaSeason(id: 's', name: '源端赛季', detailSource: 'wrong'),
      ),
      throwsA(isA<CatalogErrorException>()),
    );
    expect(executor.requests.map((r) => Uri.parse(r.url).path), [
      '/detail',
      '/detail',
    ]);
  });

  test('不信任同 ruleId 的普通缓存，新详情无线路也不继承其它作品的旧播放列表', () async {
    final cache = VodPayloadCache();
    final broad = _channel(curated: false)
      ..['categoryIds'] = ['99']
      ..['defaultCategoryId'] = '99';
    final old = _provider(
      _Executor(
        (_) => [
          _row(101, '旧分类', category: 99, play: r'正片$https://media.invalid/old'),
        ],
      ),
      channel: broad,
      cache: cache,
    );
    await old.queryDiscover(_kind);
    final item = _item('101');
    expect(cache.get(item.ref)?.playlist, isNotNull);
    final executor = _Executor(
      (request) => request.url.endsWith('/detail')
          ? [_row(101, '新详情')]
          : [_row('hoops-2', '其它作品', play: r'正片$https://media.invalid/other')],
    );
    final curated = _provider(executor, cache: cache);
    expect((await curated.queryDetail(item)).summary.title, '新详情');
    expect(cache.get(item.ref)?.playlist, isNull);
    await expectLater(
      curated.queryPlaylist(item),
      throwsA(isA<ChapterErrorException>()),
    );
    expect(executor.requests.map((r) => Uri.parse(r.url).path), [
      '/detail',
      '/chapters',
    ]);
  });

  test('独立章节只取匹配作品，并保留规则变量依赖的外层字段', () async {
    final executor = _Executor(
      (request) => request.url.endsWith('/detail')
          ? [_row(101, '正确节目')]
          : [
              _row('hoops-2', '不应播放'),
              _row(
                101,
                '错误分类',
                category: 99,
                play: r'正片$https://media.invalid/wrong',
              ),
              _row(
                101,
                '正确节目',
                play:
                    r'第1集$https://media.invalid/1#第2集$https://media.invalid/2',
              ),
            ],
    );
    final rule = _rule(_channel());
    rule.chapterApiConfig.variables['status'] = r'$.code';
    final episodes = (await _provider(
      executor,
      rule: rule,
    ).queryPlaylist(_item('101'))).roads.single.episodes;
    expect(episodes.map((e) => e.id), ['episode:1', 'episode:2']);
    expect(episodes.map((e) => e.url), [
      'https://media.invalid/1',
      'https://media.invalid/2',
    ]);
    expect(executor.requests.map((r) => r.query['ids']), ['101', '101']);
  });

  test('没有源端标题的单项正片不被章节解析器的显示序号变成第 1 集', () async {
    final executor = _Executor(
      (_) => [_row(101, '体育正片', play: r'$https://media.invalid/race')],
    );
    final episode = (await _provider(
      executor,
    ).queryPlaylist(_item('101'))).roads.single.episodes.single;
    expect(episode.id, 'feature');
    expect(episode.number, isNull);
  });

  for (final format in ['delimited', 'nested', 'xpath']) {
    test('普通体育 $format：无名多项按入口，单项正片和显式第1集区分；原电视剧身份不变', () async {
      final (playback, raw) = _chapterFixture(format);
      for (final kind in [_kind, MediaKind.tv]) {
        final rule = _rule(
          _channel(curated: false),
          kind: kind,
          playback: playback,
        );
        final executor = _Executor.raw((_) => raw);
        final item = _item(
          '101',
          kind: kind,
          source: 'https://fixture.invalid/chapters',
        );
        final roads = (await _provider(
          executor,
          rule: rule,
        ).queryPlaylist(item)).roads;
        expect(executor.requests, hasLength(1));
        expect(roads, hasLength(3));
        expect(
          roads[0].episodes.single.id,
          kind == _kind ? 'feature' : 'episode:1',
        );
        final unnamed = roads[1].episodes;
        expect(
          unnamed.map((e) => e.id),
          kind == _kind
              ? ['https://media.invalid/a', 'https://media.invalid/b']
              : ['episode:1', 'episode:2'],
        );
        expect(
          unnamed.map((e) => e.number),
          kind == _kind ? [null, null] : [1, 2],
        );
        final explicit = roads[2].episodes.single;
        expect(
          (explicit.id, explicit.title, explicit.number),
          ('episode:1', '第1集', 1),
        );
      }
    });
  }

  test('非精选规则保留默认分类、源端关键词、分页和无编号时的来源后备身份', () async {
    final channel = _channel(curated: false);
    channel['search']['request']['query'] = {'wd': '@keyword', 'pg': '@page'};
    channel['search']['totalPagesPath'] = r'$.pagecount';
    final executor = _Executor(
      (_) => [
        _row(101, '目录'),
        _row('outside', '无关键字', category: 37)..remove('vod_id'),
      ],
    );
    final provider = _provider(executor, channel: channel);
    expect((await provider.queryDiscover(_kind)).items.single.ref.id, '101');
    final page = await provider.searchMedia(_kind, 'F1', page: 2);
    expect(page.items.map((item) => item.ref.id), ['101', 'outside']);
    expect(page.hasMore, isTrue);
    expect(executor.requests.last.query, {'wd': 'F1', 'pg': 2});
  });
}

Map<String, dynamic> _channel({bool curated = true}) {
  Map<String, dynamic> items(String phase) => {
    'mode': 'api',
    'request': {
      'url': 'https://fixture.invalid/$phase',
      'query': {'ac': 'videolist', 'ids': '@source'},
    },
    'listPath': r'$.list[*]',
    'fields': {
      'id': r'$.vod_id',
      'source': r'$.source',
      'title': r'$.vod_name',
      'categoryId': r'$.type_id',
      'aliases': r'$.aliases',
    },
  };
  return {
    'categoryIds': ['27', '37'],
    'defaultCategoryId': '27',
    if (curated) 'curatedWorks': _works,
    'categories': {
      'mode': 'api',
      'request': {'url': 'https://fixture.invalid/categories'},
      'fields': {'id': r'$.id', 'name': r'$.name'},
    },
    'discover': items('discover'),
    'search': items('search'),
    'detail': items('detail'),
  };
}

Plugin _rule(
  Map<String, dynamic> channel, {
  MediaKind kind = _kind,
  Map<String, dynamic> playback = const {},
}) => Plugin.fromJson({
  'name': '离线体育源',
  'type': kind.name,
  'ruleId': 'fixture.sports',
  'plusSchemaVersion': 1,
  'catalog': {
    'channels': {kind.name: channel},
  },
  'chapterMode': 'api',
  'chapterApiConfig': {
    'request': {
      'url': 'https://fixture.invalid/chapters',
      'query': {'ids': '@source'},
    },
    'format': 'delimited',
    'roadNamesPath': r'$.list[0].vod_play_from',
    'roadEpisodesPath': r'$.list[0].vod_play_url',
  },
  ...playback,
});

RuleMediaProvider _provider(
  _Executor executor, {
  Map<String, dynamic>? channel,
  Plugin? rule,
  VodPayloadCache? cache,
}) => RuleMediaProvider(
  rule ?? _rule(channel ?? _channel()),
  engine: RuleEngine(requestExecutor: executor, logFailures: false),
  payloadCache: cache ?? VodPayloadCache(),
);

MediaSummary _item(String id, {String? source, MediaKind kind = _kind}) =>
    MediaSummary(
      ref: MediaRef.source(ruleId: 'fixture.sports', kind: kind, id: id),
      title: '快照',
      detailSource: source ?? id,
    );

Map<String, dynamic> _row(
  Object id,
  String title, {
  int category = 27,
  String? play,
}) => {
  'vod_id': id,
  'source': id,
  'type_id': category,
  'vod_name': title,
  if (play != null) ...{'vod_play_from': '测试线路', 'vod_play_url': play},
};

List<Map<String, dynamic>> _mixedRows() => [
  _row(101, 'Grand Prix', play: r'HD$https://media.invalid/race')
    ..['aliases'] = ['MoNaCo'],
  _row(
    'hoops-2',
    '球赛',
    category: 37,
    play: r'第03集$https://media.invalid/finals',
  )..['vod_sub'] = 'Pro Finals',
  _row('outside', 'outside F1 NBA', play: r'正片$https://media.invalid/outside'),
  _row(101, '错分类 F1', category: 99, play: r'正片$https://media.invalid/wrong'),
  _row(101, '冒用编号 F1', play: r'正片$https://media.invalid/wrong')
    ..['source'] = 'hoops-2',
];

(Map<String, dynamic>, String) _chapterFixture(String format) {
  const episodes = [
    [
      {'url': 'https://media.invalid/main'},
    ],
    [
      {'url': 'https://media.invalid/a'},
      {'url': 'https://media.invalid/b'},
    ],
    [
      {'name': '第1集', 'url': 'https://media.invalid/ep1'},
    ],
  ];
  switch (format) {
    case 'xpath':
      return (
        {
          'chapterMode': 'xpath',
          'chapterRoads': '//section',
          'chapterResult': './a',
        },
        episodes
            .map(
              (road) =>
                  '<section>${road.map((e) => '<a href="${e['url']}">${e['name'] ?? ''}</a>').join()}</section>',
            )
            .join(),
      );
    case 'nested':
      return (
        {
          'chapterApiConfig': {
            'request': {'url': 'https://fixture.invalid/chapters'},
          },
        },
        jsonEncode({
          'data': {
            'roads': [
              for (final road in episodes) {'episodes': road},
            ],
          },
        }),
      );
    default:
      return (
        <String, dynamic>{},
        jsonEncode({
          'list': [
            {
              'vod_play_from': r'正片$$$无名$$$明示',
              'vod_play_url': episodes
                  .map(
                    (road) => road
                        .map((e) => '${e['name'] ?? ''}\$${e['url']}')
                        .join('#'),
                  )
                  .join(r'$$$'),
            },
          ],
        }),
      );
  }
}

class _Executor implements RuleRequestExecutor {
  _Executor(List<Map<String, dynamic>> Function(PreparedRuleRequest) rows)
    : this.raw(
        (request) =>
            jsonEncode({'code': 1, 'pagecount': 12, 'list': rows(request)}),
      );
  _Executor.raw(this.reply);
  final String Function(PreparedRuleRequest) reply;
  final requests = <PreparedRuleRequest>[];

  @override
  Future<String> execute(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    CancelToken? cancelToken,
  }) async {
    requests.add(request);
    return reply(request);
  }
}
