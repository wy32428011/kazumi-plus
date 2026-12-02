import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/my/watch_stats.dart';
import 'package:kazumi/pages/media/media_home_page.dart';
import 'package:kazumi/pages/media/media_widgets.dart';
import 'package:kazumi/pages/my/my_space_view.dart';
import 'package:kazumi/pages/plugin_editor/catalog_rule_preview.dart';
import 'package:kazumi/pages/plugin_editor/plugin_editor_page.dart';
import 'package:kazumi/pages/plugin_editor/plugin_view_page.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/television/tv_focus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String sportsRuleJson;
  setUpAll(() async {
    sportsRuleJson = await rootBundle.loadString(
      'assets/plugins/modu-sports.json',
    );
  });
  Plugin sportsRule() =>
      Plugin.fromJson(jsonDecode(sportsRuleJson) as Map<String, dynamic>);

  for (final textScale in [1.0, 2.0]) {
    testWidgets('320dp 宽度、$textScale 倍字号可点击五个频道并搜索体育与直播', (tester) async {
      var selected = MediaKind.anime;
      MediaKind? searched;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    width: 320,
                    child: StatefulBuilder(
                      builder: (context, setState) => MediaChannelBar(
                        selected: selected,
                        onSelected: (kind) => setState(() => selected = kind),
                        onSearch: () => searched = selected,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      for (final kind in MediaKind.values) {
        final label = find.text(kind.label).hitTestable();
        expect(label, findsOneWidget);
        final target = find.ancestor(of: label, matching: find.byType(InkWell));
        final size = tester.getSize(target);
        expect(size.width, greaterThanOrEqualTo(kMinInteractiveDimension));
        expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
        await tester.tap(label);
        await tester.pump();
        expect(selected, kind);
      }
      await tester.tap(find.byTooltip('搜索${MediaKind.values.last.label}'));
      expect(searched, MediaKind.values.last);
      await tester.tap(find.text(MediaKind.sports.label).hitTestable());
      await tester.pump();
      await tester.tap(find.byTooltip('搜索体育纪录'));
      expect(searched, MediaKind.sports);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('电视遥控器能从电影切到体育再越过直播与F1打开搜索', (tester) async {
    final original = PlatformEnvironmentService.formFactor;
    PlatformEnvironmentService.setFormFactorForTesting(
      AppDeviceFormFactor.television,
    );
    addTearDown(
      () => PlatformEnvironmentService.setFormFactorForTesting(original),
    );
    var selected = MediaKind.movie;
    MediaKind? searched;
    await tester.pumpWidget(
      MaterialApp(
        home: TvApplicationScope(
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: StatefulBuilder(
                builder: (context, setState) => MediaChannelBar(
                  selected: selected,
                  onSelected: (kind) => setState(() => selected = kind),
                  onSearch: () => searched = selected,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final movie = find.descendant(
      of: find.widgetWithText(TvAction, '电影'),
      matching: find.byType(FocusableActionDetector),
    );
    tester.widget<FocusableActionDetector>(movie).focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, MediaKind.sports);
    expect(find.text('搜索体育纪录'), findsOneWidget);
    // 跳过「赛事直播」「直播」「F1」「红果短剧」到达搜索按钮，确认仍触发体育纪录搜索。
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(searched, MediaKind.sports);
  });

  testWidgets('规则管理可按体育频道搜索并显示中文类型标签', (tester) async {
    final rule = sportsRule();
    rule.name = '纪录片来源';
    final anime = Plugin.fromTemplate()..name = '动画来源';
    final controller = PluginsController(catalogLoader: () async => []);
    controller.pluginList.addAll([rule, anime]);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPaneScope(
          embedded: true,
          showBackButton: false,
          onBack: () {},
          child: PluginViewPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final query in ['体育', '体育纪录', 'sports']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(find.text(rule.name), findsOneWidget);
      expect(find.text(anime.name), findsNothing);
    }
    expect(find.text('体育纪录'), findsOneWidget);
  });

  testWidgets('规则资料可勾选体育，体育专属规则仅预览该频道', (tester) async {
    final rule = sportsRule();
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPaneScope(
          embedded: true,
          showBackButton: false,
          onBack: () {},
          child: PluginEditorPage(
            plugin: rule,
            controller: PluginsController(),
          ),
        ),
      ),
    );
    await tester.tap(find.text('资料'));
    await tester.pumpAndSettle();
    final sports = find.widgetWithText(FilterChip, '体育纪录');
    expect(tester.widget<FilterChip>(sports).selected, isTrue);
    await tester.ensureVisible(sports);
    await tester.tap(sports);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(sports).selected, isFalse);
    await tester.tap(sports);
    await tester.pumpAndSettle();
    expect(tester.widget<FilterChip>(sports).selected, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: CatalogRulePreview(plugin: rule)),
        ),
      ),
    );
    expect(find.byType(ChoiceChip), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '体育纪录')).selected,
      isTrue,
    );
    expect(find.text('预览第一页'), findsOneWidget);
  });

  testWidgets('观看足迹按频道区分同一来源编号并显示最近的体育记录', (tester) async {
    SourceHistory record(MediaKind kind, int day) => SourceHistory(
      media: MediaSummary(
        ref: MediaRef.source(kind: kind, id: '101', ruleId: 'source'),
        title: '${kind.label}作品',
        detailSource: '101',
      ),
      roadId: 'main',
      episodeId: 'episode:1',
      episodeTitle: '正片',
      positionMs: 25000,
      durationMs: 60000,
      updatedAt: DateTime(2026, 1, day),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MySpaceView(
            stats: const WatchStats(watchedBangumiCount: 2),
            sourceHistories: [
              record(MediaKind.sports, 1),
              record(MediaKind.movie, 2),
              record(MediaKind.sports, 3),
            ],
            onOpen: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('体育纪录历史条目'), findsOneWidget);
    expect(find.text('动漫 2 · 电影 1 · 体育纪录 1'), findsOneWidget);
    expect(find.textContaining('最近观看 · 体育纪录'), findsOneWidget);
  });

  testWidgets('片单和历史共用的频道筛选可在体育纪录与全部之间切换', (tester) async {
    MediaKind? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: StatefulBuilder(
              builder: (context, setState) => MediaKindFilter(
                selected: selected,
                onChanged: (kind) => setState(() => selected = kind),
              ),
            ),
          ),
        ),
      ),
    );
    final sports = find.widgetWithText(ChoiceChip, '体育纪录');
    await tester.ensureVisible(sports);
    await tester.tap(sports);
    await tester.pumpAndSettle();
    expect(selected, MediaKind.sports);
    expect(tester.widget<ChoiceChip>(sports).selected, isTrue);
    final all = find.widgetWithText(ChoiceChip, '全部');
    await tester.ensureVisible(all);
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(selected, isNull);
    expect(tester.widget<ChoiceChip>(all).selected, isTrue);
  });
}
