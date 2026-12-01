import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/pages/about/about_page.dart';
import 'package:kazumi/pages/about/credits_page.dart';
import 'package:kazumi/pages/settings/settings_module.dart';
import 'package:kazumi/request/config/api_endpoints.dart';

void main() {
  const repository = 'https://github.com/wy32428011/kazumi-plus';
  const branch = 'codex/media-channels';
  const files = '$repository/blob/$branch';
  const mirror = 'https://gitee.com/ZoomEnterprise/kazumi-plus';

  Widget settingsPane(Widget child) => SettingsPaneScope(
    embedded: true,
    showBackButton: false,
    onBack: () {},
    child: child,
  );

  Future<void> checkLinks(
    WidgetTester tester,
    Widget page,
    Map<String, String> expectedLinks,
  ) async {
    final opened = <String>[];
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      expect(call.method, 'launch');
      opened.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

    await tester.pumpWidget(MaterialApp(home: settingsPane(page)));
    for (final entry in expectedLinks.entries) {
      final link = find.text(entry.key);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pump();
      expect(opened, [entry.value], reason: entry.key);
      opened.clear();
    }
  }

  testWidgets('关于页打开 Kazumi Plus 的项目资源', (tester) async {
    await checkLinks(tester, AboutPage(onCheckUpdate: () async => false), {
      '源代码': '$repository/tree/$branch',
      '项目主页': '$files/README.md',
      '问题反馈': '$repository/issues',
      'Gitee 镜像': mirror,
      '贡献指南': '$files/static/doc/CONTRIBUTING.md',
      'GPL-3.0 许可证': '$files/LICENSE',
      '更新日志': ApiEndpoints.isUpdateConfigured
          ? ApiEndpoints.deriveReleasePageUrl(ApiEndpoints.effectiveLatestApp)
          : '$repository/releases',
    });
    expect(find.text('Kazumi Plus'), findsOneWidget);
    expect(find.text('Telegram'), findsNothing);
    expect(find.text('致谢'), findsOneWidget);
    expect(find.text('第三方许可证'), findsOneWidget);
  });

  testWidgets('致谢页链接到本仓库的贡献者和图标生成脚本', (tester) async {
    await checkLinks(tester, const CreditsPage(), {
      'Kazumi Plus 贡献者': '$repository/graphs/contributors',
      '项目图标': '$files/scripts/generate_plus_icons.ps1',
    });
    expect(find.text('Pixiv'), findsNothing);
    expect(find.text('Bangumi'), findsOneWidget);
  });

  testWidgets('从关于页打开第三方许可证后显示 Kazumi Plus 的署名', (tester) async {
    final module = createModule(
      register: (routes) => routes
        ..route(
          '/',
          child: (_, _) =>
              settingsPane(AboutPage(onCheckUpdate: () async => false)),
        )
        ..module(settingsModule),
    );
    await tester.pumpWidget(
      ModularApp(
        module: module,
        child: Builder(
          builder: (context) => MaterialApp.router(
            routerConfig: ModularApp.routerConfigOf(context),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final link = find.text('第三方许可证');
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final page = tester.widget<LicensePage>(find.byType(LicensePage));
    expect(page.applicationName, 'Kazumi Plus');
    expect(
      page.applicationLegalese,
      'Kazumi Plus · GNU General Public License v3.0',
    );
  });
}
