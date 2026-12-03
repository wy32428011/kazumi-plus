import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/video/video_fullscreen_controller.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/live/live_stall_detector.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/failover_controller.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/platform/display_mode_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/async_serial_queue.dart';
import 'package:media_kit/media_kit.dart' show Player, PlayerLog, VideoParams;
import 'package:mobx/mobx.dart' show Observable, runInAction;

/// 监测短时间内连续出现的高频视频解码错误（如私有加密流引发的花屏/宏块损坏）。
class F1DecodeCorruptionTracker {
  F1DecodeCorruptionTracker({
    this.window = const Duration(seconds: 4),
    this.threshold = 12,
  });

  final Duration window;
  final int threshold;

  static final RegExp _severeErrorRx = RegExp(
    r'error while decoding mb|corrupt decoded frame|'
    r'top block unavailable for requested intra|'
    r'left block unavailable for requested intra|'
    r'decode_slice_header error|concealing \d+ .* errors|non-existing pps',
    caseSensitive: false,
  );

  final Queue<DateTime> _timestamps = Queue<DateTime>();
  bool _triggered = false;

  bool get triggered => _triggered;

  static bool isSevereVideoDecodeLog({
    required String prefix,
    required String level,
    required String text,
  }) {
    final p = prefix.toLowerCase();
    final l = level.toLowerCase();
    final isVideoDecoder =
        p.contains('ffmpeg/video') || p.contains('vd') || p.contains('lavc');
    final isErrorLevel = l == 'error' || l == 'fatal' || l == 'warn';
    if (!isVideoDecoder || !isErrorLevel) {
      return false;
    }
    return _severeErrorRx.hasMatch(text);
  }

  /// 记录一条播放器日志；若在时间窗口内达到严重解码错误阈值则首次返回 `true`。
  bool recordLog({
    required String prefix,
    required String level,
    required String text,
    DateTime? now,
  }) {
    if (_triggered) return false;
    if (!isSevereVideoDecodeLog(prefix: prefix, level: level, text: text)) {
      return false;
    }
    final ts = now ?? DateTime.now();
    _timestamps.addLast(ts);
    final cutoff = ts.subtract(window);
    while (_timestamps.isNotEmpty && _timestamps.first.isBefore(cutoff)) {
      _timestamps.removeFirst();
    }
    if (_timestamps.length >= threshold) {
      _triggered = true;
      return true;
    }
    return false;
  }

  void reset() {
    _timestamps.clear();
    _triggered = false;
  }
}

