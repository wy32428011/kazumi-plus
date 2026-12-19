import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_panel_hold.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/pages/video/video_fullscreen_controller.dart';
import 'package:kazumi/services/live/live_stall_detector.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/failover_controller.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/platform/display_mode_service.dart';
import 'package:kazumi/services/short_drama/short_drama_preheater.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';
import 'package:kazumi/services/video_source/webview_video_source_service.dart';
import 'package:kazumi/utils/async_serial_queue.dart';
import 'package:kazumi/utils/http_headers.dart';
import 'package:media_kit/media_kit.dart' show Player, VideoParams;
import 'package:mobx/mobx.dart' show Observable, runInAction;

/// 红果短剧统一播放会话：支持直链 HLS/MP4 与 XPath 网页嗅探播放、多源热切、防卡顿保进度容灾、断点续播与播完自动连播下一集。
class ShortDramaPlaybackSession extends PlayerPresentationContext
    with ChangeNotifier
    implements PlayerSourceSwitchingFeatures {
  ShortDramaPlaybackSession({
    required this.args,
    required this.controls,
    required ShortDramaSourceService sourceService,
    LiveStallDetector? stallDetector,
    IVideoSourceService? videoSourceService,
    ShortDramaEpisodePreheater? preheater,
  }) : _sourceService = sourceService,
       _stallDetector = stallDetector ?? LiveStallDetector(),
       _videoSourceService = videoSourceService ?? WebViewVideoSourceService(),
       _preheater = preheater ?? ShortDramaEpisodePreheater() {
    controls.canInteract = () => canInteract;
    _autoFailoverEnabled = _readSettingOrDefault(
      SettingsKeys.autoFailoverEnabled,
      true,
    );
    _repository.addListener(_onDependencyChanged);
    _lines = List<ShortDramaResolvedLine>.of(args.lines);
    _lineIndex = _lines.isEmpty
        ? 0
        : args.initialLineIndex.clamp(0, _lines.length - 1);
    _episodeIndex = _clampEpisodeIndex(args.initialEpisodeIndex);
    _rebuildRoadList();
  }

  final ShortDramaPlaybackArgs args;
  @override
  final PlayerControlsController controls;
  final ShortDramaSourceService _sourceService;
  final LiveStallDetector _stallDetector;
  final IVideoSourceService _videoSourceService;
  final ShortDramaEpisodePreheater _preheater;

  ShortDramaRepository get _repository => _sourceService.repository;

  final _switches = AsyncSerialQueue();
  final _pip = Observable(false);

  late List<ShortDramaResolvedLine> _lines;
  int _lineIndex = 0;
  int _episodeIndex = 0;
  List<Road> _roadList = const [];

  final Set<String> _sessionFailedLineKeys = {};
  final Map<String, String> _sessionLineErrors = {};
  int _autoFailoverAttempts = 0;
  bool _autoAdvancing = false;

  Timer? _startupWatchdog;
  Timer? _bannerAutoHideTimer;
  Timer? _autoAdvanceTimer;
  StreamSubscription<VideoParams>? _videoParamsSub;
  StreamSubscription<int?>? _widthSub;
  StreamSubscription<int?>? _heightSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _positionSub;
  Future<void>? _closeFuture;
  DateTime? _lastSavedAt;
  DateTime? _lineStartedAt;

  int _generation = 0;
  int _readyGeneration = -1;
  bool _loading = true;
  bool _resolvingWebview = false;
  bool _ready = false;
  bool _resumePending = false;
  int _pendingResumeSeconds = 0;
  int _initialStartOffsetSec = 0;
  bool _exiting = false;
  bool _disposed = false;
  bool _pageVisible = true;
  bool _hasStartedOnce = false;
  bool _isSwitchingSource = false;
  bool _isDiscoveringSources = false;
  bool _autoFailoverEnabled = true;
  bool _endCardVisible = false;
  ShortDramaUpcomingNext? _upcomingNext;
  String? _error;
  String _currentCdnGroup = '';
  String _resolvedPlaybackUrl = '';
  String _lastDiagnosticError = '';
  int? _lastStartupElapsedMs;
  bool _lastUsedPreheatSeed = false;
  VerifiedStreamProfile? _decodedProfile;
  FailoverBannerState? _failoverBanner;
  int? _lastLineIndexBeforeFailover;

  /// 是否正在显示「本剧已看完」结束态推荐卡片。
  bool get endCardVisible => _endCardVisible;

  /// 是否处于「即将连播下一集」倒计时状态。
  ShortDramaUpcomingNext? get upcomingNext => _upcomingNext;

  /// 最近一次起播是否命中了下一集预热清单种子。
  bool get lastUsedPreheatSeed => _lastUsedPreheatSeed;

  /// 当前是否处于最后一集（或单集/合全集）。
  bool get isOnLastEpisode {
    final eps = currentLine?.episodes ?? const [];
    return eps.isEmpty || _episodeIndex + 1 >= eps.length;
  }

  /// 同步页面前后台可见性（后台时不触发下一集预热）。
  void setPageVisible(bool visible) {
    _pageVisible = visible;
  }

  /// 片尾伪时长守卫（参考 HGuoX v3.2.0）：拒绝将亚秒级异常短流误判为真实播完。
  static bool isValidCompletion({
    required Duration duration,
    required Duration position,
  }) {
    if (duration > Duration.zero && duration < const Duration(seconds: 2)) {
      return position >= const Duration(seconds: 1);
    }
    return true;
  }

  static T _readSettingOrDefault<T>(SettingKey<T> key, T fallback) {
    try {
      return GStorage.getSetting(key);
    } catch (_) {
      return fallback;
    }
  }

  int _clampEpisodeIndex(int rawIndex) {
    final eps = currentLine?.episodes ?? const [];
    if (eps.isEmpty) return 0;
    return rawIndex.clamp(0, eps.length - 1);
  }

  void _rebuildRoadList() {
    final eps = currentLine?.episodes ?? const [];
    _roadList = [
      if (eps.isNotEmpty)
        Road(
          name: currentLine!.displayName,
          data: [for (final ep in eps) ep.url],
          identifier: [for (final ep in eps) ep.title],
        ),
    ];
  }

  ShortDramaItem get item => args.item;

  ShortDramaResolvedLine? get currentLine {
    if (_lineIndex < 0 || _lineIndex >= _lines.length) return null;
    return _lines[_lineIndex];
  }

  ShortDramaEpisode? get currentEpisode {
    final eps = currentLine?.episodes ?? const [];
    if (_episodeIndex < 0 || _episodeIndex >= eps.length) return null;
    return eps[_episodeIndex];
  }

  void _onDependencyChanged() => _notify();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _isCurrent(int generation) =>
      !_disposed && !_exiting && generation == _generation;

  @override
  MediaKind? get mediaKind => MediaKind.shortDrama;

  @override
  AnimePlayerFeatures? get animeFeatures => null;

  @override
  PlayerDanmakuFeatures? get danmakuFeatures => null;

  @override
  PlayerSourceSwitchingFeatures get sourceSwitchingFeatures => this;

  @override
  String get title => item.title;

  @override
  String get src =>
      _resolvedPlaybackUrl.isNotEmpty ? _resolvedPlaybackUrl : (currentEpisode?.url ?? '');

  /// 当前是否正处于 WebView 网页嗅探解析视频流阶段。
  bool get resolvingWebview => _resolvingWebview;

  @override
  List<Road> get roadList => _roadList;

  @override
  VideoEpisodeSelection get selectedEpisode =>
      VideoEpisodeSelection(episode: _episodeIndex + 1, road: 0);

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
  String get mediaId => 'short-drama:${item.id}';

  @override
  String get sourceName => currentLine?.displayName ?? item.originLabel;

  @override
  String? get artworkUrl => item.coverUrl.isNotEmpty ? item.coverUrl : null;

  // === PlayerSourceSwitchingFeatures ===

  @override
  Listenable get sourceChanges => this;

  @override
  String get currentSourceLabel => currentLine?.displayName ?? '短剧线路';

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
  bool get isDiscoveringSources => _isDiscoveringSources;

  @override
  FailoverBannerState? get failoverBanner => _failoverBanner;

  @override
  List<PlayerSourceOption> get sourceOptions {
    final pinnedId = _repository.pinnedSourceId(item.id);
    return [
      for (var i = 0; i < _lines.length; i++)
        _buildOption(i, _lines[i], pinnedId: pinnedId),
    ];
  }

  PlayerSourceOption _buildOption(
    int index,
    ShortDramaResolvedLine line, {
    required String? pinnedId,
  }) {
    final isCurrent = index == _lineIndex;
    final failed = _sessionFailedLineKeys.contains(line.lineKey);
    final url = line.episodes.isNotEmpty ? line.episodes.first.url : '';
    final cooling = _repository.isResolvedLineCoolingDown(line);
    final cdn = SourceHealthRepository.normalizeCdnGroup(url);
    final epDesc = line.isMergedCollection
        ? '全集合集（1 集连播）'
        : '分集版（共 ${line.episodes.length} 集）';
    final summary = [
      epDesc,
      if (line.requiresWebviewSniff) '网页嗅探',
      if (cooling && !isCurrent) '冷却避让中',
      if (line.hostLabel.isNotEmpty) line.hostLabel,
      if (!line.isStandardPort && !line.requiresWebviewSniff) '非标端口备选',
    ].join(' · ');

    return PlayerSourceOption(
      id: index.toString(),
      ruleId: line.sourceId,
      sourceName: line.displayName,
      isCurrent: isCurrent,
      isPinned: pinnedId != null && pinnedId == line.sourceId,
      probeStatus: isCurrent && _ready
          ? CandidateProbeStatus.ready
          : (failed || cooling)
          ? CandidateProbeStatus.failed
          : CandidateProbeStatus.idle,
      ttfbMs: url.isNotEmpty
          ? _repository.bestMeasuredLatencyMs(url: url, sourceId: line.sourceId)
          : _repository.sourceLatencyMs(line.sourceId),
      cdnGroup: cdn,
      isSameCdnAsCurrent:
          !isCurrent &&
          _currentCdnGroup.isNotEmpty &&
          cdn.isNotEmpty &&
          cdn == _currentCdnGroup,
      verifiedProfile: isCurrent ? _decodedProfile : null,
      episodeSummary: summary,
      errorReason: _sessionLineErrors[line.lineKey] ?? '',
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
    final prevLine = currentLine;
    final nextLine = _lines[idx];
    final currentPos = controls.playback.currentPosition.inSeconds;

    // 分集切合全集，或同为分集之间切源的集数处理
    final nextEpisodeIdx =
        (prevLine != null &&
            !prevLine.isMergedCollection &&
            !nextLine.isMergedCollection &&
            _episodeIndex < nextLine.episodes.length)
        ? _episodeIndex
        : 0;
    final keepOffset =
        (prevLine != null &&
            prevLine.isMergedCollection == nextLine.isMergedCollection &&
            nextEpisodeIdx == _episodeIndex)
        ? currentPos
        : 0;

    _sessionFailedLineKeys.remove(nextLine.lineKey);
    _sessionLineErrors.remove(nextLine.lineKey);
    _autoFailoverAttempts = 0;
    _isSwitchingSource = true;
    _notify();
    try {
      await _playLine(
        idx,
        episodeIndex: nextEpisodeIdx,
        startOffsetSeconds: keepOffset,
      );
    } finally {
      _isSwitchingSource = false;
      _notify();
    }
  }

  @override
  Future<void> togglePinSource(String optionId) async {
    final idx = int.tryParse(optionId);
    if (idx == null || idx < 0 || idx >= _lines.length) return;
    final sid = _lines[idx].sourceId;
    final currentPinned = _repository.pinnedSourceId(item.id);
    if (currentPinned == sid) {
      await _repository.setPinnedSourceId(item.id, null);
      KazumiDialog.showToast(message: '已取消固定默认短剧源');
    } else {
      await _repository.setPinnedSourceId(item.id, sid);
      KazumiDialog.showToast(message: '已固定「${_lines[idx].sourceName}」为本剧优先源');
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
    if (_disposed || _exiting || _isDiscoveringSources) return;
    _isDiscoveringSources = true;
    _notify();
    try {
      final fresh = await _sourceService.resolveLines(
        item,
        forceRefresh: true,
      );
      if (_disposed || _exiting) return;
      if (fresh.isNotEmpty) {
        final currentLineKey = currentLine?.lineKey;
        final currentSourceId = currentLine?.sourceId;
        _lines = fresh;
        var newIdx = currentLineKey != null
            ? _lines.indexWhere((l) => l.lineKey == currentLineKey)
            : -1;
        if (newIdx < 0 && currentSourceId != null) {
          newIdx = _lines.indexWhere((l) => l.sourceId == currentSourceId);
        }
        _lineIndex = newIdx >= 0 ? newIdx : 0;
        _rebuildRoadList();
      }
      _sessionFailedLineKeys.clear();
      _sessionLineErrors.clear();
      _autoFailoverAttempts = 0;
    } finally {
      _isDiscoveringSources = false;
      _notify();
    }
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
    final saved = args.startFromBeginning ? null : _repository.progressFor(item.id);
    var startOffset = 0;
    var startEp = _episodeIndex;
    if (saved != null &&
        saved.episodeIndex == _episodeIndex &&
        saved.positionSeconds >= 3) {
      startOffset = saved.positionSeconds;
    } else if (saved != null &&
        args.initialEpisodeIndex == 0 &&
        saved.episodeIndex < (currentLine?.episodes.length ?? 0)) {
      startEp = saved.episodeIndex;
      startOffset = saved.positionSeconds >= 3 ? saved.positionSeconds : 0;
    }
    await _playLine(
      _lineIndex,
      episodeIndex: startEp,
      startOffsetSeconds: startOffset,
    );
  }

  @override
  Future<void> changeEpisode(
    int episode, {
    int currentRoad = 0,
    int offset = 0,
  }) async {
    if (_disposed || _exiting) return;
    _cancelAutoAdvanceState();
    _endCardVisible = false;
    final eps = currentLine?.episodes ?? const [];
    final targetIdx = episode - 1;
    if (targetIdx < 0 || targetIdx >= eps.length) return;
    _persistProgressNow();
    await _playLine(
      _lineIndex,
      episodeIndex: targetIdx,
      startOffsetSeconds: offset,
    );
  }

  /// 取消当前片尾「即将连播下一集」倒计时。
  void cancelAutoAdvance() {
    if (_upcomingNext == null) return;
    _cancelAutoAdvanceState();
    _notify();
  }

  /// 立即跳过倒计时播放下一集。
  Future<void> playNextEpisodeNow() async {
    final next = _upcomingNext;
    final targetIdx = next != null ? next.episodeIndex : _episodeIndex + 1;
    final eps = currentLine?.episodes ?? const [];
    if (targetIdx < 0 || targetIdx >= eps.length) return;
    await changeEpisode(targetIdx + 1, offset: 0);
  }

  /// 关闭「本剧已看完」结束态卡片（留停在当前画面）。
  void dismissEndCard() {
    if (!_endCardVisible) return;
    _endCardVisible = false;
    _notify();
  }

  /// 真正回到第 1 集第 0 秒重新播放（单集/合全集也会倒回 0 秒并起播）。
  Future<void> replayFromFirstEpisode() async {
    if (_disposed || _exiting) return;
    _cancelAutoAdvanceState();
    _endCardVisible = false;
    final player = controls.playback.mediaPlayer;
    if (_episodeIndex == 0 && _ready && player != null) {
      _autoAdvancing = false;
      _notify();
      try {
        await player.seek(Duration.zero);
        await player.play();
        return;
      } catch (_) {}
    }
    await _playLine(
      _lineIndex,
      episodeIndex: 0,
      startOffsetSeconds: 0,
    );
  }

  void _cancelAutoAdvanceState() {
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;
    _upcomingNext = null;
    _autoAdvancing = false;
  }

  /// 生成脱敏播放诊断摘要（不含完整播放直链、查询参数或任何凭据）。
  String buildDiagnosticSummary() {
    final line = currentLine;
    final ep = currentEpisode;
    final hostFamily = shortDramaDomainFamily(
      _resolvedPlaybackUrl.isNotEmpty
          ? _resolvedPlaybackUrl
          : (ep?.url ?? line?.hostLabel ?? ''),
    );
    final sanitizedReason = _sanitizeDiagnosticText(
      _lastDiagnosticError.isNotEmpty ? _lastDiagnosticError : (_error ?? ''),
    );
    return [
      'Kazumi Plus 红果短剧播放诊断（已脱敏）',
      '剧目：${item.title} (${item.isFromHongguo ? "红果榜" : "公开源"})',
      '当前集：${ep?.title ?? "-"}（第 ${_episodeIndex + 1} / ${line?.episodes.length ?? 0} 集）',
      '当前源：${line?.displayName ?? "-"}',
      '线路模式：${line?.requiresWebviewSniff == true ? "网页嗅探" : (line?.isStandardPort == true ? "直链(标准端口)" : "直链(非标端口)")}',
      '媒体域名族：${hostFamily.isNotEmpty ? hostFamily : "-"}',
      '预热命中：${_lastUsedPreheatSeed ? "是" : "否"}',
      '起播耗时：${_lastStartupElapsedMs != null ? "${_lastStartupElapsedMs}ms" : "未测"}',
      '候选线路数：${_lines.length}（本次失败 ${_sessionFailedLineKeys.length}）',
      if (sanitizedReason.isNotEmpty) '错误摘要：$sanitizedReason',
    ].join('\n');
  }

  static String _sanitizeDiagnosticText(String raw) {
    if (raw.trim().isEmpty) return '';
    // 剔除任何可能包含签名/token/完整直链的 URL
    return raw
        .replaceAll(RegExp(r'https?://[^\s\])>]+'), '[已脱敏链接]')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  @override
  Future<void> retry({bool fromBeginning = false}) async {
    if (_disposed || _exiting) return;
    final pos = fromBeginning ? 0 : controls.playback.currentPosition.inSeconds;
    _sessionFailedLineKeys.clear();
    _sessionLineErrors.clear();
    _autoFailoverAttempts = 0;
    await _playLine(
      _lineIndex,
      episodeIndex: _episodeIndex,
      startOffsetSeconds: pos,
    );
  }

  Future<void> _playLine(
    int targetLineIndex, {
    required int episodeIndex,
    required int startOffsetSeconds,
  }) async {
    if (_disposed || _exiting) return;
    if (_lines.isEmpty) {
      _loading = false;
      _resolvingWebview = false;
      _ready = false;
      _error = '当前短剧暂无公开无加密可播源，请尝试切换其他短剧或刷新源站。';
      _notify();
      return;
    }

    final clampedLine = targetLineIndex.clamp(0, _lines.length - 1);
    final line = _lines[clampedLine];
    if (line.episodes.isEmpty) {
      _loading = false;
      _resolvingWebview = false;
      _ready = false;
      _error = '${line.displayName} 未返回可用播放分集，请切换其他源。';
      _notify();
      return;
    }
    final clampedEp = episodeIndex.clamp(0, line.episodes.length - 1);

    final generation = ++_generation;
    _readyGeneration = -1;
    _ready = false;
    _resolvingWebview = false;
    _autoAdvancing = false;
    _endCardVisible = false;
    _cancelAutoAdvanceState();
    _decodedProfile = null;
    _resolvedPlaybackUrl = '';
    _lastUsedPreheatSeed = false;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    _videoSourceService.cancel();
    await _cancelPlayerSubs();

    await _switches.run(() async {
      if (!_isCurrent(generation)) return;
      await controls.stop();
      if (!_isCurrent(generation)) return;

      _lineIndex = clampedLine;
      _episodeIndex = clampedEp;
      _rebuildRoadList();

      final episode = line.episodes[_episodeIndex];
      final needsWebviewSniff =
          line.requiresWebviewSniff ||
          !ShortDramaSourceService.isDirectMediaUrl(episode.url);

      _currentCdnGroup = SourceHealthRepository.normalizeCdnGroup(episode.url);
      _loading = true;
      _resolvingWebview = needsWebviewSniff;
      _error = null;
      _lineStartedAt = DateTime.now();
      _initialStartOffsetSec = startOffsetSeconds;

      final deferSeek = Platform.isAndroid && startOffsetSeconds > 0;
      _resumePending = deferSeek;
      _pendingResumeSeconds = deferSeek ? startOffsetSeconds : 0;
      _notify();

      var playbackUrl = episode.url;
      var playbackFormat = playbackUrl.toLowerCase().contains('.m3u8')
          ? VideoSourceFormat.hls
          : VideoSourceFormat.auto;

      if (needsWebviewSniff) {
        try {
          final resolved = await _videoSourceService.resolve(
            episode.url,
            useLegacyParser: line.useLegacyParser,
            offset: deferSeek ? 0 : startOffsetSeconds,
            timeout: const Duration(seconds: 25),
          );
          if (!_isCurrent(generation)) return;
          playbackUrl = resolved.url;
          playbackFormat =
              resolved.url.toLowerCase().contains('.m3u8')
                  ? VideoSourceFormat.hls
                  : resolved.format;
          _currentCdnGroup = SourceHealthRepository.normalizeCdnGroup(
            playbackUrl,
          );
          _resolvingWebview = false;
          _notify();
        } on VideoSourceCancelledException {
          return;
        } catch (err) {
          if (_isCurrent(generation)) {
            _resolvingWebview = false;
            _handleLineFailure(
              generation,
              '网页嗅探失败 ($err)',
              allowAutoFailover: _autoFailoverEnabled,
            );
          }
          return;
        }
      }

      if (!_isCurrent(generation)) return;
      _resolvedPlaybackUrl = playbackUrl;

      _startupWatchdog = Timer(const Duration(seconds: 22), () {
        if (!_isCurrent(generation) || _ready) return;
        _handleLineFailure(
          generation,
          '初始化超时（22 秒未就绪）',
          allowAutoFailover: _autoFailoverEnabled,
        );
      });

      final isHls =
          playbackFormat == VideoSourceFormat.hls ||
          playbackUrl.toLowerCase().contains('.m3u8');
      final headers = <String, String>{
        'User-Agent': line.userAgent.trim().isNotEmpty
            ? line.userAgent.trim()
            : getRandomUA(),
      };
      final preFetchedSeed = isHls && !needsWebviewSniff
          ? _preheater.consumeFreshSeed(playbackUrl)
          : null;
      _lastUsedPreheatSeed = preFetchedSeed != null;
      final keepSpeed = _hasStartedOnce ? controls.playback.playerSpeed : null;
      _hasStartedOnce = true;

      try {
        final initialized = await controls.initialize(
          PlayerMediaInitParams(
            videoUrl: playbackUrl,
            offset: deferSeek ? 0 : startOffsetSeconds,
            isLocalPlayback: false,
            httpHeaders: headers,
            adBlockerEnabled: line.adBlocker,
            referer: line.referer,
            mediaKind: MediaKind.shortDrama,
            videoSourceFormat: isHls
                ? VideoSourceFormat.hls
                : playbackFormat,
            coverUrl: item.coverUrl.isNotEmpty ? item.coverUrl : null,
            playbackSpeed: keepSpeed,
            hlsPreFetchedSeed: preFetchedSeed,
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
        // 初始化（含本地 HLS 代理预拉清单）完成后，重新计时出画看门狗，避免慢清单叠加着色器编译误超时。
        _startupWatchdog?.cancel();
        _startupWatchdog = Timer(const Duration(seconds: 18), () {
          if (!_isCurrent(generation) || _ready) return;
          _handleLineFailure(
            generation,
            '加载超时（18 秒未出画）',
            allowAutoFailover: _autoFailoverEnabled,
          );
        });
        _attachListeners(player, generation, line, episode);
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

  /// 从 `VideoParams` 与播放器尺寸状态中提取规范化展示分辨率（兼顾旋转与 `dw/dh` 缺失场景）。
  static ({int width, int height})? extractVideoDimensions(
    VideoParams params, {
    int? fallbackWidth,
    int? fallbackHeight,
  }) {
    final rawW = params.dw ?? params.w ?? fallbackWidth ?? 0;
    final rawH = params.dh ?? params.h ?? fallbackHeight ?? 0;
    if (rawW <= 0 || rawH <= 0) return null;
    if (params.rotate == 90 || params.rotate == 270) {
      return (width: rawH, height: rawW);
    }
    return (width: rawW, height: rawH);
  }

  void _syncDimensionsFromPlayer(
    Player player,
    int generation,
    ShortDramaResolvedLine line,
    ShortDramaEpisode episode, {
    VideoParams? overrideParams,
  }) {
    if (!_isCurrent(generation)) return;
    final dims = extractVideoDimensions(
      overrideParams ?? player.state.videoParams,
      fallbackWidth: player.state.width,
      fallbackHeight: player.state.height,
    );
    if (dims == null) return;
    _markVideoOutputReady(
      player,
      generation,
      line,
      episode,
      width: dims.width,
      height: dims.height,
    );
  }

  void _markVideoOutputReady(
    Player player,
    int generation,
    ShortDramaResolvedLine line,
    ShortDramaEpisode episode, {
    required int width,
    required int height,
  }) {
    if (!_isCurrent(generation)) return;
    final elapsed = _lineStartedAt != null
        ? DateTime.now().difference(_lineStartedAt!).inMilliseconds
        : null;
    _startupWatchdog?.cancel();
    _decodedProfile = VerifiedStreamProfile(
      width: width,
      height: height,
      provenance: StreamProfileProvenance.mpvTrackList,
      verifiedAt: DateTime.now(),
    );
    _lastStartupElapsedMs = elapsed;
    _lastDiagnosticError = '';
    _repository.markLineSucceeded(
      episode.url,
      sourceId: line.sourceId,
      latencyMs: elapsed,
    );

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
            'ShortDramaPlaybackSession: ${item.title} ${line.sourceName} $reason，保进度切往备用源',
          );
          _handleLineFailure(generation, reason, allowAutoFailover: true);
        },
      );
    }
    _notify();
  }

  void _attachListeners(
    Player player,
    int generation,
    ShortDramaResolvedLine line,
    ShortDramaEpisode episode,
  ) {
    _videoParamsSub = player.stream.videoParams.listen((event) {
      _syncDimensionsFromPlayer(
        player,
        generation,
        line,
        episode,
        overrideParams: event,
      );
    });

    _widthSub = player.stream.width.listen((_) {
      if (!_ready) {
        _syncDimensionsFromPlayer(player, generation, line, episode);
      }
    });

    _heightSub = player.stream.height.listen((_) {
      if (!_ready) {
        _syncDimensionsFromPlayer(player, generation, line, episode);
      }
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
      if (!_isCurrent(generation)) return;
      if (playing && !_ready) {
        _syncDimensionsFromPlayer(player, generation, line, episode);
      }
      if (!_ready) return;
      _stallDetector.onPlayingChanged(playing);
    });

    // 短剧片尾守卫 + 可取消连播倒计时 + 全剧播完结束态推荐卡
    _completedSub = player.stream.completed.listen((completed) {
      if (!completed || !_isCurrent(generation) || !_ready || _autoAdvancing) {
        return;
      }
      if (!isValidCompletion(
        duration: player.state.duration,
        position: player.state.position,
      )) {
        return;
      }
      _onEpisodeCompleted(generation, line);
    });

    // 关键竞态修复：player.open() 在 initialize() 返回前可能已发出 videoParams，
    // 广播流不会重放历史事件，挂载监听后须立即同步一次当前播放器状态。
    _syncDimensionsFromPlayer(player, generation, line, episode);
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
        if ((pos.inSeconds - targetSeconds).abs() <= 10 ||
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

  void _onEpisodeCompleted(int generation, ShortDramaResolvedLine line) {
    if (!_isCurrent(generation) || !_ready) return;
    final eps = line.episodes;
    if (_episodeIndex + 1 < eps.length) {
      _autoAdvancing = true;
      final nextIdx = _episodeIndex + 1;
      final nextTitle = eps[nextIdx].title;
      _startAutoAdvanceCountdown(
        generation: generation,
        nextEpisodeIndex: nextIdx,
        nextEpisodeTitle: nextTitle,
      );
      return;
    }
    _cancelAutoAdvanceState();
    _endCardVisible = true;
    _notify();
  }

  void _startAutoAdvanceCountdown({
    required int generation,
    required int nextEpisodeIndex,
    required String nextEpisodeTitle,
    int initialSeconds = 3,
  }) {
    _autoAdvanceTimer?.cancel();
    var remaining = initialSeconds;
    _upcomingNext = ShortDramaUpcomingNext(
      episodeIndex: nextEpisodeIndex,
      episodeTitle: nextEpisodeTitle,
      remainingSeconds: remaining,
    );
    _notify();
    _autoAdvanceTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_isCurrent(generation)) {
        timer.cancel();
        return;
      }
      remaining -= 1;
      if (remaining <= 0) {
        timer.cancel();
        _autoAdvanceTimer = null;
        _upcomingNext = null;
        unawaited(changeEpisode(nextEpisodeIndex + 1, offset: 0));
        return;
      }
      _upcomingNext = ShortDramaUpcomingNext(
        episodeIndex: nextEpisodeIndex,
        episodeTitle: nextEpisodeTitle,
        remainingSeconds: remaining,
      );
      _notify();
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
    _cancelAutoAdvanceState();
    unawaited(_cancelPlayerSubs());

    _lastDiagnosticError = reason;
    final line = currentLine;
    if (line != null) {
      _sessionFailedLineKeys.add(line.lineKey);
      _sessionLineErrors[line.lineKey] = reason;
      if (currentEpisode != null) {
        _repository.markLineFailed(
          currentEpisode!.url,
          sourceId: line.sourceId,
        );
      }
    }

    if (allowAutoFailover && _autoFailoverAttempts < _lines.length) {
      final nextIndex = _findNextLineIndex();
      if (nextIndex != null) {
        _autoFailoverAttempts++;
        final prevIndex = _lineIndex;
        _lastLineIndexBeforeFailover = prevIndex;
        final prevLine = _lines[prevIndex];
        final nextLine = _lines[nextIndex];
        final nextEpIdx =
            (!prevLine.isMergedCollection &&
                !nextLine.isMergedCollection &&
                _episodeIndex < nextLine.episodes.length)
            ? _episodeIndex
            : 0;
        final resumeSec =
            (prevLine.isMergedCollection == nextLine.isMergedCollection &&
                nextEpIdx == _episodeIndex)
            ? (controls.playback.currentPosition.inSeconds > 0
                  ? controls.playback.currentPosition.inSeconds
                  : _initialStartOffsetSec)
            : 0;
        _showFailoverBanner(
          FailoverBannerState(
            fromSourceName: prevLine.displayName,
            toSourceName: nextLine.displayName,
            reasonText: reason,
            tier: 2,
            canUndo: true,
            createdAt: DateTime.now(),
          ),
        );
        unawaited(
          _playLine(
            nextIndex,
            episodeIndex: nextEpIdx,
            startOffsetSeconds: resumeSec,
          ),
        );
        return;
      }
    }

    _ready = false;
    _loading = false;
    _resolvingWebview = false;
    _error = '当前短剧视频流暂时无法播放（$reason），请点击重试或切换其他短剧源。';
    _notify();
  }

  int? _findNextLineIndex() {
    for (var i = 0; i < _lines.length; i++) {
      if (i == _lineIndex) continue;
      if (!_sessionFailedLineKeys.contains(_lines[i].lineKey)) return i;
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
    _maybeWarmNextEpisode();
    final now = DateTime.now();
    if (_lastSavedAt != null &&
        now.difference(_lastSavedAt!) < const Duration(seconds: 4)) {
      return;
    }
    _persistProgressNow();
  }

  void _maybeWarmNextEpisode() {
    final line = currentLine;
    if (line == null || line.requiresWebviewSniff) return;
    final nextIdx = _episodeIndex + 1;
    if (nextIdx >= line.episodes.length) return;
    final nextUrl = line.episodes[nextIdx].url;
    final player = controls.playback.mediaPlayer;
    if (player == null) return;
    final headers = <String, String>{
      'User-Agent': line.userAgent.trim().isNotEmpty
          ? line.userAgent.trim()
          : getRandomUA(),
      if (line.referer.isNotEmpty) 'Referer': line.referer,
    };
    _preheater.maybeWarm(
      scope: '${item.id}::${line.lineKey}',
      nextEpisodeUrl: nextUrl,
      headers: headers,
      position: controls.playback.currentPosition,
      duration: controls.playback.duration,
      isPlaying: player.state.playing,
      isBuffering: player.state.buffering,
      isPageVisible: _pageVisible,
    );
  }

  void _persistProgressNow() {
    if (!_ready || _resumePending) return;
    final ep = currentEpisode;
    final line = currentLine;
    if (ep == null || line == null) return;
    final posMs = controls.playback.currentPosition.inMilliseconds;
    final durMs = controls.playback.duration.inMilliseconds;
    if (posMs < 1500 && _episodeIndex == 0) return;
    _lastSavedAt = DateTime.now();
    unawaited(
      _repository.saveWatchProgress(
        item: item,
        episodeIndex: _episodeIndex,
        episodeTitle: ep.title,
        positionMs: posMs,
        durationMs: durMs,
        preferredSourceId: line.sourceId,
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
        final collected = _repository.isFavorite(item.id);
        return IconButton(
          tooltip: collected ? '取消追剧' : '加入追剧',
          onPressed: () async {
            await _repository.toggleFavorite(item);
            if (!context.mounted) return;
            KazumiDialog.showToast(
              message: _repository.isFavorite(item.id)
                  ? '已加入追剧：${item.title}'
                  : '已取消追剧',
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
    await _widthSub?.cancel();
    _widthSub = null;
    await _heightSub?.cancel();
    _heightSub = null;
    await _bufferingSub?.cancel();
    _bufferingSub = null;
    await _playingSub?.cancel();
    _playingSub = null;
    await _completedSub?.cancel();
    _completedSub = null;
    await _positionSub?.cancel();
    _positionSub = null;
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _persistProgressNow();
    _exiting = true;
    ++_generation;
    _readyGeneration = -1;
    _resolvingWebview = false;
    _startupWatchdog?.cancel();
    _stallDetector.stop();
    _bannerAutoHideTimer?.cancel();
    _cancelAutoAdvanceState();
    _preheater.dispose();
    _videoSourceService.cancel();
    _notify();
    try {
      await _cancelPlayerSubs();
      await _switches.run(controls.stop);
      await _videoSourceService.dispose();
    } catch (error) {
      KazumiLogger().w('红果短剧播放器停止失败，继续释放资源', error: error);
    }
    _ready = false;
    try {
      await fullscreen.close();
    } catch (error) {
      KazumiLogger().w('红果短剧播放器全屏状态释放失败', error: error);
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
