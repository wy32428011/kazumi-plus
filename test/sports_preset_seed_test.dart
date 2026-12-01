import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;

  @override
  Future<String> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late PathProviderPlatform previous;
  late File marker;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('sports-preset-test-');
    previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(temp.path);
    marker = File('${temp.path}/plugins/v2/plus_seed_v1.json');
  });
  tearDown(() async {
    PathProviderPlatform.instance = previous;
    await temp.delete(recursive: true);
  });

  test(
    'fresh install offers eight sports catalogs and respects later deletion',
    () async {
      final controller = PluginsController();
      await controller.init();
      final catalog = RuleMediaCatalogService(controller);
      expect(
        catalog.providersFor(MediaKind.sports).map((p) => p.ruleId),
        unorderedEquals([
          'kazumi-plus.modu-sports',
          'kazumi-plus.zy360-sports',
          'kazumi-plus.iqiyi-sports',
          'kazumi-plus.hongniu-sports',
          'kazumi-plus.ikun-sports',
          'kazumi-plus.jinying-sports',
          'kazumi-plus.ruyi-sports',
          'kazumi-plus.zuida-sports',
        ]),
      );
      for (final kind in [MediaKind.movie, MediaKind.tv, MediaKind.anime]) {
        expect(
          catalog.providersFor(kind).any((p) => p.ruleId.endsWith('-sports')),
          isFalse,
        );
      }
      await controller.removePlugin(
        catalog.providerById('kazumi-plus.modu-sports')!.plugin,
      );
      final restarted = PluginsController();
      await restarted.init();
      expect(
        RuleMediaCatalogService(
          restarted,
        ).providersFor(MediaKind.sports).map((p) => p.ruleId),
        unorderedEquals([
          'kazumi-plus.zy360-sports',
          'kazumi-plus.iqiyi-sports',
          'kazumi-plus.hongniu-sports',
          'kazumi-plus.ikun-sports',
          'kazumi-plus.jinying-sports',
          'kazumi-plus.ruyi-sports',
          'kazumi-plus.zuida-sports',
        ]),
      );
    },
  );

  test('upgrade does not reintroduce a deleted or disabled origin', () async {
    await marker.parent.create(recursive: true);
    await marker.writeAsString(
      jsonEncode({
        'version': 1,
        'ruleIds': [
          'kazumi-plus.modu',
          'kazumi-plus.zy360',
          'kazumi-plus.ikun',
          'kazumi-plus.jinying',
        ],
      }),
    );
    final original =
        jsonDecode(File('assets/plugins/modu.json').readAsStringSync()) as Map;
    original['enabled'] = false;
    original['name'] = '自定义显示名';
    final ikun =
        jsonDecode(File('assets/plugins/ikun.json').readAsStringSync()) as Map;
    ikun['enabled'] = false;
    await File(
      '${marker.parent.path}/plugins.json',
    ).writeAsString(jsonEncode([original, ikun]));
    final controller = PluginsController();
    await controller.init();
    final byId = {
      for (final plugin in controller.pluginList) plugin.ruleId: plugin,
    };
    expect(byId['kazumi-plus.modu']!.name, '自定义显示名');
    expect(byId['kazumi-plus.modu']!.enabled, isFalse);
    expect(byId['kazumi-plus.modu-sports']!.enabled, isFalse);
    expect(byId['kazumi-plus.ikun-sports']!.enabled, isFalse);
    expect(byId.containsKey('kazumi-plus.zy360-sports'), isFalse);
    expect(byId.containsKey('kazumi-plus.jinying-sports'), isFalse);
    expect(byId['kazumi-plus.ruyi-sports']!.enabled, isTrue);
    expect(byId['kazumi-plus.zuida-sports']!.enabled, isTrue);
    expect(
      (jsonDecode(await marker.readAsString()) as Map)['ruleIds'],
      containsAll([
        'kazumi-plus.modu-sports',
        'kazumi-plus.zy360-sports',
        'kazumi-plus.ikun-sports',
        'kazumi-plus.jinying-sports',
        'kazumi-plus.ruyi-sports',
        'kazumi-plus.zuida-sports',
      ]),
    );
    expect(
      RuleMediaCatalogService(
        controller,
      ).providersFor(MediaKind.sports).map((p) => p.ruleId),
      unorderedEquals([
        'kazumi-plus.iqiyi-sports',
        'kazumi-plus.hongniu-sports',
        'kazumi-plus.ruyi-sports',
        'kazumi-plus.zuida-sports',
      ]),
    );
  });

  test('已有体育频道升级时尊重新来源的删除和改站决定', () async {
    await marker.parent.create(recursive: true);
    await marker.writeAsString(
      jsonEncode({
        'version': 1,
        'ruleIds': [
          'kazumi-plus.modu-sports',
          'kazumi-plus.zy360-sports',
          'kazumi-plus.iqiyi',
          'kazumi-plus.hongniu',
          'kazumi-plus.ikun',
          'kazumi-plus.jinying',
          'kazumi-plus.ruyi-sports',
          'kazumi-plus.zuida-sports',
        ],
      }),
    );
    final changed =
        jsonDecode(File('assets/plugins/hongniu.json').readAsStringSync())
            as Map;
    changed['baseURL'] = 'https://changed.invalid';
    await File(
      '${marker.parent.path}/plugins.json',
    ).writeAsString(jsonEncode([changed]));
    final controller = PluginsController();
    await controller.init();
    final byId = {for (final p in controller.pluginList) p.ruleId: p};
    expect(byId.containsKey('kazumi-plus.iqiyi-sports'), isFalse);
    expect(byId.containsKey('kazumi-plus.ikun-sports'), isFalse);
    expect(byId.containsKey('kazumi-plus.jinying-sports'), isFalse);
    expect(byId.containsKey('kazumi-plus.ruyi-sports'), isFalse);
    expect(byId.containsKey('kazumi-plus.zuida-sports'), isFalse);
    expect(byId['kazumi-plus.hongniu-sports']!.enabled, isFalse);
    expect(byId['kazumi-plus.hongniu']!.baseUrl, 'https://changed.invalid');
    expect(
      RuleMediaCatalogService(controller).providersFor(MediaKind.sports),
      isEmpty,
    );
    expect(
      (jsonDecode(await marker.readAsString()) as Map)['ruleIds'],
      containsAll([
        'kazumi-plus.iqiyi-sports',
        'kazumi-plus.hongniu-sports',
        'kazumi-plus.ikun-sports',
        'kazumi-plus.jinying-sports',
      ]),
    );
  });
}
