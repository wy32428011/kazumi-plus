import 'dart:async';

import 'package:dio/dio.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/network/metered_network_service.dart';
import 'package:kazumi/services/player/hls_proxy_service.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/utils/m3u8_parser.dart';

typedef ShortDramaPlaylistFetcher =
    Future<({String body, String finalUrl})?> Function(
      String url, {
      required Map<String, String> headers,
      required CancelToken cancelToken,
    });

/// 短剧下一集 HLS 播放列表静默预热器（参考 HGuoX A6 收敛纪律）。
///
/// 纪律：
/// 1. 仅在当前集播到片尾 [leadSeconds] 秒内（贴合 `HlsProxyService` 15s 种子有效期）、
///    平稳在播、页面可见且非移动数据省流模式时触发；
/// 2. 换剧/换线即切换 `scope`，清空旧账并取消在途请求；
/// 3. 同一集只热一次，记账最多保留 [maxAttemptedKeys] 条；
/// 4. 任何失败静默吞掉，绝不弹出提示或干扰当前集播放。
class ShortDramaEpisodePreheater {
  ShortDramaEpisodePreheater({
    ShortDramaPlaylistFetcher? fetcher,
    bool Function()? isMetered,
    DateTime Function()? clock,
    this.leadSeconds = defaultLeadSeconds,
    this.cooldown = defaultCooldown,
    this.maxAttemptedKeys = defaultMaxAttemptedKeys,
    this.seedTtl = const Duration(seconds: 15),
  }) : _fetcher = fetcher ?? _defaultFetch,
       _isMetered = isMetered ?? (() => MeteredNetworkService.isMetered),
       _clock = clock ?? DateTime.now;

  /// 与 `HlsProxyService` 默认 15s 种子 TTL 对齐，在片尾 12s 内预热确保切集命中新鲜种子。
  static const int defaultLeadSeconds = 12;
  static const Duration defaultCooldown = Duration(milliseconds: 1500);
  static const int defaultMaxAttemptedKeys = 24;

  final ShortDramaPlaylistFetcher _fetcher;
  final bool Function() _isMetered;
  final DateTime Function() _clock;
  final int leadSeconds;
  final Duration cooldown;
  final int maxAttemptedKeys;
  final Duration seedTtl;

  String _scope = '';
  final List<String> _attemptedOrder = [];
  final Set<String> _attemptedSet = {};
  final Map<String, HlsPreFetchedSeed> _seeds = {};
  DateTime? _lastAttemptAt;
  CancelToken? _inFlight;
  int _generation = 0;

  List<String> get attemptedKeys => List.unmodifiable(_attemptedOrder);

  /// 尝试为下一集静默预热 HLS 清单种子。
  /// 返回 true 表示本次确实发起了预热任务。
  bool maybeWarm({
    required String scope,
    required String nextEpisodeUrl,
    required Map<String, String> headers,
    required Duration position,
    required Duration duration,
    required bool isPlaying,
    required bool isBuffering,
    bool isPageVisible = true,
  }) {
    if (scope != _scope) {
      reset();
      _scope = scope;
    }

    final url = nextEpisodeUrl.trim();
    if (url.isEmpty ||
        !ShortDramaSourceService.isDirectMediaUrl(url) ||
        !url.toLowerCase().contains('.m3u8')) {
      return false;
    }
    if (!isPageVisible || !isPlaying || isBuffering) return false;
    if (_isMetered()) return false;
    // 片尾守卫：防止异常亚秒级伪时长误触发预热。
    if (duration < const Duration(seconds: 2)) return false;
    final remaining = duration - position;
    if (remaining <= Duration.zero ||
        remaining > Duration(seconds: leadSeconds)) {
      return false;
    }
    if (_attemptedSet.contains(url)) return false;

    final now = _clock();
    if (_lastAttemptAt != null && now.difference(_lastAttemptAt!) < cooldown) {
      return false;
    }

    _rememberAttempted(url);
    _lastAttemptAt = now;
    _cancelInFlight();
    final token = CancelToken();
    _inFlight = token;
    final generation = ++_generation;

    unawaited(_runWarm(generation, url, Map<String, String>.from(headers), token));
    return true;
  }

  /// 取出并消费指定 URL 的新鲜预热种子；过期或不存在返回 null。
  HlsPreFetchedSeed? consumeFreshSeed(String url) {
    final trimmed = url.trim();
    final seed = _seeds.remove(trimmed);
    if (seed == null) return null;
    if (!seed.isFresh(now: _clock(), ttl: seedTtl)) return null;
    return seed;
  }

  void _rememberAttempted(String key) {
    if (!_attemptedSet.add(key)) return;
    _attemptedOrder.add(key);
    while (_attemptedOrder.length > maxAttemptedKeys) {
      final oldest = _attemptedOrder.removeAt(0);
      _attemptedSet.remove(oldest);
      _seeds.remove(oldest);
    }
  }

  Future<void> _runWarm(
    int generation,
    String url,
    Map<String, String> headers,
    CancelToken token,
  ) async {
    try {
      final fetched = await _fetcher(
        url,
        headers: headers,
        cancelToken: token,
      );
      if (generation != _generation || token.isCancelled || fetched == null) {
        return;
      }
      final body = fetched.body;
      if (!body.contains('#EXTM3U')) return;
      final finalUrl = fetched.finalUrl.isNotEmpty ? fetched.finalUrl : url;
      var cdnGroup = SourceHealthRepository.normalizeCdnGroup(finalUrl);
      if (M3u8Parser.detectType(body) != M3u8Type.master) {
        final firstSeg = _firstSegmentUri(body, finalUrl);
        if (firstSeg.isNotEmpty) {
          cdnGroup = SourceHealthRepository.normalizeCdnGroup(firstSeg);
        }
      }
      _seeds[url] = HlsPreFetchedSeed(
        sourceUrl: url,
        finalUrl: finalUrl,
        playlistBody: body,
        resolvedCdnGroup: cdnGroup,
        fetchedAt: _clock(),
      );
      KazumiLogger().d('ShortDramaEpisodePreheater: 预热成功 $cdnGroup');
    } catch (_) {
      // 预热失败保持静默，不影响当前集播放。
    } finally {
      if (identical(_inFlight, token)) {
        _inFlight = null;
      }
    }
  }

  static String _firstSegmentUri(String playlistBody, String baseUrl) {
    for (final raw in playlistBody.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final resolved = Uri.tryParse(baseUrl)?.resolve(line);
      return resolved?.toString() ?? line;
    }
    return '';
  }

  void _cancelInFlight() {
    final token = _inFlight;
    _inFlight = null;
    if (token != null && !token.isCancelled) {
      token.cancel('superseded');
    }
  }

  void reset() {
    _generation++;
    _cancelInFlight();
    _scope = '';
    _attemptedOrder.clear();
    _attemptedSet.clear();
    _seeds.clear();
    _lastAttemptAt = null;
  }

  void dispose() => reset();

  static Future<({String body, String finalUrl})?> _defaultFetch(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 8),
      ),
    );
    try {
      final resp = await dio.get<String>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          validateStatus: (status) => status != null && status >= 200 && status < 400,
        ),
      );
      final body = resp.data ?? '';
      if (body.isEmpty) return null;
      return (body: body, finalUrl: resp.realUri.toString());
    } finally {
      dio.close();
    }
  }
}
