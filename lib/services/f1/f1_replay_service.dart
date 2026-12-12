import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/utils/async_single_flight.dart';

/// 通用文本请求注入签名，便于单元测试完全离线验证解析与选流逻辑。
typedef F1HttpFetcher =
    Future<({int statusCode, String body, Uri finalUri})> Function(
      String url, {
      Map<String, String> headers,
    });

/// F1 赛事回放双引擎聚合与多 CDN 选流服务。
///
/// - **主引擎（央视体育 `sports.cctv.com` + `vdn.apps.cntv.cn`）**：覆盖 2024–2026 完整
///   正赛全场（90–120 分钟）、排位赛、冲刺赛与官方集锦；显式拦截专有加密路径（`/asp/h5e/`、
///   `/asp/enc/`），仅采用公开未加密 `hls_url`（`/asp/hls/850` 与 `/asp/hls/450`）并在
///   双公开 CDN 间自动校验容灾。
/// - **补充引擎（哔哩哔哩公开接口）**：提供未加密 720P 正赛、排位赛、冲刺赛（含广东体育/
///   五星体育解说）与复盘集锦，使用公开 HTML5 高清直连 MP4 及多 `backup_url` 容灾。
class F1ReplayService extends ChangeNotifier {
  F1ReplayService({F1Repository? repository, F1HttpFetcher? httpFetcher})
    : _repository = repository ?? F1Repository.instance,
      _httpFetcher = httpFetcher {
    _repository.addListener(_onRepoChanged);
  }

  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String cctvReferer = 'https://sports.cctv.com/';
  static const String bilibiliReferer = 'https://www.bilibili.com/';

  static const Duration autoRefreshMaxAge = Duration(hours: 2);

  static const List<String> _knownGrandPrixNames = [
    '澳大利亚大奖赛',
    '中国大奖赛',
    '日本大奖赛',
    '巴林大奖赛',
    '沙特阿拉伯大奖赛',
    '沙特大奖赛',
    '迈阿密大奖赛',
    '艾米利亚-罗马涅大奖赛',
    '艾米利亚·罗马涅大奖赛',
    '伊莫拉大奖赛',
    '摩纳哥大奖赛',
    '西班牙大奖赛',
    '马德里大奖赛',
    '加拿大大奖赛',
    '奥地利大奖赛',
    '英国大奖赛',
    '比利时大奖赛',
    '匈牙利大奖赛',
    '荷兰大奖赛',
    '意大利大奖赛',
    '阿塞拜疆大奖赛',
    '新加坡大奖赛',
    '美国大奖赛',
    '墨西哥城大奖赛',
    '墨西哥大奖赛',
    '圣保罗大奖赛',
    '巴西大奖赛',
    '拉斯维加斯大奖赛',
    '卡塔尔大奖赛',
    '阿布扎比大奖赛',
  ];

  static final RegExp _htmlTagRx = RegExp(r'<[^>]+>');
  static final RegExp _guidInImgRx = RegExp(r'/([0-9a-fA-F]{32})-');
  static final RegExp _guidInHtmlRx = RegExp(
    r'''(?:var\s+guid\s*=|guid\s*[:=])\s*["']([0-9a-fA-F]{32})["']''',
  );
  static final RegExp _yearRx = RegExp(r'(20[12]\d)');
  static final RegExp _encryptedCctvHlsPathRx = RegExp(
    r'/asp/(?:h5e|enc\d*)/hls/',
    caseSensitive: false,
  );
  static const List<String> _cctvPlainCdnHosts = [
    'newcntv.qcloudcdn.com',
    'hls.cntv.lxdns.com',
  ];

  final F1Repository _repository;
  final F1HttpFetcher? _httpFetcher;
  final AsyncSingleFlight<void> _refreshFlight = AsyncSingleFlight<void>();

  List<F1ReplayItem> _items = const [];
  bool _loading = false;
  bool _cacheLoaded = false;
  bool _lastBilibiliEnabled = true;
  DateTime? _lastRefreshedAt;
  String? _lastError;
  String _bilibiliCookie = '';
  DateTime? _bilibiliCookieAt;

  F1Repository get repository => _repository;
  List<F1ReplayItem> get items => _items;
  bool get loading => _loading;
  String? get lastError => _lastError;

