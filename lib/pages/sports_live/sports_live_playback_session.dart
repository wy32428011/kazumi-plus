import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/video/video_fullscreen_controller.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/live/live_stall_detector.dart';
import 'package:kazumi/services/live/live_stream_prober.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/failover_controller.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/services/platform/display_mode_service.dart';
import 'package:kazumi/services/sports_live/sports_live_catalog.dart';
import 'package:kazumi/services/sports_live/sports_live_repository.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/utils/async_serial_queue.dart';
import 'package:kazumi/utils/http_headers.dart';
import 'package:media_kit/media_kit.dart' show Player, VideoParams;
import 'package:mobx/mobx.dart' show Observable, runInAction;

/// 体育赛事直播播放会话：播前 2.4 秒并发测速竞速 + 7 秒起播看门狗 + 播中防卡顿自动换线。
class SportsLivePlaybackSession extends PlayerPresentationContext
    with ChangeNotifier
    implements PlayerSourceSwitchingFeatures {
  SportsLivePlaybackSession({
    required this.args,
    required this.controls,
    required SportsLiveSourceService sourceService,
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
    _epg?.addListener(_onDependencyChanged);
    _initChannels();
  }

  final SportsLivePlaybackArgs args;
  @override
  final PlayerControlsController controls;
  final SportsLiveSourceService _sourceService;
  final LiveStreamProber _prober;
  final LiveStallDetector _stallDetector;

  SportsLiveRepository get _repository => _sourceService.repository;
  LiveEpgService? get _epg => _sourceService.epgService;

  final _switches = AsyncSerialQueue();
  final _pip = Observable(false);

  late List<LiveChannel> _channels;
  List<Road> _roadList = const [];
  int _channelIndex = 0;
  int _lineIndex = 0;

  final Set<String> _sessionFailedUrls = {};
  final Map<String, String> _sessionLineErrors = {};
  int _autoFailoverAttempts = 0;
  static const int _maxAutoFailoverAttempts = 6;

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

  void _initChannels() {
    _channels = args.channels.isNotEmpty
        ? List<LiveChannel>.of(args.channels)
        : List<LiveChannel>.of(_sourceService.channels);
    _roadList = [
      if (_channels.isNotEmpty)
        Road(
          name: '体育直播信号',
          data: [for (final ch in _channels) ch.id],
          identifier: [for (final ch in _channels) ch.name],
        ),
    ];
    final idx = _channels.indexWhere((c) => c.id == args.channelId);
    _channelIndex = idx >= 0 ? idx : 0;
    _lineIndex = _pickInitialLineIndex(args.initialLineIndex);
  }

  LiveChannel? get currentChannel {
    if (_channelIndex < 0 || _channelIndex >= _channels.length) return null;
    return _channels[_channelIndex];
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
      if (!_repository.isLineCoolingDown(lines[i].url)) return i;
    }
    return 0;
  }

  void _onDependencyChanged() => _notify();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _isCurrent(int generation) =>
      !_disposed && !_exiting && generation == _generation;

  /// 体育赛事直播沿用 `MediaKind.live` 低延迟与防点播错位参数，确保跳过 VOD 代理与进度条。
  @override
  MediaKind? get mediaKind => MediaKind.live;

  @override
  AnimePlayerFeatures? get animeFeatures => null;

  @override
  PlayerDanmakuFeatures? get danmakuFeatures => null;

  @override
  PlayerSourceSwitchingFeatures get sourceSwitchingFeatures => this;

  @override
  String get title => currentChannel?.name ?? '体育赛事直播';

  @override
  String get src => currentLine?.url ?? '';

  @override
  List<Road> get roadList => _roadList;

  @override
  VideoEpisodeSelection get selectedEpisode =>
      VideoEpisodeSelection(episode: _channelIndex + 1, road: 0);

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
  String get mediaId => 'sports-live:${currentChannel?.id ?? 'unknown'}';

  @override
  String get sourceName => currentLine?.subscriptionName ?? '赛事直播';

  @override
  String? get artworkUrl {
    final logo = currentChannel?.logoUrl ?? '';
    return logo.isEmpty ? null : logo;
  }

  @override
  String? get liveProgramSummary {
    final match = args.matchContext;
    final ch = currentChannel;
    if (ch == null) return match?.displayTitle;
    final prog = _epg?.currentProgram(ch);
    if (prog != null && prog.title.isNotEmpty) return prog.title;
    final entry = _sourceService.entryById(ch.id);
    if (match != null) {
      return '${match.leagueName} · ${match.displayTitle}';
    }
    return entry?.roleTag;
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
    final failed =
        _sessionFailedUrls.contains(line.url) ||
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
    _sessionFailedUrls.remove(_lines[idx].url);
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
      KazumiDialog.showToast(message: '已固定线路 ${idx + 1} 为本频道优先线路');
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
    _sessionFailedUrls.clear();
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
    final targetIdx = episode - 1;
    if (targetIdx < 0 || targetIdx >= _channels.length) return;

    _channelIndex = targetIdx;
    _sessionFailedUrls.clear();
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
      _sessionFailedUrls.remove(line.url);
      _sessionLineErrors.remove(line.url);
      _repository.clearLineFailure(line.url);
    }
    _autoFailoverAttempts = 0;
    await _startLine(_lineIndex, isManual: true);
  }

  bool _isLinePreverified(LiveStreamLine line) =>
      _repository.hasFreshFastProbe(line.url, minKbps: 550);

  List<int> _raceCandidateIndices(List<LiveStreamLine> lines) {
    final fresh = <int>[];
    for (var i = 0; i < lines.length; i++) {
      final url = lines[i].url;
      if (!_sessionFailedUrls.contains(url) &&
          !_repository.isLineCoolingDown(url)) {
        fresh.add(i);
      }
    }
    final pool = fresh.isNotEmpty
        ? fresh
        : [
            for (var i = 0; i < lines.length; i++)
              if (!_sessionFailedUrls.contains(lines[i].url)) i,
          ];
    pool.sort((a, b) {
      final fa = SportsLiveCatalog.isPreferredDomesticFastLine(lines[a].url);
      final fb = SportsLiveCatalog.isPreferredDomesticFastLine(lines[b].url);
      if (fa != fb) return fa ? -1 : 1;
      return a.compareTo(b);
    });
    return pool;
  }

  bool _isOverseasOrProxiedChannel(LiveChannel channel, {LiveStreamLine? line}) {
    final entry = _sourceService.entryById(channel.id);
    if (entry != null &&
        (entry.region == SportsRegionTag.international ||
            entry.region == SportsRegionTag.liveEvent ||
            entry.region == SportsRegionTag.custom)) {
      return true;
    }
    if (line != null &&
        ProxyRoutingService.describeRouteForUrl(line.url).usesAnyProxy) {
      return true;
    }
    if (line == null &&
        channel.lines.any(
          (l) => ProxyRoutingService.describeRouteForUrl(l.url).usesAnyProxy,
        )) {
      return true;
    }
    return false;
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
      _error = '当前体育信号暂无可用线路，请刷新源池或切换其他频道。';
      _notify();
      return;
    }

    unawaited(_repository.recordRecent(channel.id));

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
          final extendedRace = _isOverseasOrProxiedChannel(channel);
          final race = await _prober.raceCandidates(
            channel.lines,
            candidateIndices: raceIndices,
            maxCandidates: 8,
            overallTimeout: Duration(milliseconds: extendedRace ? 5500 : 3000),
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

      final extendedStartup = _isOverseasOrProxiedChannel(channel, line: line);
      final watchdogSeconds = extendedStartup ? 16 : 9;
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
              'SportsLivePlaybackSession: ${channel.name} 线路 ${_lineIndex + 1} $reason，触发自动换线',
            );
            _handleLineFailure(
              generation,
              reason,
              allowAutoFailover: _autoFailoverEnabled,
            );
          },
        );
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
      _sessionFailedUrls.add(line.url);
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
        unawaited(_startLine(nextIndex));
        return;
      }
    }

    _ready = false;
    _loading = false;
    _error = channel != null && channel.lines.length > 1
        ? '已尝试多条线路仍无法稳定播放（$reason），请重试或切换其他频道。'
        : '当前直播流暂时无法连接（$reason），请重试或切换其他赛事/频道。';
    _notify();
  }

  int? _findNextCandidateIndex(List<LiveStreamLine> lines) {
    final primary = <int>[];
    final fallback = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (i == _lineIndex) continue;
      final url = lines[i].url;
      if (_sessionFailedUrls.contains(url)) continue;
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
      final fa = SportsLiveCatalog.isPreferredDomesticFastLine(lines[a].url);
      final fb = SportsLiveCatalog.isPreferredDomesticFastLine(lines[b].url);
      if (fa != fb) return fa ? -1 : 1;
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
          tooltip: collected ? '取消收藏' : '收藏频道',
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
      KazumiLogger().w('体育赛事直播播放器停止失败，继续释放资源', error: error);
    }
    _ready = false;
    try {
      await fullscreen.close();
    } catch (error) {
      KazumiLogger().w('体育赛事直播播放器全屏状态释放失败', error: error);
    } finally {
      controls.beginShutdown();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _repository.removeListener(_onDependencyChanged);
    _epg?.removeListener(_onDependencyChanged);
    unawaited(close());
    super.dispose();
  }
}
