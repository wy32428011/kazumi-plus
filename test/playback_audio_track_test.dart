import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/pages/player/player_audio_track_sheet.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/player/player_quality_sheet.dart';
import 'package:kazumi/services/player/audio_controller.dart';
import 'package:kazumi/services/player/playback_audio_track.dart';
import 'package:kazumi/services/player/playback_quality.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayer implements Player {
  _FakePlayer({
    List<AudioTrack> initialTracks = const [],
    AudioTrack? initialSelected,
    this.throwOnSetAudioTrack = false,
  }) : _state = PlayerState(
         tracks: Tracks(audio: initialTracks),
         track: Track(audio: initialSelected ?? AudioTrack.auto()),
       );

  PlayerState _state;
  final bool throwOnSetAudioTrack;
  final List<AudioTrack> selectedHistory = [];
  final _tracksController = StreamController<Tracks>.broadcast();
  final _trackController = StreamController<Track>.broadcast();

  @override
  PlayerState get state => _state;

  @override
  PlatformPlayer? get platform => null;

  @override
  PlayerStream get stream => PlayerStream(
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    _trackController.stream,
    _tracksController.stream,
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
    const Stream.empty(),
  );

  void emitTracks(List<AudioTrack> audioTracks, {AudioTrack? selected}) {
    _state = _state.copyWith(
      tracks: Tracks(audio: audioTracks),
      track: selected != null ? Track(audio: selected) : _state.track,
    );
    _tracksController.add(_state.tracks);
    if (selected != null) {
      _trackController.add(_state.track);
    }
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    if (throwOnSetAudioTrack) {
      throw StateError('mock audio switch error');
    }
    selectedHistory.add(track);
    _state = _state.copyWith(track: _state.track.copyWith(audio: track));
    _trackController.add(_state.track);
  }

  @override
  Future<void> dispose() async {
    await _tracksController.close();
    await _trackController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAudioSwitchingFeatures extends ChangeNotifier
    implements PlayerAudioSwitchingFeatures {
  _FakeAudioSwitchingFeatures({
    required this.options,
  });

  final List<PlayerAudioSwitchOption> options;
  AudioTrackLanguage? currentLang = AudioTrackLanguage.english;
  String currentLabel = '英文原声';
  final List<String> switchedOptionIds = [];
  final List<AudioTrackLanguage> preferredSwitches = [];
  int refreshCalls = 0;

  @override
  Listenable get audioChanges => this;

  @override
  AudioTrackLanguage? get currentSourceAudioLanguage => currentLang;

  @override
  String get currentSourceAudioLabel => currentLabel;

  @override
  List<PlayerAudioSwitchOption> get externalAudioOptions => options;

  @override
  bool get isSwitchingAudioSource => false;

  @override
  bool get isDiscoveringAudioSources => false;

  @override
  String? get audioSwitchError => null;

  @override
  Future<bool> switchToAudioOption(PlayerAudioSwitchOption option) async {
    switchedOptionIds.add(option.id);
    if (option.language != null) {
      currentLang = option.language;
      currentLabel = option.label;
      notifyListeners();
    }
    return true;
  }

  @override
  Future<bool> switchToPreferredLanguage(AudioTrackLanguage language) async {
    preferredSwitches.add(language);
    return true;
  }

  @override
  Future<void> refreshAudioSources() async {
    refreshCalls++;
  }
}

void main() {
  group('playback_audio_track helpers', () {
    test('playableAudioTracks filters auto/no and deduplicates by id', () {
      final result = playableAudioTracks([
        AudioTrack.auto(),
        AudioTrack.no(),
        const AudioTrack('1', '国语', 'zh'),
        const AudioTrack('1', 'Duplicate', 'zh'),
        const AudioTrack('2', 'English', 'en'),
      ]);
      expect(result.map((t) => t.id).toList(), ['1', '2']);
    });

    test('classifies Chinese, English, Japanese, Korean and avoids false positives', () {
      expect(classifyAudioLanguageText('zh'), AudioTrackLanguage.chinese);
      expect(classifyAudioLanguageText('zho'), AudioTrackLanguage.chinese);
      expect(classifyAudioLanguageText('chi'), AudioTrackLanguage.chinese);
      expect(classifyAudioLanguageText('cmn'), AudioTrackLanguage.chinese);
      expect(classifyAudioLanguageText('zh-Hans'), AudioTrackLanguage.chinese);
      expect(classifyAudioLanguageText('zh_CN'), AudioTrackLanguage.chinese);
      expect(classifyAudioLanguageText('en'), AudioTrackLanguage.english);
      expect(classifyAudioLanguageText('eng'), AudioTrackLanguage.english);
      expect(classifyAudioLanguageText('en-US'), AudioTrackLanguage.english);
      expect(classifyAudioLanguageText('ja'), AudioTrackLanguage.japanese);
      expect(classifyAudioLanguageText('ko'), AudioTrackLanguage.korean);

      // 字幕词不误判为音轨语言
      expect(classifyAudioLanguageText('HD中字'), isNull);
      expect(classifyAudioLanguageText('中英双字'), isNull);
      expect(classifyAudioLanguageText('English Subtitles'), isNull);
      expect(classifyAudioLanguageText('und'), isNull);
      expect(classifyAudioLanguageText(''), isNull);
      expect(classifyAudioLanguageText('中英双语配音'), isNull);

      expect(
        classifyAudioTrackLanguage(const AudioTrack('1', '国语配音', 'und')),
        AudioTrackLanguage.chinese,
      );
      expect(
        classifyAudioTrackLanguage(const AudioTrack('2', 'Original', 'eng')),
        AudioTrackLanguage.english,
      );
      expect(
        classifyAudioTrackLanguage(const AudioTrack('3', 'Track 3', 'und')),
        isNull,
      );
    });

    test('formats labels, technical subtitles, and mpv alang preference', () {
      expect(
        audioTrackLabel(const AudioTrack('1', '国语配音', 'zh')),
        '中文 · 国语配音',
      );
      expect(
        audioTrackLabel(const AudioTrack('2', 'Chinese', 'zh')),
        '中文',
      );
      expect(
        audioTrackLabel(const AudioTrack('3', null, 'und')),
        '音轨 3',
      );
      expect(
        audioTrackSubtitle(
          const AudioTrack(
            '1',
            null,
            'zh',
            codec: 'aac',
            channelscount: 6,
            samplerate: 48000,
            bitrate: 192000,
          ),
        ),
        'AAC · 5.1 · 48 kHz · 192 kbps',
      );

      expect(
        AudioTrackLanguagePreference.parse('zh'),
        AudioTrackLanguagePreference.chinese,
      );
      expect(
        AudioTrackLanguagePreference.parse('en'),
        AudioTrackLanguagePreference.english,
      );
      expect(
        AudioTrackLanguagePreference.parse('unknown'),
        AudioTrackLanguagePreference.auto,
      );
      expect(AudioTrackLanguagePreference.auto.mpvAlang, isNull);
      expect(
        AudioTrackLanguagePreference.chinese.mpvAlang,
        contains('zh,zho,chi'),
      );
      expect(
        AudioTrackLanguagePreference.english.mpvAlang,
        contains('en,eng'),
      );
    });
  });

  group('PlaybackAudioTrackController', () {
    test('auto-applies preferred language once and respects manual selection', () async {
      const en = AudioTrack('1', 'English', 'en');
      const zh = AudioTrack('2', '国语配音', 'zh');
      final player = _FakePlayer(
        initialTracks: [AudioTrack.auto(), AudioTrack.no(), en, zh],
        initialSelected: en,
      );
      final controller = PlaybackAudioTrackController(canInteract: () => true);
      addTearDown(() async {
        controller.dispose();
        await player.dispose();
      });

      controller.attach(
        player,
        preference: AudioTrackLanguagePreference.chinese,
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.selectedId, '2');
      expect(controller.selectedLanguage, AudioTrackLanguage.chinese);
      expect(player.selectedHistory, [zh]);

      // 手动切回英文后，后续 tracks 事件不再自动覆写为用户未选的轨道。
      final ok = await controller.select(en);
      expect(ok, isTrue);
      expect(controller.selectedId, '1');
      player.emitTracks([AudioTrack.auto(), en, zh], selected: en);
      await Future<void>.delayed(Duration.zero);
      expect(controller.selectedId, '1');
      expect(player.selectedHistory.last, en);
    });

    test('handles selection errors and ignores calls after detach', () async {
      const en = AudioTrack('1', 'English', 'en');
      const zh = AudioTrack('2', '中文', 'zh');
      final player = _FakePlayer(
        initialTracks: [en, zh],
        initialSelected: en,
        throwOnSetAudioTrack: true,
      );
      final controller = PlaybackAudioTrackController(canInteract: () => true);
      addTearDown(() async {
        controller.dispose();
        await player.dispose();
      });

      controller.attach(player);
      final ok = await controller.selectLanguage(AudioTrackLanguage.chinese);
      expect(ok, isFalse);
      expect(controller.error, isNotNull);

      controller.detach();
      expect(controller.tracks, isEmpty);
      expect(await controller.select(zh), isFalse);
    });
  });

  group('PlayerAudioTrackPanel widgets', () {
    for (final size in [const Size(375, 812), const Size(812, 375)]) {
      testWidgets('fits $size with 2x text scaler and dark theme without overflow', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const zh = AudioTrack('1', '国语配音', 'zh', codec: 'aac', channelscount: 2);
        const en = AudioTrack('2', 'Original', 'en', codec: 'aac', channelscount: 6);
        final player = _FakePlayer(
          initialTracks: [zh, en],
          initialSelected: en,
        );
        final controls = PlayerControlsController(
          shaderAssetService: ShaderAssetService(),
          audioController: AudioController(),
        );
        controls.playback.loading = false;
        controls.audioTrack.attach(player);

        final audioFeatures = _FakeAudioSwitchingFeatures(
          options: const [
            PlayerAudioSwitchOption(
              id: 'dub:original',
              label: '英文原声',
              subtitle: '2 个片源 · 按当前进度切换',
              sourceKind: PlayerAudioSwitchSourceKind.crossSourceVariant,
              isCurrent: true,
              language: AudioTrackLanguage.english,
              dubVariant: AudioDubVariant.original,
              sourceCount: 2,
            ),
            PlayerAudioSwitchOption(
              id: 'dub:mandarinDub',
              label: '中文（国语）',
              subtitle: '1 个片源 · 按当前进度切换',
              sourceKind: PlayerAudioSwitchSourceKind.crossSourceVariant,
              isCurrent: false,
              language: AudioTrackLanguage.chinese,
              dubVariant: AudioDubVariant.mandarinDub,
              sourceCount: 1,
            ),
          ],
        );

        addTearDown(() async {
          controls.dispose();
          audioFeatures.dispose();
          await player.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: PlayerAudioTrackPanel(
                controlsController: controls,
                audioFeatures: audioFeatures,
              ),
            ),
          ),
        );

        expect(find.text('音轨'), findsOneWidget);
        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('中文 · 国语配音'),
          150,
          scrollable: scrollable,
        );
        expect(find.text('中文 · 国语配音'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('英文 · Original'),
          150,
          scrollable: scrollable,
        );
        expect(find.text('英文 · Original'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('中文（国语）'),
          150,
          scrollable: scrollable,
        );
        expect(find.text('中文（国语）'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('tapping in-stream audio track switches track without reloading', (
      tester,
    ) async {
      const zh = AudioTrack('1', '国语配音', 'zh', codec: 'aac', channelscount: 2);
      const en = AudioTrack('2', 'Original', 'en', codec: 'aac', channelscount: 6);
      final player = _FakePlayer(
        initialTracks: [zh, en],
        initialSelected: en,
      );
      final controls = PlayerControlsController(
        shaderAssetService: ShaderAssetService(),
        audioController: AudioController(),
      );
      controls.playback.loading = false;
      controls.audioTrack.attach(player);
      addTearDown(() async {
        controls.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerAudioTrackPanel(controlsController: controls),
          ),
        ),
      );

      await tester.tap(find.text('中文 · 国语配音'));
      await tester.pumpAndSettle();

      expect(player.selectedHistory, [zh]);
      expect(controls.audioTrack.selectedId, '1');
      expect(controls.audioTrack.selectedLanguage, AudioTrackLanguage.chinese);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('single-track stream explains limitation and triggers preferred external source switch', (
      tester,
    ) async {
      const en = AudioTrack('1', null, 'en');
      final player = _FakePlayer(initialTracks: [en], initialSelected: en);
      final controls = PlayerControlsController(
        shaderAssetService: ShaderAssetService(),
        audioController: AudioController(),
      );
      controls.playback.loading = false;
      controls.audioTrack.attach(player);

      final audioFeatures = _FakeAudioSwitchingFeatures(
        options: const [
          PlayerAudioSwitchOption(
            id: 'dub:original',
            label: '英文原声',
            subtitle: '2 个片源 · 按当前进度切换',
            sourceKind: PlayerAudioSwitchSourceKind.crossSourceVariant,
            isCurrent: true,
            language: AudioTrackLanguage.english,
            dubVariant: AudioDubVariant.original,
            sourceCount: 2,
          ),
          PlayerAudioSwitchOption(
            id: 'dub:mandarinDub',
            label: '中文（国语）',
            subtitle: '1 个片源 · 按当前进度切换',
            sourceKind: PlayerAudioSwitchSourceKind.crossSourceVariant,
            isCurrent: false,
            language: AudioTrackLanguage.chinese,
            dubVariant: AudioDubVariant.mandarinDub,
            sourceCount: 1,
          ),
        ],
      );

      addTearDown(() async {
        controls.dispose();
        audioFeatures.dispose();
        await player.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerAudioTrackPanel(
              controlsController: controls,
              audioFeatures: audioFeatures,
            ),
          ),
        ),
      );

      expect(find.textContaining('当前流仅包含 1 条音轨'), findsOneWidget);
      await tester.tap(find.text('优先中文'));
      await tester.pumpAndSettle();

      expect(audioFeatures.preferredSwitches, [AudioTrackLanguage.chinese]);
      expect(
        controls.audioTrack.preference,
        AudioTrackLanguagePreference.chinese,
      );

      await tester.tap(find.text('中文（国语）'));
      await tester.pumpAndSettle();
      expect(audioFeatures.switchedOptionIds, ['dub:mandarinDub']);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('PlayerQualityDialog without controlsController preserves single-quality layout', (
      tester,
    ) async {
      final quality = PlaybackQualityController(canInteract: () => true);
      addTearDown(quality.dispose);
      quality.tracks = [const VideoTrack('1', null, null, w: 1920, h: 1080)];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlayerQualityDialog(controller: quality)),
        ),
      );

      expect(find.text('音轨与中英文语言'), findsNothing);
      expect(find.byType(ListTile), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  final fixture = Platform.environment['AUDIO_FIXTURE'];
  final libmpv = Platform.environment['QUALITY_LIBMPV'];
  test(
    'native dual-audio HLS track switch retains position, pause, and speed',
    () async {
      MediaKit.ensureInitialized(libmpv: libmpv);
      final player = Player(
        configuration: const PlayerConfiguration(
          vo: 'null',
          logLevel: MPVLogLevel.debug,
        ),
      );
      final audio = PlaybackAudioTrackController(canInteract: () => true);
      try {
        final native = player.platform as NativePlayer;
        await native.setProperty('ao', 'null');
        await configureHlsPlayback(native);
        await player.open(Media(fixture!), play: false);
        final watch = Stopwatch()..start();
        while (playableAudioTracks(player.state.tracks.audio).length < 2) {
          if (watch.elapsed > const Duration(seconds: 15)) {
            throw StateError('等待双音轨加载超时');
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        audio.attach(player);
        await player.setRate(1.25);
        await player.seek(const Duration(seconds: 4));
        final position = player.state.position;
        final zh = audio.tracks.firstWhere(
          (t) => classifyAudioTrackLanguage(t) == AudioTrackLanguage.chinese,
        );
        final en = audio.tracks.firstWhere(
          (t) => classifyAudioTrackLanguage(t) == AudioTrackLanguage.english,
        );
        expect(await audio.select(en), isTrue);
        expect(await audio.select(zh), isTrue);
        expect(player.state.playing, isFalse);
        expect(player.state.rate, 1.25);
        expect(
          (player.state.position - position).inMilliseconds.abs(),
          lessThan(500),
        );
      } finally {
        audio.dispose();
        await player.dispose();
      }
    },
    skip: fixture == null || libmpv == null
        ? '设置 AUDIO_FIXTURE 和 QUALITY_LIBMPV 可运行原生双音轨验证'
        : false,
  );
}