  @override
  void dispose() {
    _repository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() {
    if (!_cacheLoaded) {
      if (hasListeners && _repository.isInitialized) {
        loadFromCache();
      }
      return;
    }
    if (_lastBilibiliEnabled != _repository.bilibiliReplayEnabled) {
      _lastBilibiliEnabled = _repository.bilibiliReplayEnabled;
      if (!_lastBilibiliEnabled) {
        _items = [
          for (final it in _items)
            if (it.source != F1ReplaySource.bilibili) it,
        ];
        notifyListeners();
      } else {
        unawaited(refreshCatalog(force: true));
      }
    } else if (hasListeners) {
      notifyListeners();
    }
  }

  void loadFromCache() {
    final previousBilibiliEnabled = _lastBilibiliEnabled;
    _lastBilibiliEnabled = _repository.bilibiliReplayEnabled;
    final cached = _repository.loadCachedReplays();
    _items = cached.isNotEmpty ? _filterBySettings(cached) : const [];
    if (_lastBilibiliEnabled &&
        (!previousBilibiliEnabled ||
            (cached.isNotEmpty &&
                !cached.any((e) => e.source == F1ReplaySource.bilibili)))) {
      _lastRefreshedAt = null;
    }
    _cacheLoaded = true;
    notifyListeners();
  }

  List<F1ReplayItem> _filterBySettings(List<F1ReplayItem> raw) {
    if (_repository.bilibiliReplayEnabled) return raw;
    return [
      for (final item in raw)
        if (item.source != F1ReplaySource.bilibili) item,
    ];
  }

  bool get needsRefresh {
    if (_items.isEmpty) return true;
    final refreshed = _lastRefreshedAt;
    if (refreshed == null) return true;
    return DateTime.now().difference(refreshed) > autoRefreshMaxAge;
  }

  Future<void> ensureReady({bool forceRefresh = false}) async {
    await _repository.tryEnsureInitialized();
    if (!_cacheLoaded) {
      loadFromCache();
    }
    if (forceRefresh || needsRefresh) {
      await refreshCatalog(force: forceRefresh);
    }
  }

  void trimMemory() {
    if (_loading || (_items.isEmpty && !_cacheLoaded)) return;
    _items = const [];
    _cacheLoaded = false;
    notifyListeners();
  }

  /// 聚合刷新央视体育官方 F1 全场回放（2024–2026 正赛/排位/冲刺/集锦）与 B 站补充源。
  Future<void> refreshCatalog({bool force = false}) {
    return _refreshFlight.run(() async {
      await _repository.tryEnsureInitialized();
      _loading = true;
      _lastError = null;
      notifyListeners();

      try {
        final merged = <String, F1ReplayItem>{};
        var anySuccess = false;
        Object? firstErr;

        // 1. 主引擎：央视体育官方 F1 全场录像、排位赛与官方集锦
        final cctvTasks = <Future<List<F1ReplayItem>>>[
          _fetchCctvPage(qtext: 'F1', vtime: '3', page: 1, pageSize: 30),
          _fetchCctvPage(qtext: 'F1', vtime: '3', page: 2, pageSize: 30),
          _fetchCctvPage(qtext: 'F1', vtime: '3', page: 3, pageSize: 30),
          _fetchCctvPage(qtext: 'F1', vtime: '2', page: 1, pageSize: 30),
          _fetchCctvPage(qtext: 'F1', vtime: '2', page: 2, pageSize: 30),
          _fetchCctvPage(qtext: 'F1 排位赛', vtime: '2', page: 1, pageSize: 25),
          _fetchCctvPage(qtext: 'F1 集锦', vtime: '1', page: 1, pageSize: 25),
        ];

        final cctvResults = await Future.wait(
          cctvTasks.map((future) async {
            try {
              final list = await future;
              anySuccess = true;
              return list;
            } catch (err) {
              firstErr ??= err;
              return const <F1ReplayItem>[];
            }
          }),
        );
        for (final list in cctvResults) {
          for (final item in list) {
            merged.putIfAbsent(item.id, () => item);
          }
        }

        // 2. 补充引擎：哔哩哔哩（排位赛 / 冲刺赛 / 粤语 / 五星解说集锦）
        if (_repository.bilibiliReplayEnabled) {
          final currentYear = DateTime.now().year;
          final biliQueries = [
            ('F1 $currentYear 正赛', '4'),
            ('F1 $currentYear 排位赛', '4'),
            ('F1 $currentYear 冲刺赛', '3'),
            ('F1 $currentYear 正赛 全场集锦', '2'),
          ];
          for (final (kw, dur) in biliQueries) {
            try {
              final list = await _fetchBilibiliSearch(
                keyword: kw,
                durationBucket: dur,
              );
              if (list.isNotEmpty) {
                anySuccess = true;
                for (final item in list) {
                  merged.putIfAbsent(item.id, () => item);
                }
              }
            } catch (err) {
              KazumiLogger().w('F1ReplayService: B站补充检索失败 ($kw)', error: err);
            }
          }
        }

        if (merged.isNotEmpty) {
          final sorted = merged.values.toList(growable: false)
            ..sort(_compareReplayItems);
          _items = _filterBySettings(sorted);
          _lastRefreshedAt = DateTime.now();
          await _repository.saveCachedReplays(sorted);
        } else if (!anySuccess && firstErr != null) {
          _lastError = _describeError(firstErr);
        }
      } catch (err) {
        _lastError = _describeError(err);
        KazumiLogger().w('F1ReplayService: 刷新 F1 回放目录失败', error: err);
      } finally {
        _loading = false;
        _cacheLoaded = true;
        notifyListeners();
      }
    });
  }

  /// 按关键词实时检索央视体育 + 哔哩哔哩历史 F1 回放，并与本地目录合并去重。
  Future<List<F1ReplayItem>> searchRemote(String rawQuery) async {
    await _repository.tryEnsureInitialized();
    final q = rawQuery.trim();
    if (q.isEmpty) return _items;

    final merged = <String, F1ReplayItem>{};
    for (final item in filterReplays(query: q)) {
      merged[item.id] = item;
    }

    final cctvQuery = q.toUpperCase().contains('F1') ? q : 'F1 $q';
    try {
      final results = await Future.wait([
        _fetchCctvPage(
          qtext: cctvQuery,
          vtime: '3',
          page: 1,
          pageSize: 20,
          sort: 'relevance',
        ).catchError((_) => const <F1ReplayItem>[]),
        _fetchCctvPage(
          qtext: cctvQuery,
          vtime: '2',
          page: 1,
          pageSize: 20,
          sort: 'relevance',
        ).catchError((_) => const <F1ReplayItem>[]),
        if (_repository.bilibiliReplayEnabled)
          _fetchBilibiliSearch(
            keyword: cctvQuery,
            durationBucket: '0',
          ).catchError((_) => const <F1ReplayItem>[]),
      ]);
      for (final list in results) {
        for (final item in list) {
          if (_matchesQuery(item, q)) {
            merged.putIfAbsent(item.id, () => item);
          }
        }
      }
    } catch (_) {}

    final sorted = merged.values.toList(growable: false)
      ..sort(_compareReplayItems);
    return sorted;
  }

  /// 解析单条 F1 回放的多路可播高清视频流（自动按最高清晰度选流并返回备用 CDN 线路）。
  Future<F1ResolvedReplay> resolveReplay(F1ReplayItem item) async {
    switch (item.source) {
      case F1ReplaySource.cctv:
        return _resolveCctvReplay(item);
      case F1ReplaySource.bilibili:
        return _resolveBilibiliReplay(item);
    }
  }

  List<int> get availableSeasons {
    final years = <int>{};
    for (final item in _items) {
      if (item.season >= 2020) {
        years.add(item.season);
      }
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  List<F1ReplayItem> filterReplays({
    F1SessionType sessionType = F1SessionType.all,
    int? season,
    F1ReplaySource? source,
    String query = '',
    bool favoritesOnly = false,
  }) {
    final trimmed = query.trim();
    return [
      for (final item in _items)
        if ((sessionType == F1SessionType.all ||
                item.sessionType == sessionType) &&
            (season == null || item.season == season) &&
            (source == null || item.source == source) &&
            (!favoritesOnly || _repository.isReplayFavorite(item.id)) &&
            (trimmed.isEmpty || _matchesQuery(item, trimmed)))
          item,
    ];
  }

  static bool _matchesQuery(F1ReplayItem item, String query) {
    final tokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) return true;
    final haystack =
        '${item.title} ${item.grandPrixName} ${item.season} ${item.sessionType.label} ${item.broadcasterTag} ${item.source.label}'
            .toLowerCase();
    return tokens.every(haystack.contains);
  }

  static int _compareReplayItems(F1ReplayItem a, F1ReplayItem b) {
    final dateCmp = b.publishedAt.compareTo(a.publishedAt);
    if (dateCmp != 0) return dateCmp;
    // 同日正赛优先于排位赛/集锦，央视官方优先于 B 站补充。
    final typeRank = _sessionRank(a.sessionType).compareTo(
      _sessionRank(b.sessionType),
    );
    if (typeRank != 0) return typeRank;
    return a.source.index.compareTo(b.source.index);
  }

  static int _sessionRank(F1SessionType t) => switch (t) {
    F1SessionType.race => 0,
    F1SessionType.qualifying => 1,
    F1SessionType.sprint => 2,
    F1SessionType.practice => 3,
    F1SessionType.highlights => 4,
    F1SessionType.other => 5,
    F1SessionType.all => 6,
  };

  // === CCTV 引擎 ===

  Future<List<F1ReplayItem>> _fetchCctvPage({
    required String qtext,
    required String vtime,
    required int page,
    required int pageSize,
    String sort = 'date',
  }) async {
    final uri = Uri.https('search.cctv.com', '/ifsearch.php', {
      'page': page.toString(),
      'qtext': qtext,
      'sort': sort,
      'pageSize': pageSize.toString(),
      'type': 'video',
      'vtime': vtime,
      'datepid': '1',
      'channel': '',
      'pageflag': '0',
    });
    final res = await _get(
      uri.toString(),
      headers: const {'User-Agent': _browserUa, 'Referer': cctvReferer},
    );
    if (res.statusCode >= 400) {
      throw HttpException('CCTV 检索 HTTP ${res.statusCode}');
    }
    return parseCctvSearchJson(res.body);
  }

  /// 解析 `search.cctv.com/ifsearch.php` 响应，严格过滤非体育频道与非 F1 节目。
  static List<F1ReplayItem> parseCctvSearchJson(String rawBody) {
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map) return const [];
    final rawList = decoded['list'];
    if (rawList is! List) return const [];

    final results = <F1ReplayItem>[];
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final channel = (entry['channel'] as String? ?? '').trim();
      final urlLink = (entry['urllink'] as String? ?? '').trim();
      if (urlLink.isEmpty ||
          (!urlLink.startsWith('http://') && !urlLink.startsWith('https://'))) {
        continue;
      }
      final isSportsChannel =
          channel == '体育' || urlLink.contains('sports.cctv.com');
      if (!isSportsChannel) continue;

      final rawTitle =
          (entry['all_title'] as String?) ?? (entry['title'] as String?) ?? '';
      final cleanTitle = _cleanTitle(rawTitle);
      if (cleanTitle.isEmpty || !_isStrictF1Title(cleanTitle)) continue;

      final rawId = (entry['id']?.toString() ?? '').trim();
      final canonicalKey = rawId.isNotEmpty ? rawId : urlLink;
      final duration = (entry['durations'] as num?)?.toInt() ?? 0;
      final uploadTimeStr = (entry['uploadtime'] as String? ?? '').trim();
      final publishedAt = _parseCctvDateTime(uploadTimeStr);
      final imgLink = (entry['imglink'] as String? ?? '').trim();
      final guidMatch = _guidInImgRx.firstMatch(imgLink);
      final season = _inferSeason(cleanTitle, publishedAt);
      final gpName = _extractGrandPrixName(cleanTitle);
      final sessionType = _classifySession(cleanTitle, duration);

      // 过滤小于 90 秒的碎片短讯，只保留全场录像、完整排位/冲刺与精华集锦。
      if (duration > 0 && duration < 90) continue;

      results.add(
        F1ReplayItem(
          id: F1ReplayItem.computeStableId(F1ReplaySource.cctv, canonicalKey),
          source: F1ReplaySource.cctv,
          rawId: canonicalKey,
          title: _formatDisplayTitle(cleanTitle, season),
          season: season,
          grandPrixName: gpName,
          sessionType: sessionType,
          pageUrl: urlLink,
          coverUrl: imgLink,
          durationSeconds: duration,
          publishedAt: publishedAt,
          hintGuid: guidMatch?.group(1) ?? '',
          broadcasterTag: (entry['TV'] as String? ?? '').trim().isNotEmpty
              ? (entry['TV'] as String).trim()
              : '央视体育',
        ),
      );
    }
    return results;
  }

