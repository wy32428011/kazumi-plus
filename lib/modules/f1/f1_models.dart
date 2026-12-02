import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';

/// F1 赛事回放内容来源引擎。
enum F1ReplaySource {
  cctv('央视体育'),
  bilibili('哔哩哔哩');

  const F1ReplaySource(this.label);
  final String label;

  static F1ReplaySource parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => F1ReplaySource.cctv,
  );
}

/// F1 比赛周末场次类型。
enum F1SessionType {
  all('全部场次'),
  race('正赛全场'),
  qualifying('排位赛'),
  sprint('冲刺赛'),
  practice('练习赛'),
  highlights('精彩集锦'),
  other('专题复盘');

  const F1SessionType(this.label);
  final String label;

  static F1SessionType parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => F1SessionType.other,
  );
}

/// F1 直播频道的转播角色元数据。
class F1LiveChannelMeta {
  const F1LiveChannelMeta({
    required this.channelId,
    required this.displayName,
    required this.roleTag,
    required this.regionLabel,
    required this.priority,
    this.epgKey = '',
    this.fallbackLogo = '',
  });

  final String channelId;
  final String displayName;
  final String roleTag;
  final String regionLabel;
  final int priority;
  final String epgKey;
  final String fallbackLogo;
}

/// F1 直播频道视图对象（包装聚合后的标准 LiveChannel 与 F1 转播标签）。
class F1LiveBroadcaster {
  const F1LiveBroadcaster({
    required this.channel,
    required this.roleTag,
    required this.regionLabel,
    required this.priority,
    this.isCustom = false,
  });

  final LiveChannel channel;
  final String roleTag;
  final String regionLabel;
  final int priority;
  final bool isCustom;
}

/// 单条 F1 赛事回放条目（主键为稳定来源身份的 SHA256，不依赖标题或临时流地址）。
class F1ReplayItem {
  const F1ReplayItem({
    required this.id,
    required this.source,
    required this.rawId,
    required this.title,
    required this.season,
    required this.grandPrixName,
    required this.sessionType,
    required this.pageUrl,
    required this.coverUrl,
    required this.durationSeconds,
    required this.publishedAt,
    this.hintGuid = '',
    this.broadcasterTag = '',
    this.subtitle = '',
  });

  final String id;
  final F1ReplaySource source;
  final String rawId;
  final String title;
  final int season;
  final String grandPrixName;
  final F1SessionType sessionType;
  final String pageUrl;
  final String coverUrl;
  final int durationSeconds;
  final DateTime publishedAt;
  final String hintGuid;
  final String broadcasterTag;
  final String subtitle;

  /// 根据稳定来源与站内编号生成固定 32 字符 SHA256 主键。
  static String computeStableId(F1ReplaySource source, String rawId) => sha256
      .convert(utf8.encode('f1:${source.name}:${rawId.trim()}'))
      .toString()
      .substring(0, 32);

  String get formattedDuration {
    if (durationSeconds <= 0) return '';
    final hours = durationSeconds ~/ 3600;
    final minutes = (durationSeconds % 3600) ~/ 60;
    final seconds = durationSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  String get publishedDateLabel =>
      '${publishedAt.year}-${publishedAt.month.toString().padLeft(2, '0')}-${publishedAt.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source.name,
    'rawId': rawId,
    'title': title,
    'season': season,
    'grandPrixName': grandPrixName,
    'sessionType': sessionType.name,
    'pageUrl': pageUrl,
    'coverUrl': coverUrl,
    'durationSeconds': durationSeconds,
    'publishedAt': publishedAt.toIso8601String(),
    'hintGuid': hintGuid,
    'broadcasterTag': broadcasterTag,
    'subtitle': subtitle,
  };

