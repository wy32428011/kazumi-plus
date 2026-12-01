import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/app_module.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/media/media_catalog.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.path);
  final String path;

  @override
  Future<String> getTemporaryPath() async => path;

  @override
  Future<String> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  late PathProviderPlatform prevPathProvider;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kazumi_bootstrap_test_');
    prevPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPaths(tempDir.path);
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>('setting', bytes: Uint8List(0));
    await GStorage.init();
    await Hive.openBox<String>('plus_media_preferences_v1', bytes: Uint8List(0));
    await Hive.openBox<String>(
      SourceMediaLibrary.workLinksBoxName,
      bytes: Uint8List(0),
    );
    await SourceMediaLibrary.instance.init();
    await Hive.openBox<String>('plus_source_health_v1', bytes: Uint8List(0));
    await SourceHealthRepository.instance.init();
    await Hive.openBox<String>(LiveRepository.sourcesBoxName, bytes: Uint8List(0));
    await Hive.openBox<String>(LiveRepository.stateBoxName, bytes: Uint8List(0));
    await LiveRepository.instance.init(forceReinit: true);
  });

  tearDownAll(() async {
    await SourceMediaLibrary.instance.resetForTesting();
    await Hive.close();
    PathProviderPlatform.instance = prevPathProvider;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('bootstrapModule(appModule) 初始化全部根单例不抛出 DI 异常', () {
    bootstrapModule(appModule);

    expect(inject<LiveRepository>(), same(LiveRepository.instance));
    expect(inject<LiveEpgService>(), isNotNull);
    expect(inject<LiveSourceService>(), isNotNull);
    expect(inject<MediaCatalogService>(), isNotNull);
    expect(inject<PluginsController>(), isNotNull);
  });

  testWidgets('ModularApp 首帧正常挂载且不触发白屏 ErrorWidget', (tester) async {
    await tester.pumpWidget(
      ModularApp(
        module: appModule,
        child: Builder(
          builder: (context) {
            ModularApp.routerConfigOf(context);
            return const MaterialApp(
              home: Scaffold(body: Text('boot-ok')),
            );
          },
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.text('boot-ok'), findsOneWidget);
  });
}
