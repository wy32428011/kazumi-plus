import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 直播订阅播放列表格式。
enum LivePlaylistFormat {
  auto('自动识别'),
  m3u('M3U / M3U8'),
  txt('TVBox TXT');

  const LivePlaylistFormat(this.label);
  final String label;

  static LivePlaylistFormat parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => LivePlaylistFormat.auto,
  );
}

/// 直播源订阅配置（包含预置来源、远程 URL 订阅与本地导入列表）。
class LiveSubscription {
  const LiveSubscription({
    required this.id,
    required this.name,
    required this.url,
    this.fallbackUrls = const [],
    this.format = LivePlaylistFormat.auto,
    this.enabled = true,
    this.isPreset = false,
    this.requiresIpv6 = false,
    this.priority = 100,
    this.epgUrl,
    this.isLocalFile = false,
    this.lastUpdatedAt,
    this.lastError,
    this.cachedChannelCount = 0,
  });

  final String id;
  final String name;
  final String url;
  final List<String> fallbackUrls;
  final LivePlaylistFormat format;
  final bool enabled;
  final bool isPreset;
  final bool requiresIpv6;
  final int priority;
  final String? epgUrl;
  final bool isLocalFile;
  final DateTime? lastUpdatedAt;
  final String? lastError;
  final int cachedChannelCount;

  LiveSubscription copyWith({
    String? id,
    String? name,
    String? url,
    List<String>? fallbackUrls,
    LivePlaylistFormat? format,
    bool? enabled,
    bool? isPreset,
    bool? requiresIpv6,
    int? priority,
    String? epgUrl,
    bool clearEpgUrl = false,
    bool? isLocalFile,
    DateTime? lastUpdatedAt,
    bool clearLastUpdatedAt = false,
    String? lastError,
    bool clearLastError = false,
    int? cachedChannelCount,
  }) => LiveSubscription(
    id: id ?? this.id,
    name: name ?? this.name,
    url: url ?? this.url,
    fallbackUrls: fallbackUrls ?? this.fallbackUrls,
    format: format ?? this.format,
    enabled: enabled ?? this.enabled,
    isPreset: isPreset ?? this.isPreset,
    requiresIpv6: requiresIpv6 ?? this.requiresIpv6,
    priority: priority ?? this.priority,
    epgUrl: clearEpgUrl ? null : (epgUrl ?? this.epgUrl),
    isLocalFile: isLocalFile ?? this.isLocalFile,
    lastUpdatedAt: clearLastUpdatedAt
        ? null
        : (lastUpdatedAt ?? this.lastUpdatedAt),
    lastError: clearLastError ? null : (lastError ?? this.lastError),
    cachedChannelCount: cachedChannelCount ?? this.cachedChannelCount,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'fallbackUrls': fallbackUrls,
    'format': format.name,
    'enabled': enabled,
    'isPreset': isPreset,
    'requiresIpv6': requiresIpv6,
    'priority': priority,
    'epgUrl': epgUrl,
    'isLocalFile': isLocalFile,
    'lastUpdatedAt': lastUpdatedAt?.toIso8601String(),
    'lastError': lastError,
    'cachedChannelCount': cachedChannelCount,
  };

  factory LiveSubscription.fromJson(Map<String, dynamic> json) =>
      LiveSubscription(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '未命名直播源',
        url: json['url'] as String? ?? '',
        fallbackUrls: [
          for (final item in (json['fallbackUrls'] as List? ?? const []))
            if (item is String && item.trim().isNotEmpty) item.trim(),
        ],
        format: LivePlaylistFormat.parse(json['format']),
        enabled: json['enabled'] as bool? ?? true,
        isPreset: json['isPreset'] as bool? ?? false,
        requiresIpv6: json['requiresIpv6'] as bool? ?? false,
        priority: (json['priority'] as num?)?.toInt() ?? 100,
        epgUrl: json['epgUrl'] as String?,
        isLocalFile: json['isLocalFile'] as bool? ?? false,
        lastUpdatedAt: json['lastUpdatedAt'] is String
            ? DateTime.tryParse(json['lastUpdatedAt'] as String)
            : null,
        lastError: json['lastError'] as String?,
        cachedChannelCount: (json['cachedChannelCount'] as num?)?.toInt() ?? 0,
      );
}

/// 单个电视频道下的可播放直播线路。
class LiveStreamLine {
  const LiveStreamLine({
    required this.id,
    required this.url,
    required this.subscriptionId,
    required this.subscriptionName,
    required this.rawTitle,
    this.headers = const {},
    this.isIpv6 = false,
    this.label = '',
  });

  final String id;
  final String url;
  final String subscriptionId;
  final String subscriptionName;
  final String rawTitle;
  final Map<String, String> headers;
  final bool isIpv6;

  /// 仅记录来源或节点标签，不对未实测视频流宣称画质规格。
  final String label;

  static String computeId(String url) =>
      sha256.convert(utf8.encode(url)).toString().substring(0, 16);

  String get hostLabel {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return '';
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }
}

/// 跨订阅聚合后的规范化电视频道。
class LiveChannel {
  const LiveChannel({
    required this.id,
    required this.name,
    required this.group,
    required this.lines,
    this.logoUrl = '',
    this.epgId = '',
  });

  final String id;
  final String name;
  final String group;
  final String logoUrl;
  final String epgId;
  final List<LiveStreamLine> lines;

  LiveChannel copyWith({
    String? id,
    String? name,
    String? group,
    String? logoUrl,
    String? epgId,
    List<LiveStreamLine>? lines,
  }) => LiveChannel(
    id: id ?? this.id,
    name: name ?? this.name,
    group: group ?? this.group,
    logoUrl: logoUrl ?? this.logoUrl,
    epgId: epgId ?? this.epgId,
    lines: lines ?? this.lines,
  );
}

/// XMLTV 节目单中的单条节目时段记录。
class LiveEpgProgram {
  const LiveEpgProgram({
    required this.channelKey,
    required this.title,
    required this.start,
    required this.end,
  });

  final String channelKey;
  final String title;
  final DateTime start;
  final DateTime end;

  bool isCurrentAt(DateTime now) => !now.isBefore(start) && now.isBefore(end);

  Map<String, dynamic> toJson() => {
    'c': channelKey,
    't': title,
    's': start.millisecondsSinceEpoch,
    'e': end.millisecondsSinceEpoch,
  };

  factory LiveEpgProgram.fromJson(Map<String, dynamic> json) => LiveEpgProgram(
    channelKey: json['c'] as String? ?? '',
    title: json['t'] as String? ?? '',
    start: DateTime.fromMillisecondsSinceEpoch((json['s'] as num).toInt()),
    end: DateTime.fromMillisecondsSinceEpoch((json['e'] as num).toInt()),
  );
}

/// 路由至 `/live/play` 时的播放上下文参数。
class LivePlaybackArgs {
  const LivePlaybackArgs({
    required this.channelId,
    required this.groupName,
    required this.channels,
    this.initialLineIndex,
  });

  final String channelId;
  final String groupName;
  final List<LiveChannel> channels;
  final int? initialLineIndex;
}
