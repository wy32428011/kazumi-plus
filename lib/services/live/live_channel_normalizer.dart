import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';

/// 规范化电视频道名、归并标准大组，并将多订阅中的同频道线路聚合去重。
class LiveChannelNormalizer {
  LiveChannelNormalizer._();

  static const String groupCctv = '央视频道';
  static const String groupSatellite = '卫视频道';
  static const String groupLocal = '地方频道';
  static const String groupDocumentary = '纪录与科教';
  static const String groupMovies = '影视与轮播';
  static const String groupOther = '其他频道';

  static const List<String> standardGroupOrder = [
    groupCctv,
    groupSatellite,
    groupLocal,
    groupDocumentary,
    groupMovies,
    groupOther,
  ];

  static const Map<String, String> _cctvOfficialNames = {
    '1': 'CCTV-1 综合',
    '2': 'CCTV-2 财经',
    '3': 'CCTV-3 综艺',
    '4': 'CCTV-4 中文国际',
    '5': 'CCTV-5 体育',
    '5+': 'CCTV-5+ 体育赛事',
    '6': 'CCTV-6 电影',
    '7': 'CCTV-7 国防军事',
    '8': 'CCTV-8 电视剧',
    '9': 'CCTV-9 纪录',
    '10': 'CCTV-10 科教',
    '11': 'CCTV-11 戏曲',
    '12': 'CCTV-12 社会与法',
    '13': 'CCTV-13 新闻',
    '14': 'CCTV-14 少儿',
    '15': 'CCTV-15 音乐',
    '16': 'CCTV-16 奥林匹克',
    '17': 'CCTV-17 农业农村',
    '4K': 'CCTV-4K 超高清',
    '8K': 'CCTV-8K 超高清',
  };

  static const List<String> _hotSatelliteOrder = [
    '湖南卫视',
    '浙江卫视',
    '江苏卫视',
    '东方卫视',
    '北京卫视',
    '广东卫视',
    '深圳卫视',
    '山东卫视',
    '安徽卫视',
    '湖北卫视',
    '四川卫视',
    '河南卫视',
  ];

  static const List<String> _knownCdnHosts = [
    'cztv.com',
    'mgtv.com',
    'bestv.cn',
    'hntv.tv',
    'bdstatic.com',
    'kwimgs.com',
    'hebtv.com',
    'cztvcloud.com',
    'cntv.cn',
    'cctv.com',
  ];

  /// 已知长期断链的台标镜像域名，跳过以避免浏览页 TLS 错误刷屏。
  static const List<String> _brokenLogoHosts = ['livecdn.zbds.org'];

  static bool isKnownFastCdn(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.isNotEmpty && _knownCdnHosts.any(host.contains);
  }

  static bool _isUsableLogoUrl(String url) {
    if (url.isEmpty) return false;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return !_brokenLogoHosts.any(host.contains);
  }

  static final RegExp _cctvNumberRx = RegExp(
    r'\bCCTV[-_\s]*(4K|8K|5\+|1[0-7]|[1-9])(?:\b|[^\d+]|$)',
    caseSensitive: false,
  );
  static final RegExp _cgtnRx = RegExp(
    r'\bCGTN(?:\s+(?:News|Documentary|Espanol|Fran[cç]ais|Arabic|Russian|纪录))?\b',
    caseSensitive: false,
  );
  static final RegExp _satelliteRx = RegExp(
    r'^.*?(湖南|浙江|江苏|东方|北京|广东|深圳|山东|安徽|湖北|四川|河南|天津|河北|山西|辽宁|吉林|黑龙江|江西|福建|东南|重庆|广西|云南|贵州|陕西|甘肃|宁夏|青海|新疆|西藏|内蒙古|海南|厦门|延边|康巴|安多|兵团|三沙|农林|大湾区|南方)卫视',
  );
  static final RegExp _qualityNoiseRx = RegExp(
    r'(?:\[[^\]]*\]|\([^\)]*\)|（[^）]*）|\b(?:4K|8K|1080P|720P|50FPS|60FPS|UHD|FHD|HD|SD|HEVC|H264|H265|IPV4|IPV6)\b|超清|高清|标清|蓝光|原画)',
    caseSensitive: false,
  );
  static final RegExp _cctvShortDescRx = RegExp(
    r'(综合|财经|综艺|中文国际|欧洲|美洲|体育赛事|体育|电影|国防军事|军事|电视剧|纪录|科教|戏曲|社会与法|新闻|少儿|音乐|奥林匹克|农业农村|超高清)$',
  );

