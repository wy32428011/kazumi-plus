import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/sports_live/sports_live_catalog.dart';
import 'package:kazumi/services/sports_live/sports_live_repository.dart';
import 'package:kazumi/utils/async_single_flight.dart';

class _EspnLeagueDef {
  const _EspnLeagueDef({
    required this.slug,
    required this.leagueNameZh,
    required this.sport,
  });

  final String slug;
  final String leagueNameZh;
  final SportCategory sport;
}

/// 全球体育实时赛程与比分聚合服务（ESPN 公开 Scoreboard API + 央视体育节目单）。
class SportsLiveScheduleService extends ChangeNotifier {
  SportsLiveScheduleService({
    SportsLiveRepository? repository,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? SportsLiveRepository.instance,
       _textFetcher = textFetcher;

  static const Duration cacheMaxAge = Duration(minutes: 5);

  static const List<_EspnLeagueDef> _espnLeagues = [
    _EspnLeagueDef(
      slug: 'basketball/nba',
      leagueNameZh: 'NBA 常规赛',
      sport: SportCategory.basketball,
    ),
    _EspnLeagueDef(
      slug: 'soccer/eng.1',
      leagueNameZh: '英超',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'soccer/uefa.champions',
      leagueNameZh: '欧冠',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'soccer/esp.1',
      leagueNameZh: '西甲',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'soccer/ita.1',
      leagueNameZh: '意甲',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'soccer/ger.1',
      leagueNameZh: '德甲',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'soccer/fra.1',
      leagueNameZh: '法甲',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'soccer/chn.1',
      leagueNameZh: '中超',
      sport: SportCategory.football,
    ),
    _EspnLeagueDef(
      slug: 'tennis/atp',
      leagueNameZh: 'ATP 网球',
      sport: SportCategory.tennis,
    ),
    _EspnLeagueDef(
      slug: 'tennis/wta',
      leagueNameZh: 'WTA 网球',
      sport: SportCategory.tennis,
    ),
    _EspnLeagueDef(
      slug: 'mma/ufc',
      leagueNameZh: 'UFC 格斗',
      sport: SportCategory.combat,
    ),
    _EspnLeagueDef(
      slug: 'racing/f1',
      leagueNameZh: 'F1 赛车',
      sport: SportCategory.motorsport,
    ),
    _EspnLeagueDef(
      slug: 'hockey/nhl',
      leagueNameZh: 'NHL 冰球',
      sport: SportCategory.otherSports,
    ),
    _EspnLeagueDef(
      slug: 'football/nfl',
      leagueNameZh: 'NFL 橄榄球',
      sport: SportCategory.otherSports,
    ),
    _EspnLeagueDef(
      slug: 'baseball/mlb',
      leagueNameZh: 'MLB 棒球',
      sport: SportCategory.otherSports,
    ),
  ];

  static const List<({String code, String channelId, String channelName})>
  _cntvChannels = [
    (code: 'cctv5', channelId: 'sl-cctv5', channelName: 'CCTV-5 体育'),
    (
      code: 'cctv5plus',
      channelId: 'sl-cctv5p',
      channelName: 'CCTV-5+ 体育赛事',
    ),
    (code: 'cctvfyzq', channelId: 'sl-fyzq', channelName: 'CCTV 风云足球'),
  ];

  final SportsLiveRepository _repository;
  final Future<String> Function(String url)? _textFetcher;
  final AsyncSingleFlight<void> _flight = AsyncSingleFlight<void>();

  List<SportsMatchItem> _matches = const [];
  DateTime? _lastFetchedAt;
  bool _loading = false;
  bool _cacheLoaded = false;
  String? _lastError;

  List<SportsMatchItem> get matches => _matches;
  DateTime? get lastFetchedAt => _lastFetchedAt;
  bool get loading => _loading;
  String? get lastError => _lastError;

  void loadFromCache() {
    final cached = _repository.loadCachedSchedule();
    _matches = sortMatches(cached.items);
    _lastFetchedAt = cached.fetchedAt;
    _cacheLoaded = true;
    notifyListeners();
  }

  bool get needsRefresh {
    if (_matches.isEmpty) return true;
    final fetched = _lastFetchedAt;
    if (fetched == null) return true;
    return DateTime.now().difference(fetched) > cacheMaxAge;
  }

  Future<void> ensureLoaded({bool force = false}) async {
    await _repository.tryEnsureInitialized();
    if (!_cacheLoaded) {
      loadFromCache();
    }
    if (force || needsRefresh) {
      await refreshAll();
    }
  }

  void trimMemory() {
    if (_loading || (_matches.isEmpty && !_cacheLoaded)) return;
    _matches = const [];
    _cacheLoaded = false;
    notifyListeners();
  }

  Future<void> refreshAll({DateTime? now}) {
    return _flight.run(() async {
      await _repository.tryEnsureInitialized();
      _loading = true;
      _lastError = null;
      notifyListeners();

      final current = now ?? DateTime.now();
      final dateKey =
          '${current.year}${current.month.toString().padLeft(2, '0')}${current.day.toString().padLeft(2, '0')}';

      final collected = <SportsMatchItem>[];
      var successCount = 0;
      Object? lastErr;

      try {
        // 并发抓取央视体育节目单（3 路）+ ESPN 各大联赛（分组并发 5 路）
        await Future.wait([
          for (final ch in _cntvChannels)
            () async {
              try {
                final url =
                    'https://api.cntv.cn/epg/getEpgInfoByChannelNew?c=${ch.code}&serviceId=tvcctv&d=$dateKey&t=json';
                final raw = await _fetchText(url);
                final parsed = parseCntvScheduleJson(
                  raw,
                  channelCode: ch.code,
                  channelId: ch.channelId,
                  channelName: ch.channelName,
                  now: current,
                );
                collected.addAll(parsed);
                successCount++;
              } catch (e) {
                lastErr = e;
              }
            }(),
        ]);

        const batchSize = 5;
        for (var i = 0; i < _espnLeagues.length; i += batchSize) {
          final batch = _espnLeagues.skip(i).take(batchSize);
          await Future.wait([
            for (final league in batch)
              () async {
                try {
                  final url =
                      'https://site.api.espn.com/apis/site/v2/sports/${league.slug}/scoreboard';
                  final raw = await _fetchText(url);
                  final parsed = parseEspnScoreboardJson(
                    raw,
                    leagueSlug: league.slug,
                    leagueNameZh: league.leagueNameZh,
                    sport: league.sport,
                  );
                  collected.addAll(parsed);
                  successCount++;
                } catch (e) {
                  lastErr = e;
                }
              }(),
          ]);
        }

        if (collected.isNotEmpty || successCount > 0) {
          final sorted = sortMatches(collected);
          _matches = sorted;
          _lastFetchedAt = current;
          await _repository.saveCachedSchedule(sorted, fetchedAt: current);
        } else if (lastErr != null) {
          _lastError = '赛程加载失败：$lastErr';
        }
      } catch (e) {
        _lastError = '赛程加载失败：$e';
        KazumiLogger().w('SportsLiveScheduleService: 拉取赛程失败', error: e);
      } finally {
        _loading = false;
        _cacheLoaded = true;
        notifyListeners();
      }
    });
  }

  List<SportsMatchItem> filterMatches({
    SportCategory category = SportCategory.all,
    SportsMatchStatus? status,
    String query = '',
  }) {
    final q = query.trim().toLowerCase();
    return [
      for (final m in _matches)
        if ((category == SportCategory.all || m.sport == category) &&
            (status == null || m.status == status) &&
            (q.isEmpty ||
                m.homeTeam.toLowerCase().contains(q) ||
                m.awayTeam.toLowerCase().contains(q) ||
                m.leagueName.toLowerCase().contains(q) ||
                m.sport.label.toLowerCase().contains(q)))
          m,
    ];
  }

  static List<SportsMatchItem> sortMatches(List<SportsMatchItem> items) {
    final seen = <String>{};
    final deduped = <SportsMatchItem>[];
    for (final item in items) {
      if (item.id.isNotEmpty && seen.add(item.id)) {
        deduped.add(item);
      }
    }
    deduped.sort((a, b) {
      final statusCmp = a.status.index.compareTo(b.status.index);
      if (statusCmp != 0) return statusCmp;

      // 同为直播中，中文重点赛事与焦点联赛靠前。
      if (a.status == SportsMatchStatus.live) {
        final aCntv = a.sourceTag == 'cntv' ? 0 : 1;
        final bCntv = b.sourceTag == 'cntv' ? 0 : 1;
        if (aCntv != bCntv) return aCntv.compareTo(bCntv);
      }

      final ta = a.startTime?.millisecondsSinceEpoch ?? 0;
      final tb = b.startTime?.millisecondsSinceEpoch ?? 0;
      if (a.status == SportsMatchStatus.finished) {
        return tb.compareTo(ta);
      }
      if (ta != tb && ta > 0 && tb > 0) return ta.compareTo(tb);
      return a.leagueName.compareTo(b.leagueName);
    });
    return deduped;
  }

  /// 解析 ESPN Scoreboard JSON。
  static List<SportsMatchItem> parseEspnScoreboardJson(
    String rawJson, {
    required String leagueSlug,
    required String leagueNameZh,
    required SportCategory sport,
  }) {
    if (rawJson.trim().isEmpty) return const [];
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return const [];
    final events = decoded['events'];
    if (events is! List) return const [];

    final items = <SportsMatchItem>[];
    for (final rawEvent in events) {
      if (rawEvent is! Map) continue;
      final eventId = rawEvent['id']?.toString() ?? '';
      if (eventId.isEmpty) continue;
      final startTime = DateTime.tryParse(
        rawEvent['date'] as String? ?? '',
      )?.toLocal();

      final competitions = rawEvent['competitions'];
      final comp = (competitions is List && competitions.isNotEmpty)
          ? competitions.first
          : null;
      if (comp is! Map) continue;

      final statusMap =
          (comp['status'] is Map ? comp['status'] : rawEvent['status'])
              as Map? ??
          const {};
      final statusType = statusMap['type'] as Map? ?? const {};
      final state = (statusType['state'] as String? ?? '').toLowerCase();
      final status = switch (state) {
        'in' => SportsMatchStatus.live,
        'post' => SportsMatchStatus.finished,
        _ => SportsMatchStatus.upcoming,
      };
      final detail =
          (statusType['shortDetail'] as String? ??
                  statusType['description'] as String? ??
                  '')
              .trim();

      final competitors = comp['competitors'];
      if (competitors is! List || competitors.isEmpty) {
        final name = (rawEvent['shortName'] as String? ??
                rawEvent['name'] as String? ??
                '')
            .trim();
        if (name.isEmpty) continue;
        items.add(
          SportsMatchItem(
            id: 'espn:$leagueSlug:$eventId',
            sport: sport,
            leagueId: leagueSlug,
            leagueName: leagueNameZh,
            homeTeam: name,
            awayTeam: '',
            status: status,
            statusDetail: detail,
            startTime: startTime,
          ),
        );
        continue;
      }

      Map? homeMap;
      Map? awayMap;
      for (final rawComp in competitors) {
        if (rawComp is! Map) continue;
        final ha = (rawComp['homeAway'] as String? ?? '').toLowerCase();
        if (ha == 'home') {
          homeMap = rawComp;
        } else if (ha == 'away') {
          awayMap = rawComp;
        }
      }
      homeMap ??= competitors.first as Map?;
      awayMap ??= competitors.length > 1 ? competitors[1] as Map? : null;

      String teamName(Map? c) {
        if (c == null) return '';
        final team = c['team'] as Map?;
        final athlete = c['athlete'] as Map?;
        return (team?['shortDisplayName'] as String? ??
                team?['displayName'] as String? ??
                team?['name'] as String? ??
                athlete?['displayName'] as String? ??
                '')
            .trim();
      }

      String teamLogo(Map? c) {
        if (c == null) return '';
        final team = c['team'] as Map?;
        return (team?['logo'] as String? ?? '').trim();
      }

      final homeName = teamName(homeMap);
      final awayName = teamName(awayMap);
      if (homeName.isEmpty) continue;

      items.add(
        SportsMatchItem(
          id: 'espn:$leagueSlug:$eventId',
          sport: sport,
          leagueId: leagueSlug,
          leagueName: leagueNameZh,
          homeTeam: homeName,
          awayTeam: awayName,
          homeScore: (homeMap?['score']?.toString() ?? '').trim(),
          awayScore: (awayMap?['score']?.toString() ?? '').trim(),
          status: status,
          statusDetail: detail,
          startTime: startTime,
          homeLogo: teamLogo(homeMap),
          awayLogo: teamLogo(awayMap),
        ),
      );
    }
    return items;
  }

  /// 解析央视体育 CNTV 节目单接口，提取体育直播/赛事节目。
  static List<SportsMatchItem> parseCntvScheduleJson(
    String rawJson, {
    required String channelCode,
    required String channelId,
    required String channelName,
    DateTime? now,
  }) {
    if (rawJson.trim().isEmpty) return const [];
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) return const [];
    final data = decoded['data'];
    if (data is! Map) return const [];
    final chData = data[channelCode];
    if (chData is! Map) return const [];
    final list = chData['list'];
    if (list is! List) return const [];

    final current = now ?? DateTime.now();
    final nowSec = current.millisecondsSinceEpoch ~/ 1000;
    final items = <SportsMatchItem>[];

    for (final rawProg in list) {
      if (rawProg is! Map) continue;
      final title = (rawProg['t'] as String? ?? '').trim();
      if (title.isEmpty) continue;
      // 仅保留与具体赛事转播相关的节目，过滤《体坛快讯》《健身动起来》等非比赛栏目。
      final looksLikeMatch =
          title.contains('—') ||
          title.contains('-') ||
          title.contains('联赛') ||
          title.contains('锦标赛') ||
          title.contains('世界杯') ||
          title.contains('大师赛') ||
          title.contains('公开赛') ||
          title.contains('大奖赛') ||
          title.contains('赛场') ||
          title.contains('直播') ||
          title.contains('NBA') ||
          title.contains('CBA') ||
          title.contains('英超') ||
          title.contains('欧冠') ||
          title.contains('德甲') ||
          title.contains('意甲') ||
          title.contains('西甲');
      if (!looksLikeMatch) continue;

      final st = (rawProg['st'] as num?)?.toInt() ?? 0;
      final et = (rawProg['et'] as num?)?.toInt() ?? 0;
      if (st <= 0 || et <= 0) continue;

      final SportsMatchStatus status;
      if (nowSec >= st && nowSec < et) {
        status = SportsMatchStatus.live;
      } else if (nowSec < st) {
        status = SportsMatchStatus.upcoming;
      } else {
        // 央视已播出的普通回放不再挤占实时赛程列表
        continue;
      }

      final startDt = DateTime.fromMillisecondsSinceEpoch(st * 1000).toLocal();
      final showTime = (rawProg['showTime'] as String? ?? '').trim();
      final sport = SportsLiveCatalog.classifySportTag(
        channelCode == 'cctvfyzq' ? '足球 $title' : title,
      );

      items.add(
        SportsMatchItem(
          id: 'cntv:$channelCode:$st',
          sport: sport,
          leagueId: channelCode,
          leagueName: channelName,
          homeTeam: title,
          awayTeam: '',
          status: status,
          statusDetail: status == SportsMatchStatus.live
              ? '正在直播 · $channelName'
              : '$showTime · $channelName',
          startTime: startDt,
          broadcasterHint: channelId,
          sourceTag: 'cntv',
        ),
      );
    }
    return items;
  }

  Future<String> _fetchText(String url) async {
    if (_textFetcher != null) {
      return _textFetcher(url);
    }
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    try {
      final resp = await dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'User-Agent': 'Mozilla/5.0'},
        ),
      );
      return resp.data ?? '';
    } finally {
      dio.close();
    }
  }
}
