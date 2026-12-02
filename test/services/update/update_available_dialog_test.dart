import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/bean/dialog/dialog.dart';
import 'package:kazumi/bean/dialog/update_available_dialog.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/pages/settings/update_settings.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/update/auto_updater.dart';
import 'package:kazumi/services/update/update_download_source.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.directory);

  final Directory directory;

  @override
  Future<String> getApplicationSupportPath() async => directory.path;
}

void main() {
  UpdateInfo buildDualSourceInfo({
    List<InstallationType> types = const [
      InstallationType.windowsExe,
      InstallationType.windowsPortable,
    ],
  }) {
    return UpdateInfo(
      version: 'v0.3.0',
      description: '双源测试更新说明',
      downloadUrl: '',
      releaseNotes:
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.3.0',
      publishedAt: '2026-12-01T08:00:00+08:00',
      installationType: types.first,
      availableInstallationTypes: types,
      releasePageUrls: const {
        UpdateDownloadSource.gitee:
            'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.3.0',
        UpdateDownloadSource.github:
            'https://github.com/wy32428011/kazumi-plus/releases/tag/v0.3.0',
      },
      detectedSources: const [
        UpdateDownloadSource.gitee,
        UpdateDownloadSource.github,
      ],
      assets: const [
        {
          'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
          'gitee_download_url':
              'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
          'github_download_url':
              'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        },
        {
          'name': 'Kazumi-Plus-v0.3.0-windows-x64.zip',
          'github_download_url':
              'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64.zip',
        },
      ],
    );
  }

  testWidgets('allows selecting between Gitee and GitHub download sources',
      (tester) async {
    final info = buildDualSourceInfo();

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [KazumiDialog.observer],
        home: const Scaffold(body: Text('home')),
      ),
    );
    await tester.pumpAndSettle();

    final choiceFuture = KazumiDialog.show<UpdateDialogChoice>(
      builder: (_) => UpdateAvailableDialog(
        updateInfo: info,
        initialSource: UpdateDownloadSource.gitee,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('下载源'), findsOneWidget);
    expect(find.text('Gitee'), findsOneWidget);

    await tester.tap(find.text('下载源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GitHub').last);
    await tester.pumpAndSettle();

    expect(find.text('GitHub'), findsOneWidget);

    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();

    final result = await choiceFuture;
    expect(result, isNotNull);
    expect(result!.type, equals(InstallationType.windowsExe));
    expect(result.source, equals(UpdateDownloadSource.github));
  });

  testWidgets('opens release page matching selected download source',
      (tester) async {
    final launchedUrls = <String>[];
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      expect(call.method, 'launch');
      launchedUrls.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

    await tester.pumpWidget(
      MaterialApp(
        home: UpdateAvailableDialog(
          updateInfo: buildDualSourceInfo(),
          initialSource: UpdateDownloadSource.github,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('更新日志'));
    await tester.pump();
    expect(
      launchedUrls,
      equals([
        'https://github.com/wy32428011/kazumi-plus/releases/tag/v0.3.0',
      ]),
    );
  });

  testWidgets(
      'switches to only available source when selected package exists on single source',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UpdateAvailableDialog(
          updateInfo: buildDualSourceInfo(),
          initialSource: UpdateDownloadSource.gitee,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Gitee'), findsOneWidget);

    await tester.tap(find.text('安装类型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ZIP').last);
    await tester.pumpAndSettle();

    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('当前仅此源提供此版本'), findsOneWidget);
  });

  testWidgets('supports selecting release source on release-page-only platforms',
      (tester) async {
    final iosInfo = buildDualSourceInfo(types: const [InstallationType.ios]);

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [KazumiDialog.observer],
        home: const Scaffold(body: Text('home')),
      ),
    );
    await tester.pumpAndSettle();

    final choiceFuture = KazumiDialog.show<UpdateDialogChoice>(
      builder: (_) => UpdateAvailableDialog(
        updateInfo: iosInfo,
        initialSource: UpdateDownloadSource.gitee,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('前往下载'), findsOneWidget);
    expect(find.text('下载源'), findsOneWidget);

    await tester.tap(find.text('下载源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GitHub').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('前往下载'));
    await tester.pumpAndSettle();

    final result = await choiceFuture;
    expect(result, isNotNull);
    expect(result!.type, equals(InstallationType.ios));
    expect(result.source, equals(UpdateDownloadSource.github));
  });

  group('UpdateSettingsPage preferred download source', () {
    late Directory temp;
    late PathProviderPlatform originalPaths;

    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('update-settings-test-');
      originalPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPathProvider(temp);
      Hive.init(temp.path);
      await Hive.openBox<dynamic>('setting', bytes: Uint8List(0));
      await GStorage.init();
    });

    tearDownAll(() async {
      await Hive.close();
      PathProviderPlatform.instance = originalPaths;
      await temp.delete(recursive: true);
    });

    testWidgets('persists selected download source between Gitee and GitHub',
        (tester) async {
      await GStorage.putSetting(SettingsKeys.updateDownloadSource, 'gitee');

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPaneScope(
            embedded: true,
            showBackButton: false,
            onBack: () {},
            child: const UpdateSettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('首选下载源'), findsOneWidget);
      expect(find.text('Gitee'), findsOneWidget);

      await tester.tap(find.text('首选下载源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GitHub').last);
      await tester.pumpAndSettle();

      expect(
        GStorage.getSetting(SettingsKeys.updateDownloadSource),
        equals('github'),
      );
      expect(find.text('GitHub'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
