import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';
import 'package:kazumi/services/network/proxy_routing_service.dart';
import 'package:kazumi/utils/http_headers.dart';

/// 单条直播线路实网吞吐与首包探测结果。
class LiveLineProbeResult {
  const LiveLineProbeResult({
    required this.url,
    required this.reachable,
    required this.ttfbMs,
    required this.throughputKbps,
    required this.probedAt,
    this.errorReason = '',
  });

  final String url;
  final bool reachable;
  final int ttfbMs;
  final int throughputKbps;
  final DateTime probedAt;
  final String errorReason;

  /// 足以支撑高清直播实时拉流的阈值（KB/s）。
  bool get isSmooth => reachable && throughputKbps >= 350;

  /// 秒开胜出阈值：吞吐高且首包响应快，命中最快候选可立即提前结束竞速。
  bool get isFastWinner => reachable && throughputKbps >= 550 && ttfbMs <= 1200;

  /// 极慢或不可达线路（不足一般标清/高清码率，应惩罚排序并冷却）。
  bool get isSeverelySlow => !reachable || throughputKbps < 180;
}

/// 并发竞速结果。
class LiveRaceResult {
  const LiveRaceResult({required this.bestIndex, required this.results});

  final int? bestIndex;
  final List<LiveLineProbeResult> results;
}

/// 轻量并发直播流测速竞速器：通过少量字节测算真实下载吞吐量，避免盲选慢速中转源。
class LiveStreamProber {
  LiveStreamProber({
    Future<LiveLineProbeResult> Function(LiveStreamLine line)? probeOverride,
  }) : _probeOverride = probeOverride;

  static const int maxProbeBytes = 192 * 1024;
  static const Duration maxSampleWindow = Duration(milliseconds: 1200);

  final Future<LiveLineProbeResult> Function(LiveStreamLine line)? _probeOverride;

  /// 对单条候选线路测速。HLS 会解析最新媒体分片，直连 TS/FLV 直接对响应流采样。
  Future<LiveLineProbeResult> probeLine(
    LiveStreamLine line, {
    Duration timeout = const Duration(milliseconds: 2500),
    Set<HttpClient>? trackedClients,
  }) async {
    final override = _probeOverride;
    if (override != null) {
      return override(line);
    }

    final startedAt = DateTime.now();
    final uri = Uri.tryParse(line.url.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return LiveLineProbeResult(
        url: line.url,
        reachable: false,
        ttfbMs: 0,
        throughputKbps: 0,
        probedAt: startedAt,
        errorReason: '不支持的直播协议',
      );
    }

    await ProxyRoutingService.ensureRelayReadyForUrl(line.url);
    final client = _createClient(timeout: timeout, initialUrl: line.url);
    trackedClients?.add(client);
    try {
      final res = await _probeWithClient(
        client,
        uri,
        headers: line.headers,
        deadline: startedAt.add(timeout),
        startedAt: startedAt,
      );
      return res;
    } on TimeoutException {
      return LiveLineProbeResult(
        url: line.url,
        reachable: false,
        ttfbMs: DateTime.now().difference(startedAt).inMilliseconds,
        throughputKbps: 0,
        probedAt: DateTime.now(),
        errorReason: '连接超时',
      );
    } catch (error) {
      return LiveLineProbeResult(
        url: line.url,
        reachable: false,
        ttfbMs: DateTime.now().difference(startedAt).inMilliseconds,
        throughputKbps: 0,
        probedAt: DateTime.now(),
        errorReason: '$error',
      );
    } finally {
      trackedClients?.remove(client);
      client.close(force: true);
    }
  }

