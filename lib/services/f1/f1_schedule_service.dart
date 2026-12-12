import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/utils/async_single_flight.dart';

/// 官方 F1 赛季赛历服务（基于公开免费的 Jolpica Ergast F1 JSON API，带本地缓存与中文译名）。
class F1ScheduleService extends ChangeNotifier {
  F1ScheduleService({
    F1Repository? repository,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? F1Repository.instance,
       _textFetcher = textFetcher;

  static const Map<String, String> _gpZhNames = {
    'Australian Grand Prix': '澳大利亚大奖赛',
    'Chinese Grand Prix': '中国大奖赛',
    'Japanese Grand Prix': '日本大奖赛',
    'Bahrain Grand Prix': '巴林大奖赛',
    'Saudi Arabian Grand Prix': '沙特阿拉伯大奖赛',
    'Miami Grand Prix': '迈阿密大奖赛',
    'Emilia Romagna Grand Prix': '艾米利亚-罗马涅大奖赛',
    'Monaco Grand Prix': '摩纳哥大奖赛',
    'Spanish Grand Prix': '西班牙大奖赛',
    'Madrid Grand Prix': '马德里大奖赛',
    'Canadian Grand Prix': '加拿大大奖赛',
    'Austrian Grand Prix': '奥地利大奖赛',
    'British Grand Prix': '英国大奖赛',
    'Belgian Grand Prix': '比利时大奖赛',
    'Hungarian Grand Prix': '匈牙利大奖赛',
    'Dutch Grand Prix': '荷兰大奖赛',
    'Italian Grand Prix': '意大利大奖赛',
    'Azerbaijan Grand Prix': '阿塞拜疆大奖赛',
    'Singapore Grand Prix': '新加坡大奖赛',
    'United States Grand Prix': '美国大奖赛',
    'Mexico City Grand Prix': '墨西哥城大奖赛',
    'Mexican Grand Prix': '墨西哥大奖赛',
    'São Paulo Grand Prix': '圣保罗（巴西）大奖赛',
    'Sao Paulo Grand Prix': '圣保罗（巴西）大奖赛',
    'Brazilian Grand Prix': '巴西大奖赛',
    'Las Vegas Grand Prix': '拉斯维加斯大奖赛',
    'Qatar Grand Prix': '卡塔尔大奖赛',
    'Abu Dhabi Grand Prix': '阿布扎比大奖赛',
  };

  final F1Repository _repository;
  final Future<String> Function(String url)? _textFetcher;

  final Map<int, List<F1RaceWeekend>> _bySeason = {};
  final Set<int> _loadingSeasons = {};
  final Map<int, AsyncSingleFlight<void>> _seasonFlights = {};
  String? _lastError;

  List<F1RaceWeekend> racesForSeason(int season) =>
      _bySeason[season] ?? const [];

  bool isLoadingSeason(int season) => _loadingSeasons.contains(season);
  String? get lastError => _lastError;

  void trimMemory() {
    if (_loadingSeasons.isNotEmpty || _bySeason.isEmpty) return;
    _bySeason.clear();
    notifyListeners();
  }

  /// 获取当前或最近一场焦点分站（优先正在进行的比赛周末 -> 下一场待开赛 -> 本赛季收官站）。
  F1RaceWeekend? featuredWeekend(int season, {DateTime? now}) {
    final races = racesForSeason(season);
    if (races.isEmpty) return null;
    final ts = now ?? DateTime.now();
    for (final race in races) {
      if (race.isLiveWeekend(ts)) return race;
    }
    for (final race in races) {
      if (!race.isCompleted(ts)) return race;
    }
    return races.last;
  }

  Future<void> ensureSeasonLoaded(int season, {bool force = false}) async {
    await _repository.tryEnsureInitialized();
    if (!force && _bySeason[season]?.isNotEmpty == true) return;

    final flight = _seasonFlights.putIfAbsent(
      season,
      AsyncSingleFlight<void>.new,
    );
    await flight.run(() async {
      if (!force && _bySeason[season]?.isNotEmpty == true) return;

      // 先命中本机缓存，做到零等待首屏展示。
      if (!force) {
        final cached = _repository.cachedScheduleJson(season);
        if (cached != null && cached.isNotEmpty) {
          final parsed = parseJolpicaSchedule(cached);
          if (parsed.isNotEmpty) {
            _bySeason[season] = parsed;
            notifyListeners();
            return;
          }
        }
      }

      _loadingSeasons.add(season);
      _lastError = null;
      notifyListeners();

      try {
        final url = 'https://api.jolpi.ca/ergast/f1/$season.json';
        final raw = await _fetchText(url);
        final parsed = parseJolpicaSchedule(raw);
        if (parsed.isNotEmpty) {
          _bySeason[season] = parsed;
          await _repository.saveScheduleCache(season, raw);
        }
      } catch (err) {
        _lastError = '加载 $season 赛季赛历失败';
        KazumiLogger().w('F1ScheduleService: 拉取 $season 赛历失败', error: err);
      } finally {
        _loadingSeasons.remove(season);
        notifyListeners();
      }
    });
  }

  /// 解析 Jolpica Ergast F1 JSON 响应。
  static List<F1RaceWeekend> parseJolpicaSchedule(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return const [];
      final mrData = decoded['MRData'];
      if (mrData is! Map) return const [];
      final table = mrData['RaceTable'];
      if (table is! Map) return const [];
      final races = table['Races'];
      if (races is! List) return const [];

      final result = <F1RaceWeekend>[];
      for (final raw in races) {
        if (raw is! Map) continue;
        final season = int.tryParse(raw['season']?.toString() ?? '') ?? 0;
        final round = int.tryParse(raw['round']?.toString() ?? '') ?? 0;
        final raceNameEn = (raw['raceName'] as String? ?? '').trim();
        final raceStart = _parseUtc(
          raw['date'] as String?,
          raw['time'] as String?,
        );
        if (season <= 0 || round <= 0 || raceStart == null) continue;

        final circuit = raw['Circuit'] is Map
            ? raw['Circuit'] as Map
            : const <String, dynamic>{};
        final location = circuit['Location'] is Map
            ? circuit['Location'] as Map
            : const <String, dynamic>{};

        final sessions = <F1SessionSlot>[];
        void addSlot(String key, String label) {
          final obj = raw[key];
          if (obj is! Map) return;
          final dt = _parseUtc(obj['date'] as String?, obj['time'] as String?);
          if (dt != null) {
            sessions.add(F1SessionSlot(label: label, startUtc: dt));
          }
        }

        addSlot('FirstPractice', '一练 FP1');
        addSlot('SecondPractice', '二练 FP2');
        addSlot('ThirdPractice', '三练 FP3');
        addSlot('SprintQualifying', '冲刺排位');
        addSlot('Sprint', '冲刺赛');
        addSlot('Qualifying', '排位赛');
        sessions.add(F1SessionSlot(label: '正赛', startUtc: raceStart));
        sessions.sort((a, b) => a.startUtc.compareTo(b.startUtc));

        result.add(
          F1RaceWeekend(
            season: season,
            round: round,
            raceNameEn: raceNameEn,
            raceNameZh: translateRaceName(raceNameEn),
            circuitName: (circuit['circuitName'] as String? ?? '').trim(),
            locality: (location['locality'] as String? ?? '').trim(),
            country: (location['country'] as String? ?? '').trim(),
            raceStartUtc: raceStart,
            sessions: sessions,
          ),
        );
      }
      result.sort((a, b) => a.round.compareTo(b.round));
      return result;
    } catch (_) {
      return const [];
    }
  }

  static String translateRaceName(String enName) {
    final direct = _gpZhNames[enName];
    if (direct != null) return direct;
    final lower = enName.toLowerCase();
    for (final entry in _gpZhNames.entries) {
      if (lower.contains(entry.key.toLowerCase().replaceAll(' grand prix', ''))) {
        return entry.value;
      }
    }
    return enName;
  }

  static DateTime? _parseUtc(String? date, String? time) {
    if (date == null || date.trim().isEmpty) return null;
    final cleanDate = date.trim();
    final cleanTime = (time == null || time.trim().isEmpty)
        ? '12:00:00Z'
        : time.trim();
    final iso = cleanTime.endsWith('Z')
        ? '${cleanDate}T$cleanTime'
        : '${cleanDate}T${cleanTime}Z';
    return DateTime.tryParse(iso)?.toUtc();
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
          headers: const {'User-Agent': 'KazumiPlus/F1Schedule'},
        ),
      );
      return resp.data ?? '';
    } finally {
      dio.close();
    }
  }
}