  factory F1ReplayItem.fromJson(Map<String, dynamic> json) {
    final source = F1ReplaySource.parse(json['source']);
    final rawId = json['rawId'] as String? ?? '';
    return F1ReplayItem(
      id: (json['id'] as String?)?.isNotEmpty == true
          ? json['id'] as String
          : computeStableId(source, rawId),
      source: source,
      rawId: rawId,
      title: json['title'] as String? ?? '',
      season: (json['season'] as num?)?.toInt() ?? 0,
      grandPrixName: json['grandPrixName'] as String? ?? '',
      sessionType: F1SessionType.parse(json['sessionType']),
      pageUrl: json['pageUrl'] as String? ?? '',
      coverUrl: json['coverUrl'] as String? ?? '',
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      publishedAt:
          DateTime.tryParse(json['publishedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      hintGuid: json['hintGuid'] as String? ?? '',
      broadcasterTag: json['broadcasterTag'] as String? ?? '',
      subtitle: json['subtitle'] as String? ?? '',
    );
  }
}

/// 解析出的可播放 F1 回放线路（支持多 CDN 自动容灾切换）。
class F1ResolvedStreamLine {
  const F1ResolvedStreamLine({
    required this.id,
    required this.label,
    required this.url,
    required this.format,
    this.headers = const {},
    this.referer = '',
    this.cdnNote = '',
  });

  final String id;
  final String label;
  final String url;
  final VideoSourceFormat format;
  final Map<String, String> headers;
  final String referer;
  final String cdnNote;

  String get hostLabel {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return '';
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }
}

/// F1 回放解析结果（包含单场或多分 P 章节）。
class F1ResolvedReplay {
  const F1ResolvedReplay({
    required this.lines,
    this.resolvedTitle = '',
    this.resolvedDurationSeconds = 0,
  });

  final List<F1ResolvedStreamLine> lines;
  final String resolvedTitle;
  final int resolvedDurationSeconds;
}

/// 本机保存的 F1 回放续播与观看历史记录。
class F1ReplayProgress {
  const F1ReplayProgress({
    required this.replayId,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.updatedAt,
    required this.item,
  });

  final String replayId;
  final int positionSeconds;
  final int durationSeconds;
  final DateTime updatedAt;
  final F1ReplayItem item;

  double get ratio {
    if (durationSeconds <= 0) return 0;
    return (positionSeconds / durationSeconds).clamp(0.0, 1.0);
  }

  bool get isNearlyFinished =>
      durationSeconds > 60 && positionSeconds >= durationSeconds - 45;

  Map<String, dynamic> toJson() => {
    'replayId': replayId,
    'positionSeconds': positionSeconds,
    'durationSeconds': durationSeconds,
    'updatedAt': updatedAt.toIso8601String(),
    'item': item.toJson(),
  };

  factory F1ReplayProgress.fromJson(Map<String, dynamic> json) =>
      F1ReplayProgress(
        replayId: json['replayId'] as String? ?? '',
        positionSeconds: (json['positionSeconds'] as num?)?.toInt() ?? 0,
        durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
        updatedAt:
            DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        item: F1ReplayItem.fromJson(
          Map<String, dynamic>.from(json['item'] as Map? ?? const {}),
        ),
      );
}

/// F1 赛历中的单个比赛环节时间。
class F1SessionSlot {
  const F1SessionSlot({required this.label, required this.startUtc});

  final String label;
  final DateTime startUtc;

  DateTime get startLocal => startUtc.toLocal();
}

/// F1 分站赛程信息（来自 Jolpica F1 公开赛历接口并附带中文译名）。
class F1RaceWeekend {
  const F1RaceWeekend({
    required this.season,
    required this.round,
    required this.raceNameEn,
    required this.raceNameZh,
    required this.circuitName,
    required this.locality,
    required this.country,
    required this.raceStartUtc,
    required this.sessions,
  });

  final int season;
  final int round;
  final String raceNameEn;
  final String raceNameZh;
  final String circuitName;
  final String locality;
  final String country;
  final DateTime raceStartUtc;
  final List<F1SessionSlot> sessions;

  /// 用于精确检索本站回放的短关键词（例如 `卡塔尔`、`拉斯维加斯`、`中国`）。
  String get searchKeyword => raceNameZh
      .replaceAll('大奖赛', '')
      .replaceAll('F1', '')
      .replaceAll('站', '')
      .trim();

  DateTime get weekendStartUtc =>
      sessions.isNotEmpty ? sessions.first.startUtc : raceStartUtc;

  DateTime get weekendEndUtc => raceStartUtc.add(const Duration(hours: 3));

  bool isLiveWeekend(DateTime now) {
    final utc = now.toUtc();
    return !utc.isBefore(weekendStartUtc.subtract(const Duration(hours: 2))) &&
        utc.isBefore(weekendEndUtc);
  }

  bool isCompleted(DateTime now) => now.toUtc().isAfter(weekendEndUtc);
}

/// 路由至 `/f1/live` 的直播播放参数。
class F1LivePlaybackArgs {
  const F1LivePlaybackArgs({
    required this.channelId,
    required this.channels,
    this.initialLineIndex,
  });

  final String channelId;
  final List<LiveChannel> channels;
  final int? initialLineIndex;
}

/// 路由至 `/f1/replay` 的回放播放参数。
class F1ReplayPlaybackArgs {
  const F1ReplayPlaybackArgs({
    required this.item,
    this.playlist = const [],
    this.startFromBeginning = false,
  });

  final F1ReplayItem item;
  final List<F1ReplayItem> playlist;
  final bool startFromBeginning;
}