  Future<F1ResolvedReplay> _resolveCctvReplay(F1ReplayItem item) async {
    var guid = item.hintGuid.trim();
    if (guid.length != 32) {
      final pageRes = await _get(
        item.pageUrl,
        headers: const {'User-Agent': _browserUa, 'Referer': cctvReferer},
      );
      if (pageRes.statusCode >= 400) {
        throw HttpException('读取央视视频页失败 (HTTP ${pageRes.statusCode})');
      }
      guid = extractGuidFromCctvHtml(pageRes.body) ?? '';
    }
    if (guid.length != 32) {
      throw const FormatException('未能在央视回放页解析到有效视频 GUID');
    }

    final infoUrl =
        'https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid=$guid';
    final infoRes = await _get(
      infoUrl,
      headers: const {'User-Agent': _browserUa, 'Referer': cctvReferer},
    );
    if (infoRes.statusCode >= 400) {
      throw HttpException('读取央视流配置失败 (HTTP ${infoRes.statusCode})');
    }
    final info = jsonDecode(infoRes.body);
    if (info is! Map) {
      throw const FormatException('央视视频流接口返回格式异常');
    }

    // 禁用 manifest.hls_h5e_url / hls_enc_url / hls_enc2_url：
    // 这些路径对应央视私有加密切片，标准解码器会出现严重花屏。仅采用公开未加密 hls_url。
    final rawHlsUrl = (info['hls_url'] as String? ?? '').trim();
    if (!rawHlsUrl.startsWith('http') ||
        isUnsupportedEncryptedCctvHlsUrl(rawHlsUrl)) {
      throw const FormatException('当前央视回放暂未提供未加密可播流，请切换哔哩哔哩来源观看');
    }

    final masterRes = await _get(
      rawHlsUrl,
      headers: const {'User-Agent': _browserUa, 'Referer': cctvReferer},
    );
    if (masterRes.statusCode >= 400) {
      throw HttpException('读取央视未加密播放清单失败 (HTTP ${masterRes.statusCode})');
    }
    if (isUnsupportedEncryptedCctvHlsUrl(masterRes.finalUri.toString()) ||
        !masterRes.body.contains('#EXTM3U')) {
      throw const FormatException('当前央视回放暂未提供未加密可播流，请切换哔哩哔哩来源观看');
    }

    final bestVariant = pickHighestBandwidthHlsVariant(
      masterRes.body,
      masterRes.finalUri,
    );
    if (bestVariant == null ||
        isUnsupportedEncryptedCctvHlsUrl(bestVariant.url)) {
      throw const FormatException('当前央视回放暂未提供未加密可播流，请切换哔哩哔哩来源观看');
    }
    final baseVariantUrl = bestVariant.url;

    final resolvedLines = <F1ResolvedStreamLine>[];
    final seenUrls = <String>{};
    void addLine({
      required String label,
      required String url,
      required String cdnNote,
    }) {
      if (url.isEmpty ||
          isUnsupportedEncryptedCctvHlsUrl(url) ||
          !seenUrls.add(url)) {
        return;
      }
      resolvedLines.add(
        F1ResolvedStreamLine(
          id: 'cctv-${resolvedLines.length}',
          label: label,
          url: url,
          format: VideoSourceFormat.hls,
          headers: const {
            'User-Agent': _browserUa,
            'Referer': cctvReferer,
          },
          referer: cctvReferer,
          cdnNote: cdnNote,
        ),
      );
    }

    final upgraded850 = deriveCctvUnencrypted850Url(baseVariantUrl);
    if (upgraded850 != null) {
      final candidates850 = [
        upgraded850,
        ...deriveCctvAlternatePlainCdnUrls(upgraded850),
      ];
      final verified850 = await Future.wait(
        candidates850.map(_verifyUnencryptedMediaPlaylist),
      );
      final valid850 = verified850.whereType<String>().toList(growable: false);
      if (valid850.isNotEmpty) {
        addLine(
          label: '央视未加密主线',
          url: valid850.first,
          cdnNote: 'CNTV Plain 850',
        );
        for (final alt in valid850.skip(1)) {
          addLine(
            label: '央视未加密备线',
            url: alt,
            cdnNote: 'CNTV Plain 850 备',
          );
        }
      }
    }

    addLine(
      label: resolvedLines.isEmpty ? '央视未加密主线' : '央视流畅备线',
      url: baseVariantUrl,
      cdnNote: bestVariant.resolution.isNotEmpty
          ? 'CNTV Plain · ${bestVariant.resolution}'
          : 'CNTV Plain',
    );

    if (resolvedLines.length < 2) {
      final altBaseUrls = deriveCctvAlternatePlainCdnUrls(baseVariantUrl);
      if (altBaseUrls.isNotEmpty) {
        final verifiedAltBase = await Future.wait(
          altBaseUrls.map(_verifyUnencryptedMediaPlaylist),
        );
        for (final alt in verifiedAltBase.whereType<String>()) {
          addLine(
            label: '央视流畅备线',
            url: alt,
            cdnNote: bestVariant.resolution.isNotEmpty
                ? 'CNTV Plain · ${bestVariant.resolution} 备'
                : 'CNTV Plain 备',
          );
        }
      }
    }

    if (resolvedLines.isEmpty) {
      throw const FormatException('未能获取到可播放的央视未加密 F1 回放流');
    }

    final totalLen =
        double.tryParse(
          (info['video'] is Map ? (info['video'] as Map)['totalLength'] : null)
                  ?.toString() ??
              '',
        )?.round() ??
        item.durationSeconds;

    return F1ResolvedReplay(
      lines: resolvedLines,
      resolvedTitle: item.title,
      resolvedDurationSeconds: totalLen,
    );
  }

