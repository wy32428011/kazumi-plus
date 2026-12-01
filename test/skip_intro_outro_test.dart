import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/pages/player/player_skip_banner.dart';
import 'package:kazumi/pages/player/player_skip_sheet.dart';
import 'package:kazumi/pages/settings/player_settings.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/player/skip_intro_outro_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.directory);
  final Directory directory;
  @override
  Future<String> getApplicationSupportPath() async => directory.path;
}

SkipIntroOutroStore _memoryStore({
  bool masterEnabled = true,
  SkipIntroOutroConfig globalDefault = SkipIntroOutroConfig.disabled,
  Map<String, SkipIntroOutroConfig>? initialOverrides,
}) {
  var enabled = masterEnabled;
  var global = globalDefault;
  final overrides = <String, SkipIntroOutroConfig>{...?initialOverrides};
  return SkipIntroOutroStore.custom(
    readGlobal: () => (enabled, global),
    writeGlobal: (nextEnabled, nextDefault) async {
      enabled = nextEnabled;
      global = nextDefault;
    },
    readOverride: (workKey) => overrides[workKey],
    writeOverride: (workKey, config) async {
      if (config == null) {
        overrides.remove(workKey);
      } else {
        overrides[workKey] = config;
      }
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('时间解析与配置策略', () {
    test('parseSkipDurationInput 与 formatSkipSeconds 边界行为正确', () {
      expect(parseSkipDurationInput('90'), 90);
      expect(parseSkipDurationInput('1:30'), 90);
      expect(parseSkipDurationInput('0'), 0);
      expect(parseSkipDurationInput('0:00'), 0);
      expect(parseSkipDurationInput('999'), SkipIntroOutroConfig.maxSeconds);
      expect(parseSkipDurationInput('12:00'), SkipIntroOutroConfig.maxSeconds);
      expect(parseSkipDurationInput(''), isNull);
      expect(parseSkipDurationInput('abc'), isNull);
      expect(parseSkipDurationInput('1:60'), isNull);
      expect(parseSkipDurationInput('-5'), isNull);

      expect(formatSkipSeconds(0), '关闭');
      expect(formatSkipSeconds(30), '0:30');
      expect(formatSkipSeconds(90), '1:30');
      expect(formatSkipSeconds(600), '10:00');
    });

    test('全局默认仅对多集非电影生效，单作品覆盖优先级最高且压制电影片尾', () async {
      final store = _memoryStore(
        masterEnabled: true,
        globalDefault: const SkipIntroOutroConfig(
          introSeconds: 90,
          outroSeconds: 60,
        ),
      );

      final tvRes = store.resolve(
        workKey: 'media:tv1',
        isMovie: false,
        hasMultipleEpisodes: true,
      );
      expect(tvRes.isWorkOverride, isFalse);
      expect(
        tvRes.config,
        const SkipIntroOutroConfig(introSeconds: 90, outroSeconds: 60),
      );

      final singleDocRes = store.resolve(
        workKey: 'media:doc1',
        isMovie: false,
        hasMultipleEpisodes: false,
      );
      expect(singleDocRes.config, SkipIntroOutroConfig.disabled);

      final movieRes = store.resolve(
        workKey: 'media:movie1',
        isMovie: true,
        hasMultipleEpisodes: false,
      );
      expect(movieRes.config, SkipIntroOutroConfig.disabled);

      await store.setWorkOverride(
        'media:movie1',
        const SkipIntroOutroConfig(introSeconds: 45, outroSeconds: 120),
      );
      final movieOverride = store.resolve(
        workKey: 'media:movie1',
        isMovie: true,
        hasMultipleEpisodes: false,
      );
      expect(movieOverride.isWorkOverride, isTrue);
      expect(
        movieOverride.config,
        const SkipIntroOutroConfig(introSeconds: 45, outroSeconds: 0),
      );

      await store.setWorkOverride('media:tv1', SkipIntroOutroConfig.disabled);
      final suppressedTv = store.resolve(
        workKey: 'media:tv1',
        isMovie: false,
        hasMultipleEpisodes: true,
      );
      expect(suppressedTv.isWorkOverride, isTrue);
      expect(suppressedTv.config, SkipIntroOutroConfig.disabled);

      await store.setAutoSkipEnabled(false);
      final disabledAll = store.resolve(
        workKey: 'media:tv2',
        isMovie: false,
        hasMultipleEpisodes: true,
      );
      expect(disabledAll.masterEnabled, isFalse);
      expect(disabledAll.config, SkipIntroOutroConfig.disabled);
    });
  });

  group('状态机护栏（续播保护、拖动防反跳、片尾倒计时、电影/SyncPlay禁用）', () {
    SkipEvaluationResult tick(
      SkipIntroOutroEvaluator eval, {
      String episodeKey = 'media:series|0|1|src1',
      int posSec = 0,
      int durSec = 1440,
      bool canInteract = true,
      bool isPlaying = true,
      bool isBuffering = false,
      bool isLoading = false,
      bool resumePending = false,
      bool hasActiveInteractiveSeek = false,
      bool isSyncPlayActive = false,
      bool isMovie = false,
      bool hasNextEpisode = true,
      int initialStartOffsetSeconds = 0,
      SkipIntroOutroConfig config = const SkipIntroOutroConfig(
        introSeconds: 90,
        outroSeconds: 60,
      ),
      bool masterEnabled = true,
    }) {
      return eval.onTick(
        episodeKey: episodeKey,
        position: Duration(seconds: posSec),
        duration: Duration(seconds: durSec),
        canInteract: canInteract,
        isPlaying: isPlaying,
        isBuffering: isBuffering,
        isLoading: isLoading,
        resumePending: resumePending,
        hasActiveInteractiveSeek: hasActiveInteractiveSeek,
        isSyncPlayActive: isSyncPlayActive,
        isMovie: isMovie,
        hasNextEpisode: hasNextEpisode,
        initialStartOffsetSeconds: initialStartOffsetSeconds,
        config: config,
        masterEnabled: masterEnabled,
      );
    }

    test('开播自动跳过片头并显示撤销条，撤销回 0:00 后不再反跳', () {
      final eval = SkipIntroOutroEvaluator();
      final res = tick(eval, posSec: 0);
      expect(res.seekTarget, const Duration(seconds: 90));
      expect(eval.banner?.kind, SkipBannerKind.introSkipped);
      expect(eval.banner?.headline, contains('1:30'));

      final undoTarget = eval.undoIntroSkip();
      expect(undoTarget, Duration.zero);
      expect(eval.banner, isNull);

      // 撤销回片头位置后，不得再次自动跳过。
      final afterUndo = tick(eval, posSec: 2);
      expect(afterUndo.seekTarget, isNull);
    });

    test('片头轻提示条 4 秒后自动收起', () {
      final eval = SkipIntroOutroEvaluator();
      expect(tick(eval, posSec: 1).seekTarget, const Duration(seconds: 90));
      expect(eval.banner?.kind, SkipBannerKind.introSkipped);
      for (var i = 0; i < SkipIntroOutroEvaluator.introBannerAutoHideTicks; i++) {
        tick(eval, posSec: 91 + i);
      }
      expect(eval.banner, isNull);
    });

    test('历史断点续播与手动拖动进度后禁止再次跳片头', () {
      final resumed = SkipIntroOutroEvaluator();
      final res = tick(
        resumed,
        posSec: 12,
        initialStartOffsetSeconds: 120,
      );
      expect(res.seekTarget, isNull);
      expect(resumed.introHandled, isTrue);

      final dragged = SkipIntroOutroEvaluator();
      dragged.markUserSeek(const Duration(seconds: 10));
      expect(tick(dragged, posSec: 10).seekTarget, isNull);
    });

    test('短片保护：片长不足时跳过片头和片尾都不触发', () {
      final eval = SkipIntroOutroEvaluator();
      final shortRes = tick(eval, posSec: 0, durSec: 100);
      expect(shortRes.seekTarget, isNull);
      expect(shortRes.shouldPlayNextEpisode, isFalse);
      final shortOutro = tick(eval, posSec: 90, durSec: 120);
      expect(eval.banner, isNull);
      expect(shortOutro.shouldPlayNextEpisode, isFalse);
    });

    test('片尾 3 秒倒计时触发下一集；留在本集可取消；切集重置状态', () {
      final eval = SkipIntroOutroEvaluator();
      // 跳过片头先消耗掉。
      expect(tick(eval, posSec: 0).seekTarget, const Duration(seconds: 90));
      // 进入片尾区（1440 - 60 = 1380）
      expect(tick(eval, posSec: 1380).shouldPlayNextEpisode, isFalse);
      expect(eval.banner?.kind, SkipBannerKind.outroCountdown);
      expect(eval.banner?.countdownSeconds, 3);
      expect(tick(eval, posSec: 1381).shouldPlayNextEpisode, isFalse);
      expect(eval.banner?.countdownSeconds, 2);
      expect(tick(eval, posSec: 1382).shouldPlayNextEpisode, isFalse);
      expect(eval.banner?.countdownSeconds, 1);
      final done = tick(eval, posSec: 1383);
      expect(done.shouldPlayNextEpisode, isTrue);
      expect(eval.banner, isNull);

      // 切换到第 2 集：重置状态并可取消片尾。
      expect(
        tick(eval, episodeKey: 'media:series|0|2|src2', posSec: 0).seekTarget,
        const Duration(seconds: 90),
      );
      tick(eval, episodeKey: 'media:series|0|2|src2', posSec: 1380);
      expect(eval.banner?.kind, SkipBannerKind.outroCountdown);
      eval.cancelOutroCountdown();
      expect(eval.banner, isNull);
      expect(
        tick(eval, episodeKey: 'media:series|0|2|src2', posSec: 1385)
            .shouldPlayNextEpisode,
        isFalse,
      );
    });

    test('电影、末集、SyncPlay、暂停与恢复期均不自动切集', () {
      final eval = SkipIntroOutroEvaluator();
      for (final scenario in [
        () => tick(eval, posSec: 1390, isMovie: true, hasNextEpisode: true),
        () => tick(eval, posSec: 1390, isMovie: false, hasNextEpisode: false),
        () => tick(eval, posSec: 1390, isSyncPlayActive: true),
        () => tick(eval, posSec: 1390, isPlaying: false),
        () => tick(eval, posSec: 1390, resumePending: true),
      ]) {
        eval.resetForEpisode('case_${scenario.hashCode}');
        final r = scenario();
        expect(r.shouldPlayNextEpisode, isFalse);
        expect(eval.banner?.kind, isNot(SkipBannerKind.outroCountdown));
      }
    });
  });

  group('存储隔离与全局重置测试', () {
    late Directory temp;
    late PathProviderPlatform originalPaths;

    setUpAll(() async {
      temp = await Directory.systemTemp.createTemp('skip-intro-test-');
      originalPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TestPaths(temp);
      Hive.init(temp.path);
      await Hive.openBox<dynamic>('setting', bytes: Uint8List(0));
      await GStorage.init();
      await Hive.openBox<String>(
        'plus_media_preferences_v1',
        bytes: Uint8List(0),
      );
      await Hive.openBox<String>(
        SourceMediaLibrary.workLinksBoxName,
        bytes: Uint8List(0),
      );
      await SourceMediaLibrary.instance.init();
    });

    tearDownAll(() async {
      await SourceMediaLibrary.instance.resetForTesting();
      await Hive.close();
      PathProviderPlatform.instance = originalPaths;
      await temp.delete(recursive: true);
    });

    test('动漫走 GStorage、影视走 SourceMediaLibrary，且重置播放器设置生效', () async {
      final store = SkipIntroOutroStore.instance;
      await store.setAutoSkipEnabled(false);
      await store.setGlobalDefault(
        const SkipIntroOutroConfig(introSeconds: 75, outroSeconds: 50),
      );
      expect(store.autoSkipEnabled, isFalse);
      expect(
        store.globalDefault,
        const SkipIntroOutroConfig(introSeconds: 75, outroSeconds: 50),
      );

      await store.setWorkOverride(
        'anime:2001',
        const SkipIntroOutroConfig(introSeconds: 85, outroSeconds: 90),
      );
      await store.setWorkOverride(
        'media:cluster:99',
        const SkipIntroOutroConfig(introSeconds: 40, outroSeconds: 30),
      );

      expect(
        store.getWorkOverride('anime:2001'),
        const SkipIntroOutroConfig(introSeconds: 85, outroSeconds: 90),
      );
      expect(
        SourceMediaLibrary.instance.preference('skip:anime:2001'),
        isNull,
      );
      expect(
        store.getWorkOverride('media:cluster:99'),
        const SkipIntroOutroConfig(introSeconds: 40, outroSeconds: 30),
      );
      expect(
        GStorage.getStringListSettingByName('skip_intro_outro_media:cluster:99'),
        isEmpty,
      );

      await store.setWorkOverride('anime:2001', null);
      expect(store.getWorkOverride('anime:2001'), isNull);

      await GStorage.resetPlayerSettings();
      expect(GStorage.getSetting(SettingsKeys.autoSkipIntroOutro), isTrue);
      expect(GStorage.getSetting(SettingsKeys.defaultSkipIntroSeconds), 0);
      expect(GStorage.getSetting(SettingsKeys.defaultSkipOutroSeconds), 0);
    });

    testWidgets('PlayerSettingsPage 展示跳过片头/片尾设置项并支持切换开关', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPaneScope(
            embedded: true,
            showBackButton: false,
            onBack: () {},
            child: const PlayerSettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.text('自动跳过片头片尾');
      await tester.scrollUntilVisible(toggle, 200);
      expect(toggle, findsOneWidget);

      await tester.scrollUntilVisible(find.text('默认跳过片头'), 200);
      expect(find.text('默认跳过片头'), findsOneWidget);
      expect(find.text('默认跳过片尾'), findsOneWidget);

      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(GStorage.getSetting(SettingsKeys.autoSkipIntroOutro), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Widget 集成测试', () {
    testWidgets('PlayerSkipPanel 支持捕获当前时间/剩余时间及电影禁用片尾', (tester) async {
      final store = _memoryStore(
        masterEnabled: true,
        globalDefault: const SkipIntroOutroConfig(
          introSeconds: 90,
          outroSeconds: 60,
        ),
      );
      var skippedTo = -1;
      var pos = const Duration(seconds: 72);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSkipPanel(
              workKey: 'media:tv-show',
              workTitle: '测试剧集',
              isMovie: false,
              hasMultipleEpisodes: true,
              readPosition: () => pos,
              readDuration: () => const Duration(minutes: 24),
              onSkipIntroNow: (sec) async => skippedTo = sec,
              store: store,
            ),
          ),
        ),
      );

      await tester.tap(find.textContaining('设为当前时间 (1:12)'));
      await tester.pumpAndSettle();
      expect(store.getWorkOverride('media:tv-show')?.introSeconds, 72);

      pos = const Duration(seconds: 1385);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSkipPanel(
              workKey: 'media:tv-show',
              workTitle: '测试剧集',
              isMovie: false,
              hasMultipleEpisodes: true,
              readPosition: () => pos,
              readDuration: () => const Duration(minutes: 24),
              onSkipIntroNow: (sec) async => skippedTo = sec,
              store: store,
            ),
          ),
        ),
      );
      final captureOutro = find.textContaining('设为当前剩余 (0:55)');
      await tester.ensureVisible(captureOutro);
      await tester.pumpAndSettle();
      await tester.tap(captureOutro);
      await tester.pumpAndSettle();
      expect(store.getWorkOverride('media:tv-show')?.outroSeconds, 55);

      final skipNow = find.textContaining('立即跳到片头结束 (1:12)');
      await tester.ensureVisible(skipNow);
      await tester.pumpAndSettle();
      await tester.tap(skipNow);
      await tester.pumpAndSettle();
      expect(skippedTo, 72);

      await tester.tap(find.text('恢复跟随全局默认'));
      await tester.pumpAndSettle();
      expect(store.getWorkOverride('media:tv-show'), isNull);

      // 电影模式下展示禁用片尾说明，不展示片尾设定按钮。
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerSkipPanel(
              workKey: 'media:movie-1',
              workTitle: '测试电影',
              isMovie: true,
              hasMultipleEpisodes: false,
              readPosition: () => const Duration(seconds: 30),
              readDuration: () => const Duration(minutes: 100),
              onSkipIntroNow: (_) async {},
              store: store,
            ),
          ),
        ),
      );
      expect(find.textContaining('电影不自动跳过片尾'), findsOneWidget);
      expect(find.text('跳过片尾'), findsNothing);
    });

    testWidgets('PlayerSkipBanner 不使用 BackdropFilter 并响应操作按钮', (tester) async {
      final eval = SkipIntroOutroEvaluator();
      var undoCalls = 0;
      var nextCalls = 0;
      var stayCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PlayerSkipBanner(
                  evaluator: eval,
                  disableAnimations: true,
                  onUndoIntroSkip: () {
                    if (eval.undoIntroSkip() != null) undoCalls++;
                  },
                  onSkipNextNow: () => nextCalls++,
                  onStayThisEpisode: () {
                    eval.cancelOutroCountdown();
                    stayCalls++;
                  },
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);

      eval.onTick(
        episodeKey: 'ep1',
        position: Duration.zero,
        duration: const Duration(seconds: 1440),
        canInteract: true,
        isPlaying: true,
        isBuffering: false,
        isLoading: false,
        resumePending: false,
        hasActiveInteractiveSeek: false,
        isSyncPlayActive: false,
        isMovie: false,
        hasNextEpisode: true,
        initialStartOffsetSeconds: 0,
        config: const SkipIntroOutroConfig(introSeconds: 90, outroSeconds: 60),
        masterEnabled: true,
      );
      await tester.pump();
      expect(find.text('撤销'), findsOneWidget);
      await tester.tap(find.text('撤销'));
      await tester.pump();
      expect(undoCalls, 1);

      eval.onTick(
        episodeKey: 'ep1',
        position: const Duration(seconds: 1380),
        duration: const Duration(seconds: 1440),
        canInteract: true,
        isPlaying: true,
        isBuffering: false,
        isLoading: false,
        resumePending: false,
        hasActiveInteractiveSeek: false,
        isSyncPlayActive: false,
        isMovie: false,
        hasNextEpisode: true,
        initialStartOffsetSeconds: 0,
        config: const SkipIntroOutroConfig(introSeconds: 90, outroSeconds: 60),
        masterEnabled: true,
      );
      await tester.pump();
      expect(find.text('立即下一集'), findsOneWidget);
      expect(find.text('留在本集'), findsOneWidget);
      await tester.tap(find.text('立即下一集'));
      await tester.tap(find.text('留在本集'));
      await tester.pump();
      expect(nextCalls, 1);
      expect(stayCalls, 1);
    });
  });
}
