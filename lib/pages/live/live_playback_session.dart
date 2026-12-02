import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/video/video_fullscreen_controller.dart';
import 'package:kazumi/services/live/live_channel_normalizer.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/live/live_stall_detector.dart';
import 'package:kazumi/services/live/live_stream_prober.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/failover_controller.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/platform/display_mode_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/utils/async_serial_queue.dart';
import 'package:kazumi/utils/http_headers.dart';
import 'package:media_kit/media_kit.dart' show Player, VideoParams;
import 'package:mobx/mobx.dart' show Observable, runInAction;

/// 直播频道播放会话：复用统一播放器能力，承载跨源线路排优、8 秒起播看门狗与自动顺延切线容灾。
class LivePlaybackSession extends PlayerPresentationContext
    with ChangeNotifier
    implements PlayerSourceSwitchingFeatures {
  LivePlaybackSession({
    required this.args,
    required this.controls,
    required LiveSourceService sourceService,
    LiveStreamProber? prober,
    LiveStallDetector? stallDetector,
  }) : _sourceService = sourceService,
       _prober = prober ?? LiveStreamProber(),
       _stallDetector = stallDetector ?? LiveStallDetector() {
    controls.canInteract = () => canInteract;
    _autoFailoverEnabled = _readSettingOrDefault(
      SettingsKeys.autoFailoverEnabled,
      true,
    );
    _repository.addListener(_onDependencyChanged);
    _epg.addListener(_onDependencyChanged);
    _initGroupsAndSelection();
  }

  final LivePlaybackArgs args;
  @override
  final PlayerControlsController controls;
  final LiveSourceService _sourceService;
  final LiveStreamProber _prober;
  final LiveStallDetector _stallDetector;

  LiveRepository get _repository => _sourceService.repository;
  LiveEpgService get _epg => _sourceService.epgService;

  final _switches = AsyncSerialQueue();
  final _pip = Observable(false);

  late List<({String name, List<LiveChannel> channels})> _groups;
  List<Road> _roadList = const [];
  int _roadIndex = 0;
  int _channelIndex = 0;
  int _lineIndex = 0;

  final Set<String> _sessionFailedLineUrls = {};
  final Map<String, String> _sessionLineErrors = {};
  int _autoFailoverAttempts = 0;
  static const int _maxAutoFailoverAttempts = 5;

  Timer? _startupWatchdog;
  Timer? _bannerAutoHideTimer;
  Timer? _epgRefreshTimer;
  StreamSubscription<VideoParams>? _videoParamsSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;
  Future<void>? _closeFuture;
  DateTime? _lineStartedAt;

  int _generation = 0;
  int _readyGeneration = -1;
  bool _loading = true;
  bool _ready = false;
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

  void _initGroupsAndSelection() {
    final allChannels = _sourceService.channels;
    final groups = <({String name, List<LiveChannel> channels})>[];
    if (args.channels.isNotEmpty) {
      groups.add((
        name: args.groupName.isNotEmpty ? args.groupName : '当前分组',
        channels: args.channels,
      ));
    }
    for (final g in _sourceService.availableGroups) {
      if (g == args.groupName && args.channels.isNotEmpty) continue;
      final list = _sourceService.channelsForGroup(g);
      if (list.isNotEmpty) {
        groups.add((name: g, channels: list));
      }
    }
    if (groups.isEmpty && allChannels.isNotEmpty) {
      groups.add((name: '全部', channels: allChannels));
    }
    _groups = groups;
    _roadList = [
      for (final group in _groups)
        Road(
          name: group.name,
          data: [for (final ch in group.channels) ch.id],
          identifier: [for (final ch in group.channels) ch.name],
        ),
    ];

    if (_groups.isNotEmpty) {
      _roadIndex = 0;
      final idx = _groups[0].channels.indexWhere(
        (ch) => ch.id == args.channelId,
      );
      _channelIndex = idx >= 0 ? idx : 0;
    }
    _lineIndex = _pickInitialLineIndex(args.initialLineIndex);
  }

  LiveChannel? get currentChannel {
    if (_roadIndex < 0 || _roadIndex >= _groups.length) return null;
    final channels = _groups[_roadIndex].channels;
    if (_channelIndex < 0 || _channelIndex >= channels.length) return null;
    return channels[_channelIndex];
  }

  List<LiveStreamLine> get _lines => currentChannel?.lines ?? const [];

  LiveStreamLine? get currentLine {
    final lines = _lines;
    if (_lineIndex < 0 || _lineIndex >= lines.length) return null;
    return lines[_lineIndex];
  }

  int _pickInitialLineIndex(int? preferred) {
    final lines = _lines;
    if (lines.isEmpty) return 0;
    if (preferred != null && preferred >= 0 && preferred < lines.length) {
      return preferred;
    }
    for (var i = 0; i < lines.length; i++) {
      if (!_repository.isLineCoolingDown(lines[i].url)) {
        return i;
      }
    }
    return 0;
  }

  void _onDependencyChanged() {
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  bool _isCurrent(int generation) =>
      !_disposed && !_exiting && generation == _generation;

  @override
  MediaKind? get mediaKind => MediaKind.live;

  @override
  AnimePlayerFeatures? get animeFeatures => null;

  @override
  PlayerDanmakuFeatures? get danmakuFeatures => null;

  @override
  PlayerSourceSwitchingFeatures get sourceSwitchingFeatures => this;

  @override
  String get title => currentChannel?.name ?? '电视直播';

  @override
  String get src => currentLine?.url ?? '';

  @override
  List<Road> get roadList => _roadList;

  @override
  VideoEpisodeSelection get selectedEpisode =>
      VideoEpisodeSelection(episode: _channelIndex + 1, road: _roadIndex);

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
  bool get canInteract =>
      !_disposed &&
      !_exiting &&
      _ready &&
      !_loading &&
      _error == null &&
      _readyGeneration == _generation;

  @override
  String get mediaId => 'live:${currentChannel?.id ?? 'unknown'}';

  @override
  String get sourceName => currentLine?.subscriptionName ?? '电视直播';

  @override
  String? get artworkUrl {
    final logo = currentChannel?.logoUrl ?? '';
    return logo.isEmpty ? null : logo;
  }

  @override
  String? get liveProgramSummary {
    final ch = currentChannel;
    if (ch == null) return null;
    final prog = _epg.currentProgram(ch);
    return prog?.title;
  }

  // === PlayerSourceSwitchingFeatures ===

  @override
  Listenable get sourceChanges => this;

  @override
  String get currentSourceLabel {
    final lines = _lines;
    if (lines.isEmpty) return '直播线路';
    return '线路 ${_lineIndex + 1}/${lines.length}';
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
    final channel = currentChannel;
    if (channel == null) return const [];
    final pinnedUrl = _repository.pinnedLineUrl(channel.id);
    final lines = channel.lines;
    return [
      for (var i = 0; i < lines.length; i++)
        _buildOption(i, lines[i], pinnedUrl: pinnedUrl),
    ];
  }

  PlayerSourceOption _buildOption(
    int index,
    LiveStreamLine line, {
    required String? pinnedUrl,
  }) {
    final isCurrent = index == _lineIndex;
    final failed = _sessionFailedLineUrls.contains(line.url) ||
        _repository.isLineCoolingDown(line.url);
    final cdn = SourceHealthRepository.normalizeCdnGroup(line.url);
    final host = line.hostLabel;
    final kbps = _repository.lineThroughputKbps(line.url);
    final String? speedLabel = (kbps != null && kbps > 0)
        ? (kbps >= 1024
              ? '${(kbps / 1024).toStringAsFixed(1)} MB/s'
              : kbps < 180
              ? '低速 $kbps KB/s'
              : '$kbps KB/s')
        : null;
    final summaryParts = <String>[
      if (line.subscriptionName.isNotEmpty) line.subscriptionName,
      if (host.isNotEmpty) host,
      ?speedLabel,
      if (line.isIpv6) 'IPv6',
    ];
    return PlayerSourceOption(
      id: index.toString(),
      ruleId: line.subscriptionId,
      sourceName: '线路 ${index + 1} · ${line.subscriptionName}',
      isCurrent: isCurrent,
      isPinned: pinnedUrl != null && pinnedUrl == line.url,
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
      episodeSummary: summaryParts.join(' · '),
      errorReason: _sessionLineErrors[line.url] ?? (failed ? '近期连接失败' : ''),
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
    _sessionFailedLineUrls.remove(_lines[idx].url);
    _sessionLineErrors.remove(_lines[idx].url);
    _repository.clearLineFailure(_lines[idx].url);
    _autoFailoverAttempts = 0;
    _isSwitchingSource = true;
    _notify();
    try {
      await _startLine(idx, isManual: true);
    } finally {
      _isSwitchingSource = false;
      _notify();
    }
  }

  @override
  Future<void> togglePinSource(String optionId) async {
    final ch = currentChannel;
    final idx = int.tryParse(optionId);
    if (ch == null || idx == null || idx < 0 || idx >= _lines.length) return;
    final url = _lines[idx].url;
    final currentPinned = _repository.pinnedLineUrl(ch.id);
    if (currentPinned == url) {
      await _repository.setPinnedLineUrl(ch.id, null);
      KazumiDialog.showToast(message: '已取消固定默认线路');
    } else {
      await _repository.setPinnedLineUrl(ch.id, url);
      KazumiDialog.showToast(message: '已固定线路 ${idx + 1} 为本台优先线路');
    }
    _notify();
  }

  @override
  Future<void> openCaptchaVerification(
    BuildContext context,
    String optionId,
  ) async {}

  @override
  Future<void> refreshSources() async {
    final ch = currentChannel;
    if (ch == null) return;
    _sessionFailedLineUrls.clear();
    _sessionLineErrors.clear();
    _repository.clearChannelFailures(ch.lines.map((l) => l.url));
    _autoFailoverAttempts = 0;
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
    _epgRefreshTimer ??= Timer.periodic(
      const Duration(minutes: 1),
      (_) => _notify(),
    );
    await _startLine(
      _lineIndex,
      allowPreRace: args.initialLineIndex == null,
    );
  }

  @override
  Future<void> changeEpisode(
    int episode, {
    int currentRoad = 0,
    int offset = 0,
  }) async {
    if (_disposed || _exiting) return;
    if (currentRoad < 0 || currentRoad >= _groups.length) return;
    final list = _groups[currentRoad].channels;
    final targetIdx = episode - 1;
    if (targetIdx < 0 || targetIdx >= list.length) return;

    _roadIndex = currentRoad;
    _channelIndex = targetIdx;
    _sessionFailedLineUrls.clear();
    _sessionLineErrors.clear();
    _autoFailoverAttempts = 0;
    _failoverBanner = null;
    _lastLineIndexBeforeFailover = null;
    _lineIndex = _pickInitialLineIndex(null);
    await _startLine(_lineIndex, allowPreRace: true);
  }

  @override
  Future<void> retry({bool fromBeginning = false}) async {
    if (_disposed || _exiting) return;
    final line = currentLine;
    if (line != null) {
      _sessionFailedLineUrls.remove(line.url);
      _sessionLineErrors.remove(line.url);
      _repository.clearLineFailure(line.url);
    }
    _autoFailoverAttempts = 0;
    await _startLine(_lineIndex, isManual: true);
  }

  bool _isLinePreverified(LiveStreamLine line) =>
      LiveChannelNormalizer.isKnownFastCdn(line.url) ||
      _repository.hasFreshFastProbe(line.url, minKbps: 450);

  List<int> _raceCandidateIndices(List<LiveStreamLine> lines) {
    final fresh = <int>[];
    for (var i = 0; i < lines.length; i++) {
      final url = lines[i].url;
      if (!_sessionFailedLineUrls.contains(url) &&
          !_repository.isLineCoolingDown(url)) {
        fresh.add(i);
      }
    }
    if (fresh.isNotEmpty) return fresh;
    return [
      for (var i = 0; i < lines.length; i++)
        if (!_sessionFailedLineUrls.contains(lines[i].url)) i,
    ];
  }

  Future<void> _startLine(
    int targetLineIndex, {
    bool isManual = false,
    bool allowPreRace = false,
  }) async {
    if (_disposed || _exiting) return;
    final channel = currentChannel;
    if (channel == null || channel.lines.isEmpty) {
      _loading = false;
      _ready = false;
      _error = '当前频道暂无可用直播线路，请尝试刷新订阅或切换其他频道。';
      _notify();
      return;
    }

    final clampedIndex = targetLineIndex.clamp(0, channel.lines.length - 1);
    final generation = ++_generation;
    _readyGeneration = -1;
    _ready = false;
    _decodedProfile = null;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    await _videoParamsSub?.cancel();
    _videoParamsSub = null;
    await _completedSub?.cancel();
    _completedSub = null;
    await _bufferingSub?.cancel();
    _bufferingSub = null;
    await _playingSub?.cancel();
    _playingSub = null;

    await _switches.run(() async {
      if (!_isCurrent(generation)) return;

      await controls.stop();
      if (!_isCurrent(generation)) return;

      var resolvedIndex = clampedIndex;
      final pinnedUrl = _repository.pinnedLineUrl(channel.id);
      if (allowPreRace &&
          !isManual &&
          channel.lines.length > 1 &&
          pinnedUrl == null &&
          !_isLinePreverified(channel.lines[resolvedIndex])) {
        _loading = true;
        _error = null;
        _notify();
        final raceIndices = _raceCandidateIndices(channel.lines);
        if (raceIndices.length > 1) {
          final extendedRace = channel.lines.any(
            (l) => ProxyRoutingService.describeRouteForUrl(l.url).usesAnyProxy,
          );
          final race = await _prober.raceCandidates(
            channel.lines,
            candidateIndices: raceIndices,
            maxCandidates: 6,
            overallTimeout: Duration(milliseconds: extendedRace ? 5000 : 3000),
            onResult: (res) {
              _repository.recordLineProbe(
                res.url,
                reachable: res.reachable,
                ttfbMs: res.ttfbMs,
                throughputKbps: res.throughputKbps,
                now: res.probedAt,
              );
            },
          );
          if (!_isCurrent(generation)) return;
          if (race.bestIndex != null) {
            resolvedIndex = race.bestIndex!;
          }
        }
      }

      _lineIndex = resolvedIndex;
      final line = channel.lines[_lineIndex];
      _currentCdnGroup = SourceHealthRepository.normalizeCdnGroup(line.url);
      _loading = true;
      _error = null;
      _lineStartedAt = DateTime.now();
      _notify();

      final isProxied = ProxyRoutingService.describeRouteForUrl(
        line.url,
      ).usesAnyProxy;
      final watchdogSeconds = isProxied ? 15 : 9;
      _startupWatchdog = Timer(Duration(seconds: watchdogSeconds), () {
        if (!_isCurrent(generation) || _ready) return;
        _handleLineFailure(
          generation,
          '连接超时（$watchdogSeconds 秒未出画）',
          allowAutoFailover: _autoFailoverEnabled,
        );
      });

      final uri = Uri.tryParse(line.url);
      final isHls = uri?.path.toLowerCase().endsWith('.m3u8') == true;
      final headers = LivePlaylistParser.buildPlaybackHeaders(
        line.headers,
        fallbackUserAgent: getRandomUA(),
      );

      try {
        final initialized = await controls.initialize(
          PlayerMediaInitParams(
            videoUrl: line.url,
            offset: 0,
            isLocalPlayback: false,
            httpHeaders: headers,
            adBlockerEnabled: false,
            referer: line.headers['Referer'] ?? '',
            mediaKind: MediaKind.live,
            videoSourceFormat: isHls
                ? VideoSourceFormat.hls
                : VideoSourceFormat.auto,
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
        if (!_isCurrent(generation) || !initialized) {
          return;
        }

        final player = controls.playback.mediaPlayer;
        if (player == null) {
          _handleLineFailure(
            generation,
            '播放器内核初始化失败',
            allowAutoFailover: _autoFailoverEnabled,
          );
          return;
        }

        _attachPlayerListeners(player, generation, line, channel);
      } catch (error) {
        if (_isCurrent(generation)) {
          _handleLineFailure(
            generation,
            '$error',
            allowAutoFailover: _autoFailoverEnabled,
          );
        }
      }
    });
  }

  void _attachPlayerListeners(
    Player player,
    int generation,
    LiveStreamLine line,
    LiveChannel channel,
  ) {
    unawaited(_videoParamsSub?.cancel());
    unawaited(_bufferingSub?.cancel());
    unawaited(_playingSub?.cancel());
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
      final cachedKbps = _repository.lineThroughputKbps(line.url);
      if (cachedKbps == null || cachedKbps >= 180) {
        _repository.markLineSucceeded(line.url, latencyMs: elapsed);
      }
      if (!_ready) {
        _ready = true;
        _readyGeneration = generation;
        _loading = false;
        _error = null;
        _autoFailoverAttempts = 0;
        _stallDetector.startReady(
          hasBackupLine:
              _autoFailoverEnabled &&
              _findNextCandidateIndex(channel.lines) != null,
          initialBuffering: player.state.buffering,
          initialPlaying: player.state.playing,
          onStallTriggered: (reason) {
            if (!_isCurrent(generation)) return;
            if (!_autoFailoverEnabled ||
                _findNextCandidateIndex(channel.lines) == null) {
              return;
            }
            KazumiLogger().w(
              'LivePlaybackSession: ${channel.name} 线路 ${_lineIndex + 1} $reason，触发自动换线',
            );
            _handleLineFailure(
              generation,
              reason,
              allowAutoFailover: _autoFailoverEnabled,
            );
          },
        );
        unawaited(_repository.recordRecentChannel(channel.id));
      }
      _notify();
    });

    _bufferingSub = player.stream.buffering.listen((buffering) {
      if (!_isCurrent(generation) || !_ready) return;
      _stallDetector.updateHasBackupLine(
        _autoFailoverEnabled && _findNextCandidateIndex(channel.lines) != null,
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

    _completedSub = player.stream.completed.listen((completed) {
      if (!completed || !_isCurrent(generation)) return;
      // 直播流异常中断 EOF 时自动尝试切线或报错。
      _handleLineFailure(
        generation,
        '直播流已断开',
        allowAutoFailover: _autoFailoverEnabled,
      );
    });
  }

  void _handleLineFailure(
    int generation,
    String reason, {
    required bool allowAutoFailover,
  }) {
    if (!_isCurrent(generation)) return;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    unawaited(_bufferingSub?.cancel());
    _bufferingSub = null;
    unawaited(_playingSub?.cancel());
    _playingSub = null;

    final channel = currentChannel;
    final line = currentLine;
    if (line != null) {
      _sessionFailedLineUrls.add(line.url);
      _sessionLineErrors[line.url] = reason;
      _repository.markLineFailed(line.url);
    }

    if (allowAutoFailover &&
        channel != null &&
        _autoFailoverAttempts < _maxAutoFailoverAttempts) {
      final nextIndex = _findNextCandidateIndex(channel.lines);
      if (nextIndex != null) {
        _autoFailoverAttempts++;
        final prevIndex = _lineIndex;
        _lastLineIndexBeforeFailover = prevIndex;
        _showFailoverBanner(
          FailoverBannerState(
            fromSourceName: '线路 ${prevIndex + 1}',
            toSourceName: '线路 ${nextIndex + 1}/${channel.lines.length}',
            reasonText: reason,
            tier: 2,
            canUndo: true,
            createdAt: DateTime.now(),
          ),
        );
        KazumiLogger().i(
          'LivePlaybackSession: ${channel.name} 线路 ${prevIndex + 1} 失败 ($reason)，自动切换至线路 ${nextIndex + 1}',
        );
        unawaited(_startLine(nextIndex));
        return;
      }
    }

    _ready = false;
    _loading = false;
    _error = channel != null && channel.lines.length > 1
        ? '当前频道已尝试多条线路仍无法播放（$reason），请重试或打开线路列表手动选择。'
        : '直播流暂时无法连接（$reason），请重试或切换其他频道。';
    _notify();
  }

  int? _findNextCandidateIndex(List<LiveStreamLine> lines) {
    final primary = <int>[];
    final fallback = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (i == _lineIndex) continue;
      final url = lines[i].url;
      if (_sessionFailedLineUrls.contains(url)) continue;
      if (!_repository.isLineCoolingDown(url)) {
        primary.add(i);
      } else {
        fallback.add(i);
      }
    }
    final pool = primary.isNotEmpty ? primary : fallback;
    if (pool.isEmpty) return null;
    pool.sort((a, b) {
      final ka = _repository.lineThroughputKbps(lines[a].url) ?? -1;
      final kb = _repository.lineThroughputKbps(lines[b].url) ?? -1;
      if (ka != kb) return kb.compareTo(ka);
      return a.compareTo(b);
    });
    return pool.first;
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
  void onPlaybackTick() {}

  @override
  Widget buildCollectionButton(
    BuildContext context,
    PlayerPanelHold Function() acquirePlayerPanelHold,
  ) {
    return ListenableBuilder(
      listenable: _repository,
      builder: (context, _) {
        final channel = currentChannel;
        final collected =
            channel != null && _repository.isFavorite(channel.id);
        return IconButton(
          tooltip: collected ? '取消收藏频道' : '收藏频道',
          onPressed: channel == null
              ? null
              : () async {
                  await _repository.toggleFavorite(channel.id);
                  if (!context.mounted) return;
                  KazumiDialog.showToast(
                    message: _repository.isFavorite(channel.id)
                        ? '已收藏 ${channel.name}'
                        : '已取消收藏 ${channel.name}',
                  );
                },
          icon: Icon(
            collected ? Icons.star_rounded : Icons.star_outline_rounded,
            color: collected ? const Color(0xFFE5B95C) : Colors.white,
          ),
        );
      },
    );
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _exiting = true;
    ++_generation;
    _readyGeneration = -1;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    _bannerAutoHideTimer?.cancel();
    _epgRefreshTimer?.cancel();
    _notify();
    try {
      await _videoParamsSub?.cancel();
      _videoParamsSub = null;
      await _completedSub?.cancel();
      _completedSub = null;
      await _bufferingSub?.cancel();
      _bufferingSub = null;
      await _playingSub?.cancel();
      _playingSub = null;
      await _switches.run(controls.stop);
    } catch (error) {
      KazumiLogger().w('直播播放器停止失败，继续释放页面资源', error: error);
    }
    _ready = false;
    try {
      await fullscreen.close();
    } catch (error) {
      KazumiLogger().w('直播播放器全屏状态释放失败', error: error);
    } finally {
      controls.beginShutdown();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _repository.removeListener(_onDependencyChanged);
    _epg.removeListener(_onDependencyChanged);
    unawaited(close());
    super.dispose();
  }
}