  static String stripNoiseWords(String raw) {
    var cleaned = raw.replaceAll(_qualityNoiseRx, ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    cleaned = cleaned.replaceAll(RegExp(r'^[-_·|/]+|[-_·|/]+$'), '').trim();
    return cleaned.isEmpty ? raw.trim() : cleaned;
  }

  static ({
    String id,
    String name,
    String group,
    String epgId,
    String fallbackLogo,
  })
  normalizeChannel({
    required String rawName,
    required String rawGroup,
    String rawEpgId = '',
  }) {
    final trimmedName = rawName.trim();

    // 1. 央视数字频道（CCTV-1 ~ CCTV-17 / 5+ / 4K / 8K）
    final cctvMatch = _cctvNumberRx.firstMatch(trimmedName.toUpperCase());
    if (cctvMatch != null) {
      final code = cctvMatch.group(1)!.toUpperCase();
      final standardName = _cctvOfficialNames[code] ?? 'CCTV-$code';
      final epgKey = 'CCTV$code';
      return (
        id: 'cctv-${code.toLowerCase()}',
        name: standardName,
        group: groupCctv,
        epgId: rawEpgId.isNotEmpty ? rawEpgId : epgKey,
        fallbackLogo:
            'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/$epgKey.png',
      );
    }

    // 2. CGTN 国际频道
    final cgtnMatch = _cgtnRx.firstMatch(trimmedName);
    if (cgtnMatch != null || trimmedName.toUpperCase().contains('CGTN')) {
      final clean = stripNoiseWords(trimmedName);
      final normalizedKey = clean.toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9\u4e00-\u9fa5]+'),
        '-',
      );
      return (
        id: 'cgtn-$normalizedKey',
        name: clean,
        group: groupCctv,
        epgId: rawEpgId.isNotEmpty ? rawEpgId : clean,
        fallbackLogo: '',
      );
    }

    // 3. 省级卫视（剥离高清/4K/IPV6 等未证实后缀统一聚合）
    final satMatch = _satelliteRx.firstMatch(trimmedName);
    if (satMatch != null) {
      final canonical = '${satMatch.group(1)!}卫视';
      final encoded = Uri.encodeComponent(canonical);
      return (
        id: 'weishi:$canonical',
        name: canonical,
        group: groupSatellite,
        epgId: rawEpgId.isNotEmpty ? rawEpgId : canonical,
        fallbackLogo:
            'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/$encoded.png',
      );
    }