  /// 并发探测最多 [maxCandidates] 条候选（优先分散不同 host）；命中高速线路立即胜出返回。
  Future<LiveRaceResult> raceCandidates(
    List<LiveStreamLine> candidates, {
    List<int>? candidateIndices,
    int maxCandidates = 6,
    Duration overallTimeout = const Duration(milliseconds: 2400),
    void Function(LiveLineProbeResult result)? onResult,
  }) async {
    if (candidates.isEmpty || maxCandidates <= 0) {
      return const LiveRaceResult(bestIndex: null, results: []);
    }

    final selectedIndices = _selectDiverseIndices(
      candidates,
      candidateIndices: candidateIndices,
      maxCount: maxCandidates,
    );
    if (selectedIndices.isEmpty) {
      return const LiveRaceResult(bestIndex: null, results: []);
    }

    final trackedClients = <HttpClient>{};
    final completer = Completer<LiveRaceResult>();
    final entries = <({int index, LiveLineProbeResult result})>[];
    var remaining = selectedIndices.length;

    void finishNow(int? winnerIndex) {
      if (completer.isCompleted) return;
      for (final client in trackedClients.toList(growable: false)) {
        client.close(force: true);
      }
      trackedClients.clear();
      completer.complete(
        LiveRaceResult(
          bestIndex: winnerIndex,
          results: [for (final item in entries) item.result],
        ),
      );
    }

    final timer = Timer(overallTimeout, () {
      finishNow(_pickBestReachableIndex(entries));
    });

    for (final idx in selectedIndices) {
      unawaited(() async {
        final result = await probeLine(
          candidates[idx],
          timeout: overallTimeout,
          trackedClients: trackedClients,
        );
        if (completer.isCompleted) return;
        entries.add((index: idx, result: result));
        onResult?.call(result);
        remaining--;

        if (result.isFastWinner) {
          timer.cancel();
          finishNow(idx);
          return;
        }
        if (remaining <= 0) {
          timer.cancel();
          finishNow(_pickBestReachableIndex(entries));
        }
      }());
    }

    return completer.future;
  }

  static int? _pickBestReachableIndex(
    List<({int index, LiveLineProbeResult result})> entries,
  ) {
    final reachable = entries.where((e) => e.result.reachable).toList();
    if (reachable.isEmpty) return null;
    reachable.sort((a, b) {
      final kbpsCmp = b.result.throughputKbps.compareTo(
        a.result.throughputKbps,
      );
      if (kbpsCmp != 0) return kbpsCmp;
      final ttfbCmp = a.result.ttfbMs.compareTo(b.result.ttfbMs);
      if (ttfbCmp != 0) return ttfbCmp;
      return a.index.compareTo(b.index);
    });
    return reachable.first.index;
  }

  static List<int> _selectDiverseIndices(
    List<LiveStreamLine> candidates, {
    List<int>? candidateIndices,
    required int maxCount,
  }) {
    final pool = (candidateIndices ?? List.generate(candidates.length, (i) => i))
        .where((i) => i >= 0 && i < candidates.length)
        .toList(growable: false);
    if (pool.length <= maxCount) return pool;

    final selected = <int>[];
    final seenHosts = <String>{};
    // 第一轮先选不同 CDN / host，避免把全部探测预算耗在同一慢 IP 上。
    for (final i in pool) {
      if (selected.length >= maxCount) break;
      final host = candidates[i].hostLabel.toLowerCase();
      if (host.isEmpty || seenHosts.add(host)) {
        selected.add(i);
      }
    }
    if (selected.length < maxCount) {
      for (final i in pool) {
        if (selected.length >= maxCount) break;
        if (!selected.contains(i)) {
          selected.add(i);
        }
      }
    }
    return selected;
  }

