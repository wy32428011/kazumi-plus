import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/utils/async_single_flight.dart';

/// 异步 XMLTV 节目单拉取与按日缓存服务；拉取失败时静默降级，不阻塞看台。
class LiveEpgService extends ChangeNotifier {
  LiveEpgService({
    LiveRepository? repository,
    Future<String> Function(String url)? textFetcher,
  }) : _repository = repository ?? LiveRepository.instance,
       _textFetcher = textFetcher;

  static const List<String> defaultEpgUrls = [
    'https://epg.112114.xyz/pp.xml',
    'https://peterhchina.github.io/iptv/EPG.xml',
    'http://epg.51zmt.top:8000/e.xml',
  ];

  final LiveRepository _repository;
  final Future<String> Function(String url)? _textFetcher;
  final AsyncSingleFlight<void> _loadFlight = AsyncSingleFlight<void>();

  String _loadedDateKey = '';
  bool _loading = false;
  String? _lastError;
  Map<String, List<LiveEpgProgram>> _programsByKey = const {};

  bool get loading => _loading;
  String? get lastError => _lastError;
  String get loadedDateKey => _loadedDateKey;
  int get indexedChannelCount => _programsByKey.length;

  /// 释放内存中的当日全量 EPG 节目树；磁盘缓存保留，按需快速重装。
  void trimMemory() {
    if (_loading || _programsByKey.isEmpty) return;
    _programsByKey = const {};
    _loadedDateKey = '';
    notifyListeners();
  }

  static String dateKeyFor(DateTime time) {
    final y = time.year.toString().padLeft(4, '0');
    final m = time.month.toString().padLeft(2, '0');
    final d = time.day.toString().padLeft(2, '0');
    return '$y$m$d';
  }

  /// 供外部或测试直接解析 XMLTV 内容。
  static Map<String, List<LiveEpgProgram>> parseXmltvForDate(
    String xml,
    DateTime date,
  ) => _parseXmltvIsolate((xml: xml, dateKey: dateKeyFor(date)));

  Future<void> ensureLoaded({
    bool force = false,
    List<String> extraUrls = const [],
    DateTime? now,
  }) async {
    await _repository.tryEnsureInitialized();
    if (!_repository.epgEnabled) {
      return;
    }
    final current = now ?? DateTime.now();
    final todayKey = dateKeyFor(current);
    if (!force && _loadedDateKey == todayKey && _programsByKey.isNotEmpty) {
      return;
    }

    if (!force) {
      final cachedJson = _repository.cachedEpgJson(todayKey);
      if (cachedJson != null && cachedJson.isNotEmpty) {
        try {
          final decoded = jsonDecode(cachedJson) as Map<String, dynamic>;
          final restored = <String, List<LiveEpgProgram>>{};
          decoded.forEach((k, v) {
            if (v is List) {
              restored[k] = [
                for (final item in v)
                  if (item is Map)
                    LiveEpgProgram.fromJson(Map<String, dynamic>.from(item)),
              ];
            }
          });
          if (restored.isNotEmpty) {
            _programsByKey = restored;
            _loadedDateKey = todayKey;
            _lastError = null;
            notifyListeners();
            return;
          }
        } catch (_) {}
      }
    }

    await _loadFlight.run(() async {
      if (!force && _loadedDateKey == todayKey && _programsByKey.isNotEmpty) {
        return;
      }
      _loading = true;
      _lastError = null;
      notifyListeners();
      try {
        final candidates = <String>[
          if (_repository.customEpgUrl.isNotEmpty) _repository.customEpgUrl,
          ...extraUrls,
          ...defaultEpgUrls,
        ].where((u) => u.trim().isNotEmpty).toSet().toList(growable: false);

        for (final url in candidates) {
          try {
            final xml = await _fetchXml(url);
            if (xml.trim().isEmpty || !xml.contains('<programme')) {
              continue;
            }
            final parsed = await compute(_parseXmltvIsolate, (
              xml: xml,
              dateKey: todayKey,
            ));
            if (parsed.isEmpty) {
              continue;
            }
            _programsByKey = parsed;
            _loadedDateKey = todayKey;
            _lastError = null;

            final serialized = jsonEncode({
              for (final entry in parsed.entries)
                entry.key: [for (final p in entry.value) p.toJson()],
            });
            await _repository.saveEpgCache(todayKey, serialized);
            return;
          } catch (error) {
            _lastError = error.toString();
          }
        }
      } catch (error) {
        _lastError = error.toString();
        KazumiLogger().w('LiveEpgService: EPG 拉取失败（已静默降级）', error: error);
      } finally {
        _loading = false;
        notifyListeners();
      }
    });
  }