  Future<String?> _verifyUnencryptedMediaPlaylist(String url) async {
    if (isUnsupportedEncryptedCctvHlsUrl(url)) return null;
    try {
      final res = await _get(
        url,
        headers: const {'User-Agent': _browserUa, 'Referer': cctvReferer},
      );
      final finalUrl = res.finalUri.toString();
      if (res.statusCode >= 400 ||
          isUnsupportedEncryptedCctvHlsUrl(finalUrl) ||
          !res.body.contains('#EXTM3U') ||
          !res.body.contains('#EXTINF:')) {
        return null;
      }
      return finalUrl;
    } catch (err) {
      KazumiLogger().w('F1ReplayService: 央视未加密备选线路校验失败 ($url)', error: err);
      return null;
    }
  }

  /// 判断是否为央视专有加密 HLS 路径（`/asp/h5e/hls/`、`/asp/enc/hls/` 等）。
  static bool isUnsupportedEncryptedCctvHlsUrl(String url) =>
      _encryptedCctvHlsPathRx.hasMatch(url);

  /// 仅当传入未加密 `/asp/hls/450/.../450.m3u8` 时推导同路径未加密 `850.m3u8`。
  static String? deriveCctvUnencrypted850Url(String variantUrl) {
    if (isUnsupportedEncryptedCctvHlsUrl(variantUrl)) return null;
    final uri = Uri.tryParse(variantUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final path = uri.path;
    if (!path.contains('/asp/hls/450/') || !path.endsWith('/450.m3u8')) {
      return null;
    }
    final upgradedPath = path
        .replaceFirst('/asp/hls/450/', '/asp/hls/850/')
        .replaceFirst(RegExp(r'/450\.m3u8$'), '/850.m3u8');
    return uri.replace(path: upgradedPath).toString();
  }

  /// 为已知公开未加密 CNTV CDN 推导其余互备 CDN URL。
  static List<String> deriveCctvAlternatePlainCdnUrls(String plainUrl) {
    if (isUnsupportedEncryptedCctvHlsUrl(plainUrl)) return const [];
    final uri = Uri.tryParse(plainUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        !uri.path.contains('/asp/hls/')) {
      return const [];
    }
    final currentHost = uri.host.toLowerCase();
    if (!_cctvPlainCdnHosts.contains(currentHost)) return const [];
    return [
      for (final host in _cctvPlainCdnHosts)
        if (host != currentHost) uri.replace(host: host).toString(),
    ];
  }

  /// 从央视 `.shtml` 页面源码提取 32 位十六进制 `guid`。
  static String? extractGuidFromCctvHtml(String html) =>
      _guidInHtmlRx.firstMatch(html)?.group(1);

  /// 从 HLS 主清单选出最高 `BANDWIDTH`（跳过专有加密路径）的子清单 URL。
  static ({String url, int bandwidth, String resolution})?
  pickHighestBandwidthHlsVariant(String masterPlaylist, Uri baseUri) {
    final lines = masterPlaylist.split(RegExp(r'\r?\n'));
    if (!masterPlaylist.contains('#EXT-X-STREAM-INF')) {
      final selfUrl = baseUri.toString();
      if (isUnsupportedEncryptedCctvHlsUrl(selfUrl)) return null;
      return (url: selfUrl, bandwidth: 0, resolution: '');
    }

    ({String url, int bandwidth, String resolution})? best;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;

      final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bw = int.tryParse(bwMatch?.group(1) ?? '') ?? 0;
      final resMatch = RegExp(r'RESOLUTION=(\d+x\d+)').firstMatch(line);
      final res = resMatch?.group(1) ?? '';

      String? target;
      for (var j = i + 1; j < lines.length; j++) {
        final next = lines[j].trim();
        if (next.isEmpty) continue;
        if (next.startsWith('#')) {
          if (next.startsWith('#EXT-X-STREAM-INF:')) break;
          continue;
        }
        target = next;
        break;
      }
      if (target == null) continue;
      final resolved = baseUri.resolve(target).toString();
      if (isUnsupportedEncryptedCctvHlsUrl(resolved)) continue;
      if (best == null || bw >= best.bandwidth) {
        best = (url: resolved, bandwidth: bw, resolution: res);
      }
    }
    return best;
  }