  Future<LiveLineProbeResult> _probeWithClient(
    HttpClient client,
    Uri initialUri, {
    required Map<String, String> headers,
    required DateTime deadline,
    required DateTime startedAt,
  }) async {
    final reqHeaders = _effectiveHeaders(headers);
    final first = await _openUri(client, initialUri, reqHeaders, deadline);
    final ttfbMs = DateTime.now().difference(startedAt).inMilliseconds;
    if (first.response.statusCode >= 400) {
      await first.response.drain<void>().catchError((_) {});
      return LiveLineProbeResult(
        url: initialUri.toString(),
        reachable: false,
        ttfbMs: ttfbMs,
        throughputKbps: 0,
        probedAt: DateTime.now(),
        errorReason: 'HTTP ${first.response.statusCode}',
      );
    }

    // 先读取首段小块以区分是否为 M3U8 播放列表或直接媒体流（TS/FLV）。
    final sample = await _readStreamSample(
      first.response,
      deadline: deadline,
      maxBytes: maxProbeBytes,
      window: maxSampleWindow,
      peekPlaylistOnly: _looksLikePlaylistHeader(
        first.finalUri,
        first.response.headers.contentType?.mimeType,
      ),
    );
    final headText = utf8.decode(
      sample.bytes.length > 65536
          ? sample.bytes.sublist(0, 65536)
          : sample.bytes,
      allowMalformed: true,
    );

    if (!headText.contains('#EXTM3U')) {
      final invalidReason = detectNonMediaPayload(
        sample.bytes,
        mimeType: first.response.headers.contentType?.mimeType,
        headText: headText,
      );
      if (invalidReason != null) {
        return LiveLineProbeResult(
          url: initialUri.toString(),
          reachable: false,
          ttfbMs: ttfbMs,
          throughputKbps: 0,
          probedAt: DateTime.now(),
          errorReason: invalidReason,
        );
      }
      final kbps = _calcKbps(sample.bytes.length, sample.elapsedMs);
      return LiveLineProbeResult(
        url: initialUri.toString(),
        reachable: true,
        ttfbMs: ttfbMs,
        throughputKbps: kbps,
        probedAt: DateTime.now(),
      );
    }

    var baseUri = first.finalUri;
    var playlistText = utf8.decode(sample.bytes, allowMalformed: true);
    var nextTarget = _extractLastMediaUri(playlistText, baseUri);
    if (nextTarget == null) {
      return LiveLineProbeResult(
        url: initialUri.toString(),
        reachable: false,
        ttfbMs: ttfbMs,
        throughputKbps: 0,
        probedAt: DateTime.now(),
        errorReason: '空播放列表',
      );
    }

    // 若为主码率列表（#EXT-X-STREAM-INF），再跟随一层取实际分片列表。
    if (playlistText.contains('#EXT-X-STREAM-INF')) {
      final sub = await _openUri(client, nextTarget, reqHeaders, deadline);
      if (sub.response.statusCode >= 400) {
        await sub.response.drain<void>().catchError((_) {});
        return LiveLineProbeResult(
          url: initialUri.toString(),
          reachable: false,
          ttfbMs: ttfbMs,
          throughputKbps: 0,
          probedAt: DateTime.now(),
          errorReason: '子清单 HTTP ${sub.response.statusCode}',
        );
      }
      final subBytes = await _readTextBytes(sub.response, deadline: deadline);
      baseUri = sub.finalUri;
      playlistText = utf8.decode(subBytes, allowMalformed: true);
      nextTarget = _extractLastMediaUri(playlistText, baseUri);
      if (nextTarget == null) {
        return LiveLineProbeResult(
          url: initialUri.toString(),
          reachable: false,
          ttfbMs: ttfbMs,
          throughputKbps: 0,
          probedAt: DateTime.now(),
          errorReason: '子列表无分片',
        );
      }
    }

    final segOpen = await _openUri(client, nextTarget, reqHeaders, deadline);
    if (segOpen.response.statusCode >= 400) {
      await segOpen.response.drain<void>().catchError((_) {});
      return LiveLineProbeResult(
        url: initialUri.toString(),
        reachable: false,
        ttfbMs: ttfbMs,
        throughputKbps: 0,
        probedAt: DateTime.now(),
        errorReason: '分片 HTTP ${segOpen.response.statusCode}',
      );
    }

    final segSample = await _readStreamSample(
      segOpen.response,
      deadline: deadline,
      maxBytes: maxProbeBytes,
      window: maxSampleWindow,
      peekPlaylistOnly: false,
    );
    final segInvalidReason = detectNonMediaPayload(
      segSample.bytes,
      mimeType: segOpen.response.headers.contentType?.mimeType,
    );
    if (segInvalidReason != null) {
      return LiveLineProbeResult(
        url: initialUri.toString(),
        reachable: false,
        ttfbMs: ttfbMs,
        throughputKbps: 0,
        probedAt: DateTime.now(),
        errorReason: '分片$segInvalidReason',
      );
    }
    final kbps = _calcKbps(segSample.bytes.length, segSample.elapsedMs);
    return LiveLineProbeResult(
      url: initialUri.toString(),
      reachable: true,
      ttfbMs: ttfbMs,
      throughputKbps: kbps,
      probedAt: DateTime.now(),
    );
  }