/// F1 赛事回放点播会话：支持多 CDN 解析切换、断点续播、防卡顿保进度热切与同站场次切换。
class F1ReplayPlaybackSession extends PlayerPresentationContext
    with ChangeNotifier
    implements PlayerSourceSwitchingFeatures {
  F1ReplayPlaybackSession({
    required this.args,
    required this.controls,
    required F1ReplayService replayService,
    LiveStallDetector? stallDetector,
  }) : _replayService = replayService,
       _stallDetector = stallDetector ?? LiveStallDetector() {
    controls.canInteract = () => canInteract;
    _autoFailoverEnabled = _readSettingOrDefault(
      SettingsKeys.autoFailoverEnabled,
      true,
    );
    _repository.addListener(_onDependencyChanged);
    _initPlaylist();
  }

  final F1ReplayPlaybackArgs args;
  @override
  final PlayerControlsController controls;
  final F1ReplayService _replayService;
  final LiveStallDetector _stallDetector;

  F1Repository get _repository => _replayService.repository;

  final _switches = AsyncSerialQueue();
  final _pip = Observable(false);

  late List<F1ReplayItem> _playlist;
  List<Road> _roadList = const [];
  int _itemIndex = 0;

  List<F1ResolvedStreamLine> _lines = const [];
  int _lineIndex = 0;
  final Set<String> _sessionFailedUrls = {};
  final Map<String, String> _sessionLineErrors = {};
  int _autoFailoverAttempts = 0;

  Timer? _startupWatchdog;
  Timer? _bannerAutoHideTimer;
  StreamSubscription<VideoParams>? _videoParamsSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerLog>? _logSub;
  Future<void>? _closeFuture;
  DateTime? _lastSavedAt;
  DateTime? _lineStartedAt;
  final F1DecodeCorruptionTracker _corruptionTracker =
      F1DecodeCorruptionTracker();

  int _generation = 0;
  int _readyGeneration = -1;
  bool _loading = true;
  bool _ready = false;
  bool _resumePending = false;
  int _pendingResumeSeconds = 0;
  int _initialStartOffsetSec = 0;
  bool _exiting = false;
  bool _disposed = false;
  bool _isSwitchingSource = false;
  bool _autoFailoverEnabled = true;
  String? _error;
  String _currentCdnGroup = '';
  VerifiedStreamProfile? _decodedProfile;
  FailoverBannerState? _failoverBanner;
  int? _lastLineIndexBeforeFailover;

  static T _readSettingOrDefault<T>(SettingKey<T> key, T fallback) {
    try {
      return GStorage.getSetting(key);
    } catch (_) {
      return fallback;
    }
  }

  void _initPlaylist() {
    if (args.playlist.isNotEmpty) {
      _playlist = List<F1ReplayItem>.of(args.playlist);
      if (!_playlist.any((e) => e.id == args.item.id)) {
        _playlist.insert(0, args.item);
      }
    } else {
      _playlist = [args.item];
    }
    _itemIndex = _playlist.indexWhere((e) => e.id == args.item.id);
    if (_itemIndex < 0) _itemIndex = 0;
    _roadList = [
      Road(
        name: 'F1 赛事回放',
        data: [for (final item in _playlist) item.id],
        identifier: [for (final item in _playlist) item.title],
      ),
    ];
  }

  F1ReplayItem get currentItem => _playlist[_itemIndex];

  F1ResolvedStreamLine? get currentLine {
    if (_lineIndex < 0 || _lineIndex >= _lines.length) return null;
    return _lines[_lineIndex];
  }

  void _onDependencyChanged() => _notify();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _isCurrent(int generation) =>
      !_disposed && !_exiting && generation == _generation;

  @override
  MediaKind? get mediaKind => MediaKind.f1;

  @override
  AnimePlayerFeatures? get animeFeatures => null;

  @override
  PlayerDanmakuFeatures? get danmakuFeatures => null;

  @override
  PlayerSourceSwitchingFeatures get sourceSwitchingFeatures => this;

  @override
  String get title => currentItem.title;

  @override
  String get src => currentLine?.url ?? '';

  @override
  List<Road> get roadList => _roadList;

  @override
  VideoEpisodeSelection get selectedEpisode =>
      VideoEpisodeSelection(episode: _itemIndex + 1, road: 0);

  @override
  VideoEpisodeSelection? get playingEpisode => _ready ? selectedEpisode : null;

  @override
  final fullscreen = VideoFullscreenController(
    applyFullscreen: DisplayModeService.applyVideoFullscreen,
  );

  @override
  bool get isPip => _pip.value;

  @override
  set isPip(bool value) {
    if (value == _pip.value) return;
    runInAction(() => _pip.value = value);
    _notify();
  }

  @override
  bool get loading => _loading;

  @override
  String? get errorMessage => _error;

  @override
  bool get resumePending => _resumePending;

  @override
  int get initialStartOffsetSeconds => _initialStartOffsetSec;

  @override
  bool get canInteract =>
      !_disposed &&
      !_exiting &&
      _ready &&
      !_loading &&
      _error == null &&
      _readyGeneration == _generation;

  @override
  String get mediaId => 'f1-replay:${currentItem.id}';

  @override
  String get sourceName => currentLine?.label ?? currentItem.source.label;

  @override
  String? get artworkUrl =>
      currentItem.coverUrl.isNotEmpty ? currentItem.coverUrl : null;

  @override
  String get nextSelectionTooltip => '下一场回放';

  @override
  String get sidePanelTooltip => '回放列表';

  // === PlayerSourceSwitchingFeatures ===

  @override
  Listenable get sourceChanges => this;

  @override
  String get currentSourceLabel {
    final line = currentLine;
    if (line == null) return currentItem.source.label;
    return line.label;
  }

  @override
  String get currentCdnGroup => _currentCdnGroup;

  @override
  bool get autoFailoverEnabled => _autoFailoverEnabled;

  @override
  SourceRecommendationStrategy get recommendationStrategy =>
      SourceRecommendationStrategy.speedFirst;

  @override
  AudioDubVariant get selectedDubVariant => AudioDubVariant.original;

  @override
  List<AudioDubVariant> get availableDubVariants => const [
    AudioDubVariant.original,
  ];

  @override
  bool get isSwitchingSource => _isSwitchingSource;

  @override
  bool get isDiscoveringSources => false;

  @override
  FailoverBannerState? get failoverBanner => _failoverBanner;

  @override
  List<PlayerSourceOption> get sourceOptions {
    return [
      for (var i = 0; i < _lines.length; i++) _buildOption(i, _lines[i]),
    ];
  }

  PlayerSourceOption _buildOption(int index, F1ResolvedStreamLine line) {
    final isCurrent = index == _lineIndex;
    final failed = _sessionFailedUrls.contains(line.url);
    final cdn = SourceHealthRepository.normalizeCdnGroup(line.url);
    final summary = [
      if (line.cdnNote.isNotEmpty) line.cdnNote,
      if (line.hostLabel.isNotEmpty) line.hostLabel,
    ].join(' · ');
    return PlayerSourceOption(
      id: index.toString(),
      ruleId: currentItem.source.name,
      sourceName: line.label,
      isCurrent: isCurrent,
      isPinned: false,
      probeStatus: isCurrent && _ready
          ? CandidateProbeStatus.ready
          : failed
          ? CandidateProbeStatus.failed
          : CandidateProbeStatus.idle,
      ttfbMs: _repository.lineLatencyMs(line.url),
      cdnGroup: cdn,
      isSameCdnAsCurrent:
          !isCurrent &&
          _currentCdnGroup.isNotEmpty &&
          cdn.isNotEmpty &&
          cdn == _currentCdnGroup,
      verifiedProfile: isCurrent ? _decodedProfile : null,
      episodeSummary: summary,
      errorReason: _sessionLineErrors[line.url] ?? '',
    );
  }

  @override
  Future<void> setAutoFailoverEnabled(bool enabled) async {
    if (_autoFailoverEnabled == enabled) return;
    _autoFailoverEnabled = enabled;
    try {
      await GStorage.putSetting<bool>(
        SettingsKeys.autoFailoverEnabled,
        enabled,
      );
    } catch (_) {}
    _notify();
  }

  @override
  Future<void> setRecommendationStrategy(
    SourceRecommendationStrategy strategy,
  ) async {}

  @override
  void selectDubVariant(AudioDubVariant variant) {}

  @override
  Future<void> switchToSource(String optionId) async {
    final idx = int.tryParse(optionId);
    if (idx == null || idx < 0 || idx >= _lines.length || _exiting) return;
    final currentPos = controls.playback.currentPosition.inSeconds;
    _sessionFailedUrls.remove(_lines[idx].url);
    _sessionLineErrors.remove(_lines[idx].url);
    _autoFailoverAttempts = 0;
    _isSwitchingSource = true;
    _notify();
    try {
      await _playLine(idx, startOffsetSeconds: currentPos);
    } finally {
      _isSwitchingSource = false;
      _notify();
    }
  }

  @override
  Future<void> togglePinSource(String optionId) async {}

  @override
  Future<void> openCaptchaVerification(
    BuildContext context,
    String optionId,
  ) async {}

  @override
  Future<void> refreshSources() async {
    await retry();
  }

  @override
  void dismissFailoverBanner() {
    _bannerAutoHideTimer?.cancel();
    _failoverBanner = null;
    _notify();
  }

  @override
  Future<void> undoLastFailover() async {
    final prev = _lastLineIndexBeforeFailover;
    dismissFailoverBanner();
    if (prev != null && prev >= 0 && prev < _lines.length) {
      await switchToSource(prev.toString());
    }
  }

  // === Lifecycle & Playback ===

  Future<void> start() async {
    if (_disposed || _exiting) return;
    final saved = args.startFromBeginning
        ? null
        : _repository.progressForReplay(currentItem.id);
    final resumeOffset =
        (saved != null && !saved.isNearlyFinished && saved.positionSeconds >= 8)
        ? saved.positionSeconds
        : 0;
    await _resolveAndPlay(startOffsetSeconds: resumeOffset);
  }

  @override
  Future<void> changeEpisode(
    int episode, {
    int currentRoad = 0,
    int offset = 0,
  }) async {
    if (_disposed || _exiting) return;
    final targetIdx = episode - 1;
    if (targetIdx < 0 || targetIdx >= _playlist.length) return;
    _persistProgressNow();
    _itemIndex = targetIdx;
    _lines = const [];
    _lineIndex = 0;
    _sessionFailedUrls.clear();
    _sessionLineErrors.clear();
    _autoFailoverAttempts = 0;
    _failoverBanner = null;
    _lastLineIndexBeforeFailover = null;
    final saved = offset > 0
        ? null
        : _repository.progressForReplay(currentItem.id);
    final startSec = offset > 0
        ? offset
        : (saved != null &&
                  !saved.isNearlyFinished &&
                  saved.positionSeconds >= 8
              ? saved.positionSeconds
              : 0);
    await _resolveAndPlay(startOffsetSeconds: startSec);
  }

  @override
  Future<void> retry({bool fromBeginning = false}) async {
    if (_disposed || _exiting) return;
    final pos = fromBeginning ? 0 : controls.playback.currentPosition.inSeconds;
    _sessionFailedUrls.clear();
    _sessionLineErrors.clear();
    _autoFailoverAttempts = 0;
    await _resolveAndPlay(startOffsetSeconds: pos);
  }

  Future<void> _resolveAndPlay({required int startOffsetSeconds}) async {
    final generation = ++_generation;
    _readyGeneration = -1;
    _ready = false;
    _loading = true;
    _error = null;
    _decodedProfile = null;
    _notify();

    try {
      final resolved = await _replayService.resolveReplay(currentItem);
      if (!_isCurrent(generation)) return;
      _lines = resolved.lines;
      _lineIndex = 0;
      await _playLine(
        0,
        startOffsetSeconds: startOffsetSeconds,
        existingGeneration: generation,
      );
    } catch (err) {
      if (!_isCurrent(generation)) return;
      _loading = false;
      _ready = false;
      _error = '解析 F1 回放视频流失败：$err';
      _notify();
    }
  }

  Future<void> _playLine(
    int targetLineIndex, {
    required int startOffsetSeconds,
    int? existingGeneration,
  }) async {
    if (_disposed || _exiting) return;
    if (_lines.isEmpty) {
      _loading = false;
      _ready = false;
      _error = '当前场次暂无可播放视频流，请重试。';
      _notify();
      return;
    }

    final clamped = targetLineIndex.clamp(0, _lines.length - 1);
    final generation = existingGeneration ?? ++_generation;
    _readyGeneration = -1;
    _ready = false;
    _decodedProfile = null;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    _corruptionTracker.reset();
    await _cancelPlayerSubs();

    await _switches.run(() async {
      if (!_isCurrent(generation)) return;
      await controls.stop();
      if (!_isCurrent(generation)) return;

      _lineIndex = clamped;
      final line = _lines[_lineIndex];
      _currentCdnGroup = SourceHealthRepository.normalizeCdnGroup(line.url);
      _loading = true;
      _error = null;
      _lineStartedAt = DateTime.now();
      _initialStartOffsetSec = startOffsetSeconds;

      // Android 遵循项目规范：在视频输出初始化后再 seek 并回读实际位置，确认前不覆盖旧记录。
      final deferSeek = Platform.isAndroid && startOffsetSeconds > 0;
      _resumePending = deferSeek;
      _pendingResumeSeconds = deferSeek ? startOffsetSeconds : 0;
      _notify();

      _startupWatchdog = Timer(const Duration(seconds: 12), () {
        if (!_isCurrent(generation) || _ready) return;
        _handleLineFailure(
          generation,
          '加载超时（12 秒未出画）',
          allowAutoFailover: _autoFailoverEnabled,
        );
      });

      try {
        final initialized = await controls.initialize(
          PlayerMediaInitParams(
            videoUrl: line.url,
            offset: deferSeek ? 0 : startOffsetSeconds,
            isLocalPlayback: false,
            httpHeaders: line.headers,
            adBlockerEnabled: false,
            referer: line.referer,
            mediaKind: MediaKind.f1,
            videoSourceFormat: line.format,
            failoverAware: _lines.length > 1,
            onPrioritySegmentFailure: (failure) {
              if (_isCurrent(generation) &&
                  _autoFailoverEnabled &&
                  _findNextLineIndex() != null) {
                _handleLineFailure(
                  generation,
                  '分片拉取受阻 (${failure.error})',
                  allowAutoFailover: true,
                );
              }
            },
          ),
          canInstall: () => _isCurrent(generation),
          honorPlatformDecoderFallback: true,
          onPlaybackError: (message) {
            if (_isCurrent(generation) && !_ready) {
              _handleLineFailure(
                generation,
                message,
                allowAutoFailover: _autoFailoverEnabled,
              );
            }
          },
        );
        if (!_isCurrent(generation) || !initialized) return;

        final player = controls.playback.mediaPlayer;
        if (player == null) {
          _handleLineFailure(
            generation,
            '播放器内核初始化失败',
            allowAutoFailover: _autoFailoverEnabled,
          );
          return;
        }
        _attachListeners(player, generation, line);
      } catch (err) {
        if (_isCurrent(generation)) {
          _handleLineFailure(
            generation,
            '$err',
            allowAutoFailover: _autoFailoverEnabled,
          );
        }
      }
    });
  }

  void _attachListeners(
    Player player,
    int generation,
    F1ResolvedStreamLine line,
  ) {
    _videoParamsSub = player.stream.videoParams.listen((event) {
      if (!_isCurrent(generation)) return;
      final w = event.dw ?? 0;
      final h = event.dh ?? 0;
      if (w <= 0 || h <= 0) return;

      final elapsed = _lineStartedAt != null
          ? DateTime.now().difference(_lineStartedAt!).inMilliseconds
          : null;
      _startupWatchdog?.cancel();
      _decodedProfile = VerifiedStreamProfile(
        width: w,
        height: h,
        provenance: StreamProfileProvenance.mpvTrackList,
        verifiedAt: DateTime.now(),
      );
      _repository.markLineSucceeded(line.url, latencyMs: elapsed);

      if (!_ready) {
        _ready = true;
        _readyGeneration = generation;
        _loading = false;
        _error = null;
        _autoFailoverAttempts = 0;

        if (_resumePending && _pendingResumeSeconds > 0) {
          final target = _pendingResumeSeconds;
          unawaited(_performDeferredAndroidResume(player, generation, target));
        }

        _stallDetector.startReady(
          hasBackupLine: _autoFailoverEnabled && _findNextLineIndex() != null,
          initialBuffering: player.state.buffering,
          initialPlaying: player.state.playing,
          onStallTriggered: (reason) {
            if (!_isCurrent(generation)) return;
            if (!_autoFailoverEnabled || _findNextLineIndex() == null) return;
            KazumiLogger().w(
              'F1ReplayPlaybackSession: ${currentItem.title} ${line.label} $reason，保留进度切往备用 CDN',
            );
            _handleLineFailure(generation, reason, allowAutoFailover: true);
          },
        );
      }
      _notify();
    });

    _bufferingSub = player.stream.buffering.listen((buffering) {
      if (!_isCurrent(generation) || !_ready) return;
      _stallDetector.updateHasBackupLine(
        _autoFailoverEnabled && _findNextLineIndex() != null,
      );
      _stallDetector.onBufferingChanged(
        buffering,
        isPlaying: player.state.playing,
      );
    });

    _playingSub = player.stream.playing.listen((playing) {
      if (!_isCurrent(generation) || !_ready) return;
      _stallDetector.onPlayingChanged(playing);
    });

    _logSub = player.stream.log.listen((event) {
      if (!_isCurrent(generation)) return;
      if (_corruptionTracker.recordLog(
        prefix: event.prefix,
        level: event.level,
        text: event.text,
      )) {
        KazumiLogger().w(
          'F1ReplayPlaybackSession: ${currentItem.title} ${line.label} 连续出现解码错误 (${event.prefix}: ${event.text})',
        );
        _handleLineFailure(
          generation,
          '检测到视频解码花屏/流异常',
          allowAutoFailover: _autoFailoverEnabled,
        );
      }
    });
  }

  Future<void> _performDeferredAndroidResume(
    Player player,
    int generation,
    int targetSeconds,
  ) async {
    try {
      await player.seek(Duration(seconds: targetSeconds));
      await _positionSub?.cancel();
      _positionSub = player.stream.position.listen((pos) {
        if (!_isCurrent(generation)) return;
        if ((pos.inSeconds - targetSeconds).abs() <= 15 ||
            pos.inSeconds >= targetSeconds) {
          _resumePending = false;
          _pendingResumeSeconds = 0;
          unawaited(_positionSub?.cancel());
          _positionSub = null;
          _notify();
        }
      });
    } catch (_) {
      if (_isCurrent(generation)) {
        _resumePending = false;
        _pendingResumeSeconds = 0;
        _notify();
      }
    }
  }

  void _handleLineFailure(
    int generation,
    String reason, {
    required bool allowAutoFailover,
  }) {
    if (!_isCurrent(generation)) return;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    unawaited(_cancelPlayerSubs());

    final line = currentLine;
    if (line != null) {
      _sessionFailedUrls.add(line.url);
      _sessionLineErrors[line.url] = reason;
    }

    if (allowAutoFailover && _autoFailoverAttempts < _lines.length) {
      final nextIndex = _findNextLineIndex();
      if (nextIndex != null) {
        _autoFailoverAttempts++;
        final prevIndex = _lineIndex;
        _lastLineIndexBeforeFailover = prevIndex;
        final resumeSec = controls.playback.currentPosition.inSeconds > 0
            ? controls.playback.currentPosition.inSeconds
            : _initialStartOffsetSec;
        _showFailoverBanner(
          FailoverBannerState(
            fromSourceName: _lines[prevIndex].label,
            toSourceName: _lines[nextIndex].label,
            reasonText: reason,
            tier: 2,
            canUndo: true,
            createdAt: DateTime.now(),
          ),
        );
        unawaited(_playLine(nextIndex, startOffsetSeconds: resumeSec));
        return;
      }
    }

    final shouldStopPlayer =
        _ready ||
        controls.playback.playerPlaying ||
        controls.playback.mediaPlayer != null;
    _ready = false;
    _loading = false;
    _error = '当前 F1 回放流暂时无法播放（$reason），请点击重试或切换其他回放线路。';
    _notify();
    if (shouldStopPlayer) {
      unawaited(
        _switches.run(() async {
          if (!_isCurrent(generation)) return;
          await controls.stop();
        }),
      );
    }
  }

  int? _findNextLineIndex() {
    for (var i = 0; i < _lines.length; i++) {
      if (i == _lineIndex) continue;
      if (!_sessionFailedUrls.contains(_lines[i].url)) return i;
    }
    return null;
  }

  void _showFailoverBanner(FailoverBannerState state) {
    _bannerAutoHideTimer?.cancel();
    _failoverBanner = state;
    _bannerAutoHideTimer = Timer(const Duration(seconds: 6), () {
      if (!_disposed) {
        _failoverBanner = null;
        _notify();
      }
    });
    _notify();
  }

  @override
  void onPlaybackTick() {
    if (_disposed || _exiting || !_ready || _resumePending) return;
    if (_readyGeneration != _generation) return;
    final now = DateTime.now();
    if (_lastSavedAt != null &&
        now.difference(_lastSavedAt!) < const Duration(seconds: 5)) {
      return;
    }
    _persistProgressNow();
  }

  void _persistProgressNow() {
    if (!_ready || _resumePending) return;
    final posSec = controls.playback.currentPosition.inSeconds;
    final durSec = controls.playback.duration.inSeconds > 0
        ? controls.playback.duration.inSeconds
        : currentItem.durationSeconds;
    if (posSec < 3) return;
    _lastSavedAt = DateTime.now();
    unawaited(
      _repository.saveReplayProgress(
        item: currentItem,
        positionSeconds: posSec,
        durationSeconds: durSec,
      ),
    );
  }

  @override
  Widget buildCollectionButton(
    BuildContext context,
    PlayerPanelHold Function() acquirePlayerPanelHold,
  ) {
    return ListenableBuilder(
      listenable: _repository,
      builder: (context, _) {
        final collected = _repository.isReplayFavorite(currentItem.id);
        return IconButton(
          tooltip: collected ? '取消收藏回放' : '收藏本场回放',
          onPressed: () async {
            await _repository.toggleReplayFavorite(currentItem.id);
            if (!context.mounted) return;
            KazumiDialog.showToast(
              message: _repository.isReplayFavorite(currentItem.id)
                  ? '已收藏本场 F1 回放'
                  : '已取消收藏',
            );
          },
          icon: Icon(
            collected ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            color: collected ? const Color(0xFFE5B95C) : Colors.white,
          ),
        );
      },
    );
  }

  Future<void> _cancelPlayerSubs() async {
    await _videoParamsSub?.cancel();
    _videoParamsSub = null;
    await _bufferingSub?.cancel();
    _bufferingSub = null;
    await _playingSub?.cancel();
    _playingSub = null;
    await _positionSub?.cancel();
    _positionSub = null;
    await _logSub?.cancel();
    _logSub = null;
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _persistProgressNow();
    _exiting = true;
    ++_generation;
    _readyGeneration = -1;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    _bannerAutoHideTimer?.cancel();
    _notify();
    try {
      await _cancelPlayerSubs();
      await _switches.run(controls.stop);
    } catch (error) {
      KazumiLogger().w('F1 回放播放器停止失败，继续释放资源', error: error);
    }
    _ready = false;
    try {
      await fullscreen.close();
    } catch (error) {
      KazumiLogger().w('F1 回放播放器全屏状态释放失败', error: error);
    } finally {
      controls.beginShutdown();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _repository.removeListener(_onDependencyChanged);
    unawaited(close());
    super.dispose();
  }
}