  // === 哔哩哔哩补充引擎 ===

  Future<void> _ensureBilibiliCookie() async {
    if (_httpFetcher != null) return;
    final at = _bilibiliCookieAt;
    if (_bilibiliCookie.isNotEmpty &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 30)) {
      return;
    }
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final resp = await dio.get<String>(
        'https://www.bilibili.com/',
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'User-Agent': _browserUa},
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final setCookies = resp.headers[HttpHeaders.setCookieHeader] ?? const [];
      final pairs = <String>[];
      for (final raw in setCookies) {
        final firstPart = raw.split(';').first.trim();
        if (firstPart.contains('=')) {
          pairs.add(firstPart);
        }
      }
      if (pairs.isNotEmpty) {
        _bilibiliCookie = pairs.join('; ');
        _bilibiliCookieAt = DateTime.now();
      }
    } catch (_) {
    } finally {
      dio.close();
    }
  }

  Future<List<F1ReplayItem>> _fetchBilibiliSearch({
    required String keyword,
    required String durationBucket,
  }) async {
    await _ensureBilibiliCookie();
    final uri = Uri.https('api.bilibili.com', '/x/web-interface/search/type', {
      'search_type': 'video',
      'order': 'pubdate',
      if (durationBucket != '0') 'duration': durationBucket,
      'keyword': keyword,
    });
    final res = await _get(
      uri.toString(),
      headers: {
        'User-Agent': _browserUa,
        'Referer': bilibiliReferer,
        if (_bilibiliCookie.isNotEmpty) 'Cookie': _bilibiliCookie,
      },
    );
    if (res.statusCode >= 400) {
      throw HttpException('B站检索 HTTP ${res.statusCode}');
    }
    return parseBilibiliSearchJson(res.body);
  }

  /// 解析 B 站视频搜索响应，严格筛除手游、F1 24/25 游戏实况、播客与非 F1 赛事。
  static List<F1ReplayItem> parseBilibiliSearchJson(String rawBody) {
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map || decoded['code'] != 0) return const [];
    final data = decoded['data'];
    if (data is! Map) return const [];
    final rawList = data['result'];
    if (rawList is! List) return const [];

    final results = <F1ReplayItem>[];
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final bvid = (entry['bvid'] as String? ?? '').trim();
      if (bvid.isEmpty) continue;
      final cleanTitle = _cleanTitle(entry['title'] as String? ?? '');
      if (cleanTitle.isEmpty || !_isRelevantBilibiliF1Replay(cleanTitle)) {
        continue;
      }
      final durationSec = _parseBilibiliDuration(
        entry['duration']?.toString() ?? '',
      );
      if (durationSec < 240) continue;

      final pubdateSec = (entry['pubdate'] as num?)?.toInt() ?? 0;
      final publishedAt = pubdateSec > 0
          ? DateTime.fromMillisecondsSinceEpoch(pubdateSec * 1000)
          : DateTime.now();
      var pic = (entry['pic'] as String? ?? '').trim();
      if (pic.startsWith('//')) {
        pic = 'https:$pic';
      }
      final author = (entry['author'] as String? ?? '').trim();
      final season = _inferSeason(cleanTitle, publishedAt);
      final gpName = _extractGrandPrixName(cleanTitle);
      final sessionType = _classifySession(cleanTitle, durationSec);

      final broadcasterTag = cleanTitle.contains('五星体育')
          ? '五星体育 · B站'
          : (cleanTitle.contains('广东体育') || cleanTitle.contains('廣體'))
          ? '广东体育 · B站'
          : author.isNotEmpty
          ? 'B站 · $author'
          : '哔哩哔哩';

      results.add(
        F1ReplayItem(
          id: F1ReplayItem.computeStableId(F1ReplaySource.bilibili, bvid),
          source: F1ReplaySource.bilibili,
          rawId: bvid,
          title: cleanTitle,
          season: season,
          grandPrixName: gpName,
          sessionType: sessionType,
          pageUrl: 'https://www.bilibili.com/video/$bvid/',
          coverUrl: pic,
          durationSeconds: durationSec,
          publishedAt: publishedAt,
          broadcasterTag: broadcasterTag,
        ),
      );
    }
    return results;
  }

  Future<F1ResolvedReplay> _resolveBilibiliReplay(F1ReplayItem item) async {
    await _ensureBilibiliCookie();
    final headers = {
      'User-Agent': _browserUa,
      'Referer': bilibiliReferer,
      if (_bilibiliCookie.isNotEmpty) 'Cookie': _bilibiliCookie,
    };

    final viewRes = await _get(
      'https://api.bilibili.com/x/web-interface/view?bvid=${Uri.encodeQueryComponent(item.rawId)}',
      headers: headers,
    );
    if (viewRes.statusCode >= 400) {
      throw HttpException('获取 B 站视频信息失败 (HTTP ${viewRes.statusCode})');
    }
    final viewJson = jsonDecode(viewRes.body);
    if (viewJson is! Map || viewJson['code'] != 0 || viewJson['data'] is! Map) {
      throw const FormatException('B 站视频信息不可用');
    }
    final viewData = viewJson['data'] as Map;
    final cid = (viewData['cid'] as num?)?.toInt() ?? 0;
    if (cid <= 0) {
      throw const FormatException('未能获取 B 站视频 CID');
    }

    final playUri = Uri.https('api.bilibili.com', '/x/player/playurl', {
      'bvid': item.rawId,
      'cid': cid.toString(),
      'qn': '80',
      'fnval': '1',
      'platform': 'html5',
      'high_quality': '1',
    });
    final playRes = await _get(playUri.toString(), headers: headers);
    if (playRes.statusCode >= 400) {
      throw HttpException('获取 B 站播放流失败 (HTTP ${playRes.statusCode})');
    }
    final playJson = jsonDecode(playRes.body);
    if (playJson is! Map || playJson['code'] != 0 || playJson['data'] is! Map) {
      throw const FormatException('B 站播放流暂不可用');
    }

    final durl = (playJson['data'] as Map)['durl'];
    if (durl is! List || durl.isEmpty || durl.first is! Map) {
      throw const FormatException('未解析到 B 站可播直链');
    }
    final first = durl.first as Map;
    final primaryUrl = (first['url'] as String? ?? '').trim();
    final backups = <String>[
      for (final b in (first['backup_url'] as List? ?? const []))
        if (b is String && b.trim().startsWith('http')) b.trim(),
    ];

    final allUrls = <String>[
      if (primaryUrl.startsWith('http')) primaryUrl,
      ...backups,
    ];
    final seen = <String>{};
    final lines = <F1ResolvedStreamLine>[];
    for (final u in allUrls) {
      if (!seen.add(u)) continue;
      lines.add(
        F1ResolvedStreamLine(
          id: 'bili-${lines.length}',
          label: lines.isEmpty ? '哔哩哔哩主线' : '哔哩哔哩备线 ${lines.length}',
          url: u,
          format: VideoSourceFormat.auto,
          headers: const {
            'User-Agent': _browserUa,
            'Referer': bilibiliReferer,
          },
          referer: bilibiliReferer,
          cdnNote: 'Bilibili CDN',
        ),
      );
    }

    if (lines.isEmpty) {
      throw const FormatException('未解析到有效的 B 站媒体地址');
    }

    final durSec =
        (viewData['duration'] as num?)?.toInt() ?? item.durationSeconds;
    return F1ResolvedReplay(
      lines: lines,
      resolvedTitle: item.title,
      resolvedDurationSeconds: durSec,
    );
  }

  // === 工具与解析方法 ===

  Future<({int statusCode, String body, Uri finalUri})> _get(
    String url, {
    Map<String, String> headers = const {},
  }) async {
    final override = _httpFetcher;
    if (override != null) {
      return override(url, headers: headers);
    }
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    try {
      final resp = await dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: headers,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      return (
        statusCode: resp.statusCode ?? 200,
        body: resp.data ?? '',
        finalUri: resp.realUri,
      );
    } finally {
      dio.close();
    }
  }

  static String _cleanTitle(String raw) => raw
      .replaceAll(_htmlTagRx, '')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _isStrictF1Title(String title) {
    final upper = title.toUpperCase();
    return upper.contains('F1') ||
        title.contains('一级方程式') ||
        title.contains('大奖赛');
  }

  static bool _isRelevantBilibiliF1Replay(String title) {
    final lower = title.toLowerCase();
    final hasF1 =
        lower.contains('f1') ||
        lower.contains('fone') ||
        lower.contains('f one') ||
        title.contains('一级方程式') ||
        title.contains('一級方程式');
    if (!hasF1) return false;
    const blocked = [
      'monoposto',
      '游戏',
      '手游',
      '实况',
      '播客',
      'h.league',
      'f2',
      'f3',
      'f4',
      'motogp',
      '女子学院',
      'f1 academy',
      'f1学院',
      '模拟器',
      '神力科莎',
      'gt7',
      '地平线',
      '乐高',
      '模型',
      '开箱',
      '数据回放',
    ];
    for (final bad in blocked) {
      if (lower.contains(bad)) return false;
    }
    const replaySignals = [
      '正赛',
      '正賽',
      '主赛事',
      '主賽事',
      '排位',
      '排位賽',
      '冲刺',
      '衝刺',
      '练习',
      '練習',
      '一练',
      '二练',
      '三练',
      '集锦',
      '集錦',
      '全场',
      '全場',
      '大奖赛',
      '大獎賽',
      'race',
      'qualifying',
      'sprint',
    ];
    return replaySignals.any((k) => lower.contains(k));
  }

  static int _parseBilibiliDuration(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return m * 60 + s;
    }
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + s;
    }
    return int.tryParse(raw.trim()) ?? 0;
  }

  static DateTime _parseCctvDateTime(String raw) {
    final normalized = raw.replaceFirst(' ', 'T');
    return DateTime.tryParse(normalized) ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  static int _inferSeason(String title, DateTime publishedAt) {
    final match = _yearRx.firstMatch(title);
    if (match != null) {
      final parsed = int.tryParse(match.group(1) ?? '');
      if (parsed != null && parsed >= 2000 && parsed <= 2035) {
        return parsed;
      }
    }
    return publishedAt.year >= 2000 ? publishedAt.year : DateTime.now().year;
  }

  static String _extractGrandPrixName(String title) {
    for (final gp in _knownGrandPrixNames) {
      if (title.contains(gp)) return gp;
      final short = gp.replaceAll('大奖赛', '');
      if (short.length >= 2 && title.contains(short)) {
        return gp;
      }
    }
    return '';
  }

  static F1SessionType _classifySession(String title, int durationSeconds) {
    final lower = title.toLowerCase();
    if (title.contains('集锦') ||
        title.contains('集錦') ||
        lower.contains('highlight') ||
        (durationSeconds > 0 && durationSeconds < 1200)) {
      return F1SessionType.highlights;
    }
    if (title.contains('冲刺') ||
        title.contains('衝刺') ||
        lower.contains('sprint')) {
      return F1SessionType.sprint;
    }
    if (title.contains('排位') || lower.contains('qualifying')) {
      return F1SessionType.qualifying;
    }
    if (title.contains('练习') ||
        title.contains('練習') ||
        title.contains('一练') ||
        title.contains('二练') ||
        title.contains('三练') ||
        lower.contains('practice')) {
      return F1SessionType.practice;
    }
    if (title.contains('正赛') ||
        title.contains('正賽') ||
        title.contains('主赛事') ||
        title.contains('主賽事') ||
        title.contains('决赛') ||
        title.contains('決賽') ||
        lower.contains('race')) {
      return F1SessionType.race;
    }
    return F1SessionType.other;
  }

  static String _formatDisplayTitle(String cleanTitle, int season) {
    var display = cleanTitle.replaceFirst(RegExp(r'^\[F1\]\s*'), '').trim();
    if (season >= 2020 && !display.contains('$season')) {
      display = '$season $display';
    }
    return display;
  }

  static String _describeError(Object? error) {
    if (error is DioException) {
      if (error.response?.statusCode != null) {
        return 'HTTP ${error.response!.statusCode}';
      }
      return '网络连接超时或不可达';
    }
    return error?.toString() ?? '请求失败';
  }
}