  Future<String> _fetchXml(String url) async {
    if (_textFetcher != null) {
      return _textFetcher(url);
    }
    final dio = DioFactory.createForConfig(
      NetworkConfig.fromSettings(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 18),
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

  List<LiveEpgProgram>? _programsFor(LiveChannel channel) {
    if (_programsByKey.isEmpty) return null;
    final candidates = <String>[
      _normalizeKey(channel.epgId),
      _normalizeKey(channel.name),
      _normalizeKey(channel.id),
      if (channel.epgId.toUpperCase().startsWith('CCTV'))
        _normalizeKey(channel.epgId.replaceAll('-', '')),
    ];
    for (final key in candidates) {
      if (key.isEmpty) continue;
      final list = _programsByKey[key];
      if (list != null && list.isNotEmpty) return list;
    }
    return null;
  }

  LiveEpgProgram? currentProgram(LiveChannel channel, {DateTime? now}) {
    if (!_repository.epgEnabled) return null;
    final list = _programsFor(channel);
    if (list == null) return null;
    final current = now ?? DateTime.now();
    for (final item in list) {
      if (item.isCurrentAt(current)) return item;
    }
    return null;
  }

  LiveEpgProgram? nextProgram(LiveChannel channel, {DateTime? now}) {
    if (!_repository.epgEnabled) return null;
    final list = _programsFor(channel);
    if (list == null) return null;
    final current = now ?? DateTime.now();
    for (final item in list) {
      if (item.start.isAfter(current)) return item;
    }
    return null;
  }

  static String _normalizeKey(String raw) => raw
      .toUpperCase()
      .replaceAll(RegExp(r'[\s\-_·]+'), '')
      .replaceAll(RegExp(r'(高清|超清|HD|4K|8K)$'), '');
}

final RegExp _channelTagRx = RegExp(
  r'<channel\b[^>]*\bid="([^"]+)"[^>]*>(.*?)</channel>',
  dotAll: true,
);
final RegExp _displayNameRx = RegExp(r'<display-name\b[^>]*>([^<]+)</display-name>');
final RegExp _programmeRx = RegExp(
  r'<programme\b([^>]*)>(.*?)</programme>',
  dotAll: true,
);
final RegExp _startAttrRx = RegExp(r'start="([^"]+)"');
final RegExp _stopAttrRx = RegExp(r'stop="([^"]+)"');
final RegExp _chAttrRx = RegExp(r'channel="([^"]+)"');
final RegExp _titleTagRx = RegExp(r'<title\b[^>]*>(.*?)</title>', dotAll: true);
final RegExp _xmltvDateRx = RegExp(
  r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?(?:\s*([+-]\d{4}))?',
);

Map<String, List<LiveEpgProgram>> _parseXmltvIsolate(
  ({String xml, String dateKey}) args,
) {
  final xml = args.xml;
  final dateKey = args.dateKey;
  final aliasesByChannelId = <String, Set<String>>{};

  for (final match in _channelTagRx.allMatches(xml)) {
    final id = match.group(1)?.trim() ?? '';
    final inner = match.group(2) ?? '';
    if (id.isEmpty) continue;
    final keys = aliasesByChannelId.putIfAbsent(id, () => <String>{});
    keys.add(LiveEpgService._normalizeKey(id));
    for (final dn in _displayNameRx.allMatches(inner)) {
      final label = _decodeXmlEntities(dn.group(1)?.trim() ?? '');
      if (label.isNotEmpty) {
        keys.add(LiveEpgService._normalizeKey(label));
      }
    }
  }

  final programsByKey = <String, List<LiveEpgProgram>>{};
  for (final match in _programmeRx.allMatches(xml)) {
    final attrs = match.group(1) ?? '';
    final body = match.group(2) ?? '';
    final startRaw = _startAttrRx.firstMatch(attrs)?.group(1);
    final stopRaw = _stopAttrRx.firstMatch(attrs)?.group(1);
    final channelId = _chAttrRx.firstMatch(attrs)?.group(1)?.trim();
    if (startRaw == null || stopRaw == null || channelId == null) continue;

    final start = _parseXmltvDateTime(startRaw);
    final end = _parseXmltvDateTime(stopRaw);
    if (start == null || end == null || !end.isAfter(start)) continue;

    final startDay = LiveEpgService.dateKeyFor(start);
    final endDay = LiveEpgService.dateKeyFor(end);
    if (startDay != dateKey && endDay != dateKey) continue;

    final titleRaw = _titleTagRx.firstMatch(body)?.group(1)?.trim() ?? '';
    final title = _decodeXmlEntities(titleRaw).trim();
    if (title.isEmpty) continue;

    final keys = aliasesByChannelId[channelId] ??
        <String>{LiveEpgService._normalizeKey(channelId)};
    for (final key in keys) {
      if (key.isEmpty) continue;
      programsByKey
          .putIfAbsent(key, () => [])
          .add(
            LiveEpgProgram(
              channelKey: key,
              title: title,
              start: start,
              end: end,
            ),
          );
    }
  }

  for (final list in programsByKey.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  return programsByKey;
}

DateTime? _parseXmltvDateTime(String raw) {
  final m = _xmltvDateRx.firstMatch(raw.trim());
  if (m == null) return null;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  final h = int.parse(m.group(4)!);
  final mi = int.parse(m.group(5)!);
  final s = m.group(6) != null ? int.parse(m.group(6)!) : 0;
  final tz = m.group(7);
  if (tz == null) {
    return DateTime(y, mo, d, h, mi, s);
  }
  final sign = tz.startsWith('-') ? -1 : 1;
  final tzHours = int.parse(tz.substring(1, 3));
  final tzMins = int.parse(tz.substring(3, 5));
  final offset = Duration(hours: sign * tzHours, minutes: sign * tzMins);
  final utc = DateTime.utc(y, mo, d, h, mi, s).subtract(offset);
  return utc.toLocal();
}

String _decodeXmlEntities(String input) => input
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAllMapped(RegExp(r'<!\[CDATA\[(.*?)\]\]>', dotAll: true), (m) => m.group(1) ?? '');
