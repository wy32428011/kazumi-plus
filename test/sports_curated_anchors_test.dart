import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/services/media/federated_catalog_coordinator.dart';
import 'package:kazumi/services/media/media_catalog.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/media/source_scoring_engine.dart';

const _sports = MediaKind.sports;
const _works = {
  'race': ['F1'],
  'hoops': ['NBA'],
};

void main() {
  late List<_Source> sources;
  late SourceHealthRepository health;
  late FederatedCatalogCoordinator browser;
  setUp(() {
    sources = [for (var i = 1; i <= 4; i++) _Source('curated-$i')];
    health = SourceHealthRepository();
    browser = FederatedCatalogCoordinator(
      catalog: _Catalog(sources),
      healthRepository: health,
      scoringEngine: SourceScoringEngine(healthRepository: health),
    );
  });

  for (final (topic, ids) in [
    ('all', ['race', 'hoops']),
    ('f1', ['race']),
    ('basketball', ['hoops']),
  ]) {
    test('$topic 在三个并发名额内取回四站各自匹配的作品', () async {
      var active = 0;
      var peak = 0;
      for (final source in sources) {
        source.beforeReply = () async {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(Duration.zero);
          active--;
        };
      }
      final page = await browser.loadFederatedPage(
        kind: _sports,
        category: SemanticMediaCategory.byId(_sports, topic),
        page: 1,
      );

      expect(peak, 3);
      expect(sources.map((s) => s.requests.length), everyElement(1));
      expect(page.succeededAnchors, 4);
      expect(page.hasMore, isFalse);
      expect(
        page.clusters.expand((c) => c.candidates).map((c) => c.summary.ref),
        unorderedEquals([
          for (final source in sources)
            for (final id in ids)
              MediaRef.source(ruleId: source.ruleId, kind: _sports, id: id),
        ]),
      );
    });
  }

  test('混合目录保留普通锚点，排除禁用、冷却、熔断与独立轨来源', () async {
    final ordinary = FederatedCatalogCoordinator.coldStartPreferredAnchors;
    sources.addAll([
      for (final id in [...ordinary, 'ordinary-extra'])
        _Source(id, curated: false),
      _Source('disabled', enabled: false),
      _Source('captcha'),
      _Source('circuit'),
      _Source(FederatedCatalogCoordinator.fourKavRuleId),
    ]);
    health.recordFailure(
      pluginIdentityKey: 'captcha',
      kind: MediaKind.movie,
      failureKind: SourceFailureKind.captchaRequired,
    );
    for (var i = 0; i < 3; i++) {
      health.recordFailure(
        pluginIdentityKey: 'circuit',
        kind: _sports,
        failureKind: SourceFailureKind.networkTimeout,
      );
    }

    final page = await browser.loadFederatedPage(
      kind: _sports,
      category: SemanticMediaCategory.all,
      page: 1,
    );
    final expected = [...ordinary, for (var i = 1; i <= 4; i++) 'curated-$i'];
    expect(page.anchorNames, unorderedEquals(expected));
    expect(page.totalAnchors, expected.length);
    expect(
      sources.expand((s) => s.requests.map((_) => s.ruleId)),
      unorderedEquals(expected),
    );
  });

  test('两个名额占满时取消，终止在途请求并跳过待调度来源', () async {
    final gate = Completer<void>();
    for (final source in sources) {
      source.beforeReply = () => gate.future;
    }
    final token = CancelToken();
    final limited = FederatedCatalogCoordinator(
      catalog: _Catalog(sources),
      healthRepository: health,
      anchorCount: 2,
    );
    final loading = limited.loadFederatedPage(
      kind: _sports,
      category: SemanticMediaCategory.all,
      page: 1,
      cancelToken: token,
    );
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    gate.completeError(const CaptchaRequiredException('已取消的请求'));
    final page = await loading;

    final requests = sources.expand((s) => s.requests);
    expect(requests, hasLength(2));
    expect(requests.every((request) => request.isCancelled), isTrue);
    expect(page.succeededAnchors, 0);
    expect(page.captchaPlugins, isEmpty);
    expect(health.allRuleHealth(), isEmpty);
  });
}

class _Catalog extends Fake implements MediaCatalogService {
  _Catalog(this.sources);
  final List<_Source> sources;

  @override
  List<MediaProvider> providersFor(MediaKind kind) => sources;
}

class _Source extends Fake implements MediaProvider {
  _Source(String id, {bool curated = true, bool enabled = true})
    : plugin = Plugin.fromJson({
        'name': id,
        'ruleId': id,
        'type': _sports.name,
        'plusSchemaVersion': 1,
        'enabled': enabled,
        'catalog': {
          'channels': {
            'sports': {if (curated) 'curatedWorks': _works},
          },
        },
      });

  @override
  final Plugin plugin;
  @override
  String get ruleId => plugin.ruleId;
  final requests = <CancelToken>[];
  Future<void> Function()? beforeReply;

  @override
  Future<MediaPage> queryDiscover(
    MediaKind kind, {
    String? categoryId,
    MediaSort? sort,
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    requests.add(cancelToken!);
    await beforeReply?.call();
    return MediaPage(
      items: [
        for (final id in _works.keys)
          MediaSummary(
            ref: MediaRef.source(ruleId: ruleId, kind: kind, id: id),
            title: '$ruleId $id',
            detailSource: id,
          ),
      ],
      page: page,
      hasMore: false,
    );
  }
}
