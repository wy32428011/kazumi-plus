import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/utils/async_single_flight.dart';

class _BoardState {
  List<ShortDramaItem> items = const [];
  bool hasMore = true;
  int nextOffset = 0;
  DateTime? fetchedAt;
  bool loading = false;
  bool loadingMore = false;
  String? error;
}

/// 红果官方无签名实时榜单目录服务（`fqnovel.com` 公开榜单接口）。
///
/// 仅读取红果公开实时上新与热度榜单元数据；不触发任何登录、签名伪造或受保护流绕过。
class HongguoCatalogService extends ChangeNotifier {
  HongguoCatalogService({
    ShortDramaRepository? repository,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? ShortDramaRepository.instance,
       _textFetcher = textFetcher;

  static const Duration cacheMaxAge = Duration(minutes: 10);
  static const Duration minSilentRefreshGap = Duration(seconds: 30);

  static const String _rankEndpoint =
      'https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/bookmall/cell/change/v';

  final ShortDramaRepository _repository;
  final Future<String> Function(String url)? _textFetcher;
  final Map<HongguoBoard, _BoardState> _boards = {
    for (final board in HongguoBoard.values) board: _BoardState(),
  };
  final Map<HongguoBoard, AsyncSingleFlight<void>> _flights = {
    for (final board in HongguoBoard.values) board: AsyncSingleFlight<void>(),
  };

  ShortDramaRepository get repository => _repository;

  List<ShortDramaItem> itemsFor(HongguoBoard board) => _boards[board]!.items;
  bool isLoading(HongguoBoard board) => _boards[board]!.loading;
  bool isLoadingMore(HongguoBoard board) => _boards[board]!.loadingMore;
  bool hasMore(HongguoBoard board) => _boards[board]!.hasMore;
  String? errorFor(HongguoBoard board) => _boards[board]!.error;
  DateTime? fetchedAtFor(HongguoBoard board) => _boards[board]!.fetchedAt;

  bool isStale(HongguoBoard board, {Duration maxAge = cacheMaxAge}) {
    final at = _boards[board]!.fetchedAt;
    if (at == null) return true;
    return DateTime.now().difference(at) > maxAge;
  }

  /// 从已加载的红果热搜榜提取真实热搜词（无缓存或为空时返回空列表，由页面自然回退）。
  List<String> get hotSearchKeywords {
    final items = _boards[HongguoBoard.hotSearch]!.items;
    if (items.isEmpty) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final item in items) {
      final raw = item.title.trim();
      if (raw.isEmpty) continue;
      // 含冒号副标题时取主标题作为更易命中的检索热词
      final colonIdx = raw.indexOf(RegExp(r'[:：]'));
      final kw = (colonIdx >= 2 ? raw.substring(0, colonIdx) : raw).trim();
      if (kw.isEmpty || kw.length > 14) continue;
      if (seen.add(kw.toLowerCase())) {
        out.add(kw);
        if (out.length >= 10) break;
      }
    }
    return out;
  }

  /// 应用回前台或定期巡检时的静默刷新：仅在已有内容且距上次拉取超过 [minGap] 时触发；
  /// 失败不覆盖已有内容，也不打断用户浏览。
  Future<void> refreshIfStale(
    HongguoBoard board, {
    Duration minGap = minSilentRefreshGap,
    Duration maxAge = cacheMaxAge,
  }) async {
    final state = _boards[board]!;
    if (state.loading || state.loadingMore) return;
    final lastAt = state.fetchedAt;
    if (lastAt == null) return;
    final elapsed = DateTime.now().difference(lastAt);
    if (elapsed < minGap || elapsed < maxAge) return;
    await refreshBoard(board, silent: true);
  }

  void trimMemory() {
    var trimmedAny = false;
    for (final state in _boards.values) {
      if (state.loading || state.loadingMore) continue;
      if (state.items.isNotEmpty ||
          state.fetchedAt != null ||
          !state.hasMore ||
          state.error != null) {
        trimmedAny = true;
      }
      state.items = const [];
      state.nextOffset = 0;
      state.fetchedAt = null;
      state.hasMore = true;
      state.error = null;
    }
    if (trimmedAny) {
      notifyListeners();
    }
  }

  static String buildRankUrl(HongguoBoard board, {int offset = 0}) {
    final uri = Uri.parse(_rankEndpoint).replace(
      queryParameters: {
        'aid': '8662',
        'app_name': 'novelread',
        'version_code': '72232',
        'version_name': '7.2.2.32',
        'device_platform': 'android',
        'os_version': '12',
        'cell_id': '7470092475068071998',
        'tab_type': '26',
        'client_req_type': '2',
        'client_template': '2',
        'screen_width_px': '1350',
        'selected_items': board.selectedItems,
        'sub_selected_items': board.subSelectedItems,
        'offset': '$offset',
        'session_id': '',
      },
    );
    return uri.toString();
  }

  Future<void> ensureBoardLoaded(
    HongguoBoard board, {
    bool force = false,
  }) async {
    await _repository.tryEnsureInitialized();
    final state = _boards[board]!;
    if (!force && state.items.isEmpty) {
      final cached = _repository.loadCachedBoard(board);
      if (cached.items.isNotEmpty) {
        state.items = cached.items;
        state.fetchedAt = cached.fetchedAt;
        state.nextOffset = cached.items.length;
        state.hasMore = true;
        state.error = null;
        notifyListeners();
      }
    }

    final stale =
        state.fetchedAt == null ||
        DateTime.now().difference(state.fetchedAt!) > cacheMaxAge;
    if (force || state.items.isEmpty || stale) {
      await refreshBoard(board);
    }
  }

  Future<void> refreshBoard(HongguoBoard board, {bool silent = false}) {
    return _flights[board]!.run(() async {
      final state = _boards[board]!;
      final hadItems = state.items.isNotEmpty;
      if (!silent || !hadItems) {
        state.loading = true;
        state.error = null;
        notifyListeners();
      }

      try {
        final raw = await _fetchText(buildRankUrl(board, offset: 0));
        final parsed = parseRankResponse(raw, board: board, offset: 0);
        if (parsed.items.isNotEmpty) {
          state.items = parsed.items;
          state.hasMore = parsed.hasMore;
          state.nextOffset = parsed.nextOffset;
          state.fetchedAt = DateTime.now();
          state.error = null;
          await _repository.saveCachedBoard(
            board,
            parsed.items,
            fetchedAt: state.fetchedAt,
          );
        } else if (!hadItems) {
          state.error = '红果官方榜单暂未返回剧目，请稍后重试';
        }
      } catch (e) {
        if (!silent || !hadItems) {
          state.error = '连接红果实时榜单失败：$e';
        }
        KazumiLogger().w(
          'HongguoCatalogService: 拉取 ${board.label} 失败',
          error: e,
        );
      } finally {
        state.loading = false;
        notifyListeners();
      }
    });
  }

  Future<void> loadMore(HongguoBoard board) {
    return _flights[board]!.run(() async {
      final state = _boards[board]!;
      if (state.loading || state.loadingMore || !state.hasMore) return;
      state.loadingMore = true;
      notifyListeners();

      try {
        final raw = await _fetchText(
          buildRankUrl(board, offset: state.nextOffset),
        );
        final parsed = parseRankResponse(
          raw,
          board: board,
          offset: state.nextOffset,
        );
        final existingIds = {for (final item in state.items) item.id};
        final merged = List<ShortDramaItem>.of(state.items);
        var added = 0;
        for (final item in parsed.items) {
          if (existingIds.add(item.id)) {
            merged.add(item);
            added++;
          }
        }
        state.items = merged;
        state.hasMore = parsed.hasMore && added > 0;
        state.nextOffset = parsed.nextOffset;
        state.error = null;
      } catch (e) {
        KazumiLogger().w(
          'HongguoCatalogService: 分页拉取 ${board.label} 失败',
          error: e,
        );
      } finally {
        state.loadingMore = false;
        notifyListeners();
      }
    });
  }

  /// 解析红果公开 `bookmall/cell/change/v` 榜单 JSON 响应。
  static ({List<ShortDramaItem> items, bool hasMore, int nextOffset})
  parseRankResponse(
    String rawJson, {
    required HongguoBoard board,
    required int offset,
  }) {
    if (rawJson.trim().isEmpty) {
      return (items: const [], hasMore: false, nextOffset: offset);
    }
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      return (items: const [], hasMore: false, nextOffset: offset);
    }
    if (decoded['code'] != 0) {
      throw FormatException('红果榜单接口返回异常状态：${decoded['code']}');
    }
    final data = decoded['data'] as Map? ?? const {};
    final cellView = data['cell_view'] as Map? ?? const {};
    final cellData = cellView['cell_data'] as List? ?? const [];

    final hasMore =
        (data['has_more'] as bool? ?? false) ||
        (cellView['has_more'] as bool? ?? false);
    final rawNextOffset = (data['next_offset'] as num?)?.toInt();

    final rows = <ShortDramaItem>[];
    final isComic =
        board == HongguoBoard.comicHot || board == HongguoBoard.comicNew;

    for (final cell in cellData) {
      if (cell is! Map) continue;
      final videos = cell['video_data'] as List? ?? const [];
      for (final raw in videos) {
        if (raw is! Map) continue;
        final sid = raw['series_id']?.toString().trim() ?? '';
        if (sid.isEmpty) continue;
        final title =
            (raw['title'] as String? ?? raw['series_name'] as String? ?? '')
                .trim();
        if (title.isEmpty) continue;

        var rankNum = offset + rows.length + 1;
        final recInfo = raw['recommend_info'];
        if (recInfo is String && recInfo.isNotEmpty) {
          try {
            final ri = jsonDecode(recInfo);
            if (ri is Map && ri['rank'] is num) {
              rankNum = offset + (ri['rank'] as num).toInt();
            }
          } catch (_) {}
        }

        final tags = <String>[];
        if (isComic) tags.add('漫剧');
        final tagInfo = raw['tag_info'];
        if (tagInfo is Map && tagInfo['text'] is String) {
          final t = (tagInfo['text'] as String).trim();
          if (t.isNotEmpty && !tags.contains(t)) tags.add(t);
        }
        final catSchema = raw['category_schema'];
        if (catSchema is String && catSchema.isNotEmpty) {
          try {
            final cats = jsonDecode(catSchema);
            if (cats is List) {
              for (final c in cats) {
                if (c is Map && c['name'] is String) {
                  final cn = (c['name'] as String).trim();
                  if (cn.isNotEmpty && !tags.contains(cn)) tags.add(cn);
                }
              }
            }
          } catch (_) {}
        }
        final subTitle = (raw['sub_title'] as String? ?? '').trim();
        if (tags.isEmpty && subTitle.isNotEmpty) {
          for (final seg in subTitle.split('·')) {
            final s = seg.trim();
            if (s.isNotEmpty && !tags.contains(s)) tags.add(s);
          }
        }

        final recText =
            (raw['rec_text'] as String? ??
                    (raw['rec_text_item'] as Map?)?['RecommendText']
                        as String? ??
                    '')
                .trim();

        rows.add(
          ShortDramaItem(
            id: 'hg:$sid',
            title: title,
            coverUrl: (raw['cover'] as String? ?? '').trim(),
            intro: (raw['video_desc'] as String? ?? '').trim(),
            tags: tags,
            episodeCount: (raw['episode_cnt'] as num?)?.toInt(),
            heatText: recText,
            rank: rankNum,
            originLabel: '红果 · ${board.label}',
          ),
        );
      }
    }

    final nextOffset =
        rawNextOffset ?? (hasMore ? offset + rows.length : offset);
    return (items: rows, hasMore: hasMore, nextOffset: nextOffset);
  }

  Future<String> _fetchText(String url) async {
    if (_textFetcher != null) return _textFetcher(url);
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    try {
      final resp = await dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36',
            'Referer': 'https://hongguoduanju.com/',
          },
        ),
      );
      return resp.data ?? '';
    } finally {
      dio.close();
    }
  }
}
