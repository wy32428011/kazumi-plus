import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/services/media/work_cluster_matcher.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/media/federated_catalog_coordinator.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:kazumi/services/plugin/catalog_rule_strategy.dart';

void main() {
  test('体育追加在原频道之后，已有来源身份往返 JSON 时保持原键', () {
    const names = ['anime', 'tv', 'movie', 'sports'];
    expect(MediaKind.values.take(names.length).map((kind) => kind.name), names);
    expect(MediaKind.sports.label, '体育纪录');

    for (final name in names) {
      final saved = {
        'provider': 'rule',
        'ruleId': 'test.source',
        'kind': name,
        'id': '42',
      };
      final ref = MediaRef.fromJson(saved);
      expect(ref.kind.name, name);
      expect(jsonDecode(jsonEncode(ref)), saved);
      expect(ref.key, jsonEncode(['rule', 'test.source', name, '42']));
    }
  });

  test('体育跨源续播只对齐同季的正片或明确集号，不猜年份或列表下标', () {
    const eps = [
      PlayableEpisode(id: 'feature', title: '正片', url: 'main'),
      PlayableEpisode(id: 'episode:3', title: 'F1 第3集', url: 'third'),
      PlayableEpisode(id: 'road-url', title: 'NBA 2024', url: 'other'),
    ];
    const list = SourcePlaylist(
      roads: [PlaybackRoad(id: 'r', name: '主线', episodes: eps)],
    );
    expect(list.matchStableEpisode('feature'), (0, 0));
    expect(list.matchStableEpisode('episode:3'), (0, 1));
    expect(list.matchStableEpisode('episode:2'), isNull);
    expect(
      list.matchStableEpisode('episode:3', seasonId: 'other-season'),
      isNull,
    );
    expect(list.matchStableEpisode('road-url'), isNull);
  });

  test('同名同年的体育详情不会自动折叠，完结集数冲突时仍独立', () {
    MediaCandidate candidate(
      String source, {
      String douban = '',
      int count = 10,
    }) => MediaCandidate(
      summary: MediaSummary(
        ref: MediaRef.source(ruleId: source, kind: MediaKind.sports, id: '7'),
        title: '同名车队纪录片',
        year: '2025',
        detailSource: '7',
      ),
      richMeta: RichMediaMeta(
        doubanId: douban,
        isCompleted: true,
        reportedEpisodeCount: count,
      ),
    );
    const matcher = WorkClusterMatcher();
    for (final pair in [
      [candidate('a'), candidate('b')],
      [
        candidate('a', douban: '1234567'),
        candidate('b', douban: '1234567', count: 6),
      ],
    ]) {
      expect(
        matcher.cluster(pair).map((c) => c.clusterKey).toSet(),
        hasLength(2),
      );
    }
    expect(
      matcher
          .cluster([
            candidate('a', douban: '1234567'),
            candidate('b', douban: '1234567'),
          ])
          .single
          .candidates,
      hasLength(2),
    );
  });

  group('体育资料规则', () {
    test('导出再导入后仍通过校验，并保留分类白名单', () {
      final saved = jsonEncode(_rule('sports'));
      final restored = Plugin.fromJson(
        jsonDecode(saved) as Map<String, dynamic>,
      );
      restored.validateCatalog();

      expect(restored.supportedMediaTypes, ['sports']);
      expect(restored.catalog!.channels.keys, ['sports']);
      expect(restored.catalog!.channels['sports']!.categoryIds, ['42']);
    });

    test('拒绝未声明的体育频道、未知类型和白名单外的默认分类', () {
      final undeclared = _rule('sports')..supportedMediaTypes = ['movie'];
      expect(undeclared.validateCatalog, throwsFormatException);

      final unknown = Plugin.fromJson({'type': 'sport'});
      expect(unknown.validateCatalog, throwsFormatException);
      expect(
        () => const CatalogRuleStrategy().validate(_rule('sport').catalog!),
        throwsFormatException,
      );
      expect(
        _rule('sports', defaultCategoryId: '99').validateCatalog,
        throwsFormatException,
      );
    });

    test('体育和电影各自选取规则，分类 ID 按频道解析', () {
      final plugins = PluginsController();
      plugins.pluginList.addAll([_rule('sports'), _rule('movie')]);
      final catalog = RuleMediaCatalogService(plugins);
      expect(
        catalog.providersFor(MediaKind.sports).single.ruleId,
        'test.sports',
      );
      expect(catalog.providersFor(MediaKind.movie).single.ruleId, 'test.movie');
      expect(catalog.providersFor(MediaKind.tv), isEmpty);
      expect(catalog.providersFor(MediaKind.anime), isEmpty);

      expect(SemanticMediaCategory.forKind(MediaKind.sports).map((c) => c.id), [
        'all',
        'f1',
        'basketball',
        'football',
        'tennis',
        'general_sports',
      ]);
      for (final otherCategory in ['action', 'cn']) {
        expect(
          SemanticMediaCategory.byId(MediaKind.sports, otherCategory),
          SemanticMediaCategory.all,
        );
      }
    });
  });
}

Plugin _rule(String kind, {String defaultCategoryId = '42'}) {
  const request = {'url': 'https://example.invalid/catalog/@mediaType'};
  const items = {
    'mode': 'api',
    'request': request,
    'listPath': r'$.items[*]',
    'fields': {
      'title': r'$.title',
      'source': r'$.id',
      'categoryId': r'$.categoryId',
    },
  };
  return Plugin.fromJson({
    'type': kind,
    'ruleId': 'test.$kind',
    'plusSchemaVersion': 1,
    'supportedMediaTypes': [kind],
    'catalog': {
      'channels': {
        kind: {
          'categoryIds': ['42'],
          'defaultCategoryId': defaultCategoryId,
          'categories': {
            'mode': 'api',
            'request': request,
            'listPath': r'$.categories[*]',
            'fields': {'id': r'$.id', 'name': r'$.name'},
          },
          'discover': items,
          'search': items,
          'detail': items,
        },
      },
    },
  });
}