    // 4. 其他频道按分组与名称归一化
    final cleanName = _cleanGeneralName(trimmedName);
    final group = normalizeGroup(rawGroup, channelName: cleanName);
    final keyHash = sha256
        .convert(utf8.encode('$group|${cleanName.toLowerCase()}'))
        .toString()
        .substring(0, 16);
    return (
      id: 'ch-$keyHash',
      name: cleanName,
      group: group,
      epgId: rawEpgId.isNotEmpty ? rawEpgId : cleanName,
      fallbackLogo: '',
    );
  }

  static String _cleanGeneralName(String rawName) {
    var cleaned = stripNoiseWords(rawName);
    if (cleaned.toUpperCase().startsWith('CCTV')) {
      cleaned = cleaned.replaceFirst(_cctvShortDescRx, '').trim();
    }
    return cleaned.isEmpty ? rawName.trim() : cleaned;
  }

  static String normalizeGroup(String rawGroup, {String channelName = ''}) {
    final g = rawGroup.trim();
    final combined = '$g $channelName';
    if (g.contains('央视') ||
        g.toUpperCase().contains('CCTV') ||
        channelName.toUpperCase().startsWith('CCTV') ||
        channelName.toUpperCase().startsWith('CGTN')) {
      return groupCctv;
    }
    if (g.contains('卫视') || channelName.endsWith('卫视')) {
      return groupSatellite;
    }
    if (g.contains('地方') ||
        g.contains('省内') ||
        g.contains('城市') ||
        RegExp(r'(?:江苏|浙江|广东|四川|福建|湖南|湖北|山东|河南|河北|安徽|江西|广西|辽宁|吉林|黑龙江|陕西|山西|重庆|天津|北京|上海|深圳|广州|杭州|南京|成都|武汉)').hasMatch(g)) {
      return groupLocal;
    }
    if (g.contains('纪录') ||
        g.contains('科教') ||
        g.contains('教育') ||
        g.contains('少儿') ||
        g.contains('动画') ||
        g.contains('新闻') ||
        g.contains('体育')) {
      return groupDocumentary;
    }
    if (g.contains('电影') ||
        g.contains('影视') ||
        g.contains('剧') ||
        g.contains('春晚') ||
        g.contains('轮播') ||
        g.contains('NewTV') ||
        combined.contains('影院')) {
      return groupMovies;
    }
    return groupOther;
  }

  /// 将多个订阅的解析条目跨源合并、去重并完成线路排优与频道排序。
  static List<LiveChannel> aggregate({
    required List<({LiveSubscription subscription, ParsedLivePlaylist playlist})>
    sources,
    bool Function(String url)? isCoolingDown,
    int? Function(String url)? latencyProvider,
    int? Function(String url)? throughputProvider,
    String? Function(String channelId)? pinnedLineProvider,
    bool hideIpv6WhenUnavailable = false,
    bool hasIpv6Connectivity = true,
  }) {
    final builders = <String, _ChannelBuilder>{};

    for (final src in sources) {
      final sub = src.subscription;
      if (!sub.enabled) continue;
      for (final entry in src.playlist.entries) {
        final isIpv6 = LivePlaylistParser.isIpv6Url(entry.url);
        if (hideIpv6WhenUnavailable && !hasIpv6Connectivity && isIpv6) {
          continue;
        }
        final norm = normalizeChannel(
          rawName: entry.name,
          rawGroup: entry.group,
          rawEpgId: entry.epgId,
        );
        final usableEntryLogo = _isUsableLogoUrl(entry.logoUrl)
            ? entry.logoUrl
            : '';
        final builder = builders.putIfAbsent(
          norm.id,
          () => _ChannelBuilder(
            id: norm.id,
            name: norm.name,
            group: norm.group,
            logoUrl: usableEntryLogo.isNotEmpty
                ? usableEntryLogo
                : norm.fallbackLogo,
            epgId: norm.epgId,
          ),
        );
        if (builder.logoUrl.isEmpty && usableEntryLogo.isNotEmpty) {
          builder.logoUrl = usableEntryLogo;
        } else if (norm.fallbackLogo.isNotEmpty &&
            !_isUsableLogoUrl(builder.logoUrl)) {
          builder.logoUrl = norm.fallbackLogo;
        }
        builder.addLine(
          LiveStreamLine(
            id: LiveStreamLine.computeId(entry.url),
            url: entry.url,
            subscriptionId: sub.id,
            subscriptionName: sub.name,
            rawTitle: entry.name,
            headers: entry.headers,
            isIpv6: isIpv6,
            label: sub.name,
          ),
          subscriptionPriority: sub.priority,
        );
      }
    }

    final channels = <LiveChannel>[];
    for (final builder in builders.values) {
      final pinnedUrl = pinnedLineProvider?.call(builder.id);
      channels.add(
        builder.build(
          pinnedUrl: pinnedUrl,
          isCoolingDown: isCoolingDown,
          latencyProvider: latencyProvider,
          throughputProvider: throughputProvider,
        ),
      );
    }

    channels.sort(_compareChannels);
    return channels;
  }

  static int _compareChannels(LiveChannel a, LiveChannel b) {
    final ga = standardGroupOrder.indexOf(a.group);
    final gb = standardGroupOrder.indexOf(b.group);
    if (ga != gb) {
      return (ga < 0 ? 999 : ga).compareTo(gb < 0 ? 999 : gb);
    }

    if (a.group == groupCctv) {
      final ca = _cctvSortWeight(a.id);
      final cb = _cctvSortWeight(b.id);
      if (ca != cb) return ca.compareTo(cb);
    } else if (a.group == groupSatellite) {
      final sa = _hotSatelliteOrder.indexOf(a.name);
      final sb = _hotSatelliteOrder.indexOf(b.name);
      if (sa >= 0 && sb >= 0 && sa != sb) return sa.compareTo(sb);
      if (sa >= 0 && sb < 0) return -1;
      if (sb >= 0 && sa < 0) return 1;
    }

    return a.name.compareTo(b.name);
  }

  static int _cctvSortWeight(String id) {
    if (id == 'cctv-5+') return 55;
    if (id == 'cctv-4k') return 400;
    if (id == 'cctv-8k') return 800;
    if (id.startsWith('cgtn-')) return 900;
    final m = RegExp(r'^cctv-(\d+)$').firstMatch(id);
    if (m != null) {
      return int.parse(m.group(1)!) * 10;
    }
    return 1000;
  }

  static int _lineScore(
    _LineCandidate candidate, {
    required String? pinnedUrl,
    required bool Function(String url)? isCoolingDown,
    required int? Function(String url)? latencyProvider,
    required int? Function(String url)? throughputProvider,
  }) {
    final line = candidate.line;
    var score = 0;
    if (pinnedUrl != null && pinnedUrl == line.url) {
      score += 100000;
    }
    if (isCoolingDown?.call(line.url) == true) {
      score -= 50000;
    }
    final kbps = throughputProvider?.call(line.url);
    if (kbps != null) {
      if (kbps >= 550) {
        score += 8000;
      } else if (kbps >= 350) {
        score += 5000;
      } else if (kbps < 180) {
        score -= 30000;
      } else {
        score += kbps * 4;
      }
    }
    if (!line.isIpv6) {
      score += 5000;
    }
    final latency = latencyProvider?.call(line.url);
    if (latency != null) {
      score += 4000 - latency.clamp(0, 3500);
    }
    final host = line.hostLabel.toLowerCase();
    if (_knownCdnHosts.any(host.contains)) {
      score += 1200;
    }
    if (line.url.startsWith('https://')) {
      score += 200;
    }
    score -= candidate.subscriptionPriority.clamp(0, 1000);
    return score;
  }
}