  /// 识别伪 HTTP 200 错误页/地区限制纯文本响应，避免测速误把 40 字节错误页当成可播流。
  static String? detectNonMediaPayload(
    List<int> bytes, {
    String? mimeType,
    String? headText,
  }) {
    if (bytes.isEmpty) return '空响应流';

    final mime = (mimeType ?? '').trim().toLowerCase();
    if (mime == 'text/html' ||
        mime == 'application/xhtml+xml' ||
        mime == 'application/json' ||
        mime == 'application/xml' ||
        mime == 'text/xml' ||
        mime == 'application/javascript' ||
        mime == 'text/javascript') {
      return '非媒体响应 ($mime)';
    }

    if (bytes.length < 4096) {
      final decoded =
          headText ??
          utf8.decode(bytes, allowMalformed: true);
      final trimmed = decoded.trimLeft().toLowerCase();
      if (trimmed.startsWith('<!doctype') ||
          trimmed.startsWith('<html') ||
          trimmed.startsWith('<?xml') ||
          trimmed.startsWith('{') ||
          trimmed.startsWith('[')) {
        return '非媒体文本响应';
      }
      if (trimmed.contains('not available in your area') ||
          trimmed.contains('channel is not exist') ||
          trimmed.contains('does not exist') ||
          trimmed.contains('access denied') ||
          trimmed.contains('invalid token') ||
          trimmed.contains('geo-block') ||
          trimmed.contains('geoblock') ||
          trimmed.contains('forbidden') ||
          trimmed.contains('unauthorized')) {
        return '源站返回地区限制或失效提示';
      }
      if (mime == 'text/plain') {
        return '非媒体纯文本响应';
      }
      if (bytes.length < 512 && !_hasKnownMediaSignature(bytes)) {
        return '无效短响应 (${bytes.length}B)';
      }
    }

    return null;
  }

  static bool _hasKnownMediaSignature(List<int> bytes) {
    if (bytes.isEmpty) return false;
    // MPEG-TS sync byte 0x47
    if (bytes[0] == 0x47) return true;
    // FLV header "FLV"
    if (bytes.length >= 3 &&
        bytes[0] == 0x46 &&
        bytes[1] == 0x4C &&
        bytes[2] == 0x56) {
      return true;
    }
    // ISO BMFF / fMP4 ("ftyp", "moof", "styp") at offset 4
    if (bytes.length >= 8) {
      final box = String.fromCharCodes(bytes.sublist(4, 8));
      if (box == 'ftyp' || box == 'moof' || box == 'styp') {
        return true;
      }
    }
    return false;
  }

  static bool _looksLikePlaylistHeader(Uri uri, String? mime) {
    final path = uri.path.toLowerCase();
    final m = (mime ?? '').toLowerCase();
    return path.endsWith('.m3u8') ||
        path.endsWith('.m3u') ||
        m.contains('mpegurl') ||
        m.contains('x-mpegurl');
  }

  static Uri? _extractLastMediaUri(String playlistText, Uri baseUri) {
    final items = <String>[];
    for (final raw in playlistText.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      items.add(line);
    }
    if (items.isEmpty) return null;
    // 取最新（最后一个）分片或第一条子清单，避开主清单尾部可能排在后面的低清晰度。
    final chosen = playlistText.contains('#EXT-X-STREAM-INF')
        ? items.first
        : items.last;
    return baseUri.resolve(chosen);
  }

  static int _calcKbps(int byteCount, int elapsedMs) {
    if (byteCount <= 0) return 0;
    final seconds = (elapsedMs <= 0 ? 1 : elapsedMs) / 1000.0;
    return (byteCount / 1024.0 / seconds).round();
  }