class _LineCandidate {
  const _LineCandidate(this.line, this.subscriptionPriority);
  final LiveStreamLine line;
  final int subscriptionPriority;
}

class _ChannelBuilder {
  _ChannelBuilder({
    required this.id,
    required this.name,
    required this.group,
    required this.logoUrl,
    required this.epgId,
  });

  final String id;
  final String name;
  final String group;
  String logoUrl;
  final String epgId;
  final Map<String, _LineCandidate> _byUrl = {};

  void addLine(LiveStreamLine line, {required int subscriptionPriority}) {
    final existing = _byUrl[line.url];
    if (existing == null ||
        subscriptionPriority < existing.subscriptionPriority) {
      _byUrl[line.url] = _LineCandidate(line, subscriptionPriority);
    }
  }

  LiveChannel build({
    required String? pinnedUrl,
    required bool Function(String url)? isCoolingDown,
    required int? Function(String url)? latencyProvider,
    required int? Function(String url)? throughputProvider,
  }) {
    final list = _byUrl.values.toList(growable: false);
    list.sort((a, b) {
      final sb = LiveChannelNormalizer._lineScore(
        b,
        pinnedUrl: pinnedUrl,
        isCoolingDown: isCoolingDown,
        latencyProvider: latencyProvider,
        throughputProvider: throughputProvider,
      );
      final sa = LiveChannelNormalizer._lineScore(
        a,
        pinnedUrl: pinnedUrl,
        isCoolingDown: isCoolingDown,
        latencyProvider: latencyProvider,
        throughputProvider: throughputProvider,
      );
      return sb.compareTo(sa);
    });
    return LiveChannel(
      id: id,
      name: name,
      group: group,
      logoUrl: logoUrl,
      epgId: epgId,
      lines: [for (final item in list) item.line],
    );
  }
}