  Future<({HttpClientResponse response, Uri finalUri})> _openUri(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
    DateTime deadline,
  ) async {
    var current = uri;
    for (var redirects = 0; redirects < 4; redirects++) {
      final rem = deadline.difference(DateTime.now());
      if (rem <= Duration.zero) {
        throw TimeoutException('probe timeout');
      }
      final req = await client.getUrl(current).timeout(rem);
      req.followRedirects = false;
      headers.forEach(req.headers.set);
      final resp = await req.close().timeout(
        deadline.difference(DateTime.now()),
      );
      if (resp.isRedirect) {
        final loc = resp.headers.value(HttpHeaders.locationHeader);
        await resp.drain<void>().catchError((_) {});
        if (loc == null || loc.isEmpty) {
          return (response: resp, finalUri: current);
        }
        current = current.resolve(loc);
        continue;
      }
      return (response: resp, finalUri: current);
    }
    throw const HttpException('Too many redirects');
  }

  Future<List<int>> _readTextBytes(
    HttpClientResponse response, {
    required DateTime deadline,
  }) async {
    final buffer = <int>[];
    final completer = Completer<List<int>>();
    final rem = deadline.difference(DateTime.now());
    if (rem <= Duration.zero) {
      throw TimeoutException('playlist read timeout');
    }
    late StreamSubscription<List<int>> sub;
    final timer = Timer(rem, () {
      unawaited(sub.cancel());
      if (!completer.isCompleted) {
        completer.complete(buffer);
      }
    });
    sub = response.listen(
      (chunk) {
        buffer.addAll(chunk);
        if (buffer.length >= 256 * 1024) {
          timer.cancel();
          unawaited(sub.cancel());
          if (!completer.isCompleted) {
            completer.complete(buffer);
          }
        }
      },
      onError: (Object err, StackTrace st) {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
      onDone: () {
        timer.cancel();
        if (!completer.isCompleted) {
          completer.complete(buffer);
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  Future<({List<int> bytes, int elapsedMs})> _readStreamSample(
    HttpClientResponse response, {
    required DateTime deadline,
    required int maxBytes,
    required Duration window,
    required bool peekPlaylistOnly,
  }) async {
    final buffer = <int>[];
    final sw = Stopwatch()..start();
    final completer = Completer<({List<int> bytes, int elapsedMs})>();
    final remainingToDeadline = deadline.difference(DateTime.now());
    if (remainingToDeadline <= Duration.zero) {
      return (bytes: buffer, elapsedMs: sw.elapsedMilliseconds);
    }
    final capDuration = remainingToDeadline < window
        ? remainingToDeadline
        : window;

    late StreamSubscription<List<int>> sub;
    void finish() {
      if (completer.isCompleted) return;
      sw.stop();
      completer.complete((bytes: buffer, elapsedMs: sw.elapsedMilliseconds));
    }

    final timer = Timer(capDuration, () {
      unawaited(sub.cancel());
      finish();
    });

    sub = response.listen(
      (chunk) {
        buffer.addAll(chunk);
        // 若已知是 m3u8 清单且尚未超限，等其完整接收即可，无需等到窗口超时。
        if (!peekPlaylistOnly && buffer.length >= maxBytes) {
          timer.cancel();
          unawaited(sub.cancel());
          finish();
        } else if (peekPlaylistOnly && buffer.length >= 256 * 1024) {
          timer.cancel();
          unawaited(sub.cancel());
          finish();
        }
      },
      onError: (Object err, StackTrace st) {
        timer.cancel();
        if (buffer.isNotEmpty) {
          finish();
        } else if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
      onDone: () {
        timer.cancel();
        finish();
      },
      cancelOnError: true,
    );

    return completer.future;
  }

  static Map<String, String> _effectiveHeaders(Map<String, String> raw) {
    return LivePlaylistParser.buildPlaybackHeaders(
      raw,
      fallbackUserAgent: getRandomUA(),
    );
  }

  static HttpClient _createClient({
    required Duration timeout,
    required String initialUrl,
  }) {
    final client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = ProxyRoutingService.buildSessionProxyFinder(
      initialUrl: initialUrl,
    );
    if (ProxyRoutingService.readSnapshot().isActive) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    return client;
  }
}
