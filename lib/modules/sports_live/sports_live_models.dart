import 'package:kazumi/modules/live/live_models.dart';

/// 体育赛事直播运动项目分类。
enum SportCategory {
  all('全部'),
  football('足球'),
  basketball('篮球'),
  motorsport('赛车'),
  tennis('网球'),
  combat('格斗搏击'),
  cueGolf('台球/高尔夫'),
  otherSports('综合体育');

  const SportCategory(this.label);
  final String label;

  static SportCategory parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => SportCategory.otherSports,
  );
}

/// 体育直播频道或赛事信号来源区域标签。
enum SportsRegionTag {
  domestic('国内'),
  hkTw('港澳台'),
  international('国际原声'),
  liveEvent('单场赛事'),
  custom('自定义');

  const SportsRegionTag(this.label);
  final String label;

  static SportsRegionTag parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => SportsRegionTag.otherRegionFallback,
  );

  static const SportsRegionTag otherRegionFallback = SportsRegionTag.domestic;
}

/// 体育直播频道/单场赛事流视图对象（聚合标准 LiveChannel 与分类元数据）。
class SportsLiveChannelEntry {
  const SportsLiveChannelEntry({
    required this.channel,
    required this.category,
    required this.region,
    required this.roleTag,
    required this.priority,
    this.isEventStream = false,
    this.leagueTag = '',
    this.isCustom = false,
  });

  final LiveChannel channel;
  final SportCategory category;
  final SportsRegionTag region;
  final String roleTag;
  final int priority;
  final bool isEventStream;
  final String leagueTag;
  final bool isCustom;
}

/// 体育比赛状态。
enum SportsMatchStatus {
  live('直播中'),
  upcoming('未开赛'),
  finished('已完赛');

  const SportsMatchStatus(this.label);
  final String label;

  static SportsMatchStatus parse(Object? value) => values.firstWhere(
    (item) => item.name == value,
    orElse: () => SportsMatchStatus.upcoming,
  );
}

/// 实时体育赛程与比分条目（来自 ESPN 公开赛程接口或央视体育节目单）。
class SportsMatchItem {
  const SportsMatchItem({
    required this.id,
    required this.sport,
    required this.leagueId,
    required this.leagueName,
    required this.homeTeam,
    required this.awayTeam,
    required this.status,
    this.homeScore = '',
    this.awayScore = '',
    this.statusDetail = '',
    this.startTime,
    this.broadcasterHint = '',
    this.homeLogo = '',
    this.awayLogo = '',
    this.sourceTag = 'espn',
  });

  final String id;
  final SportCategory sport;
  final String leagueId;
  final String leagueName;
  final String homeTeam;
  final String awayTeam;
  final String homeScore;
  final String awayScore;
  final SportsMatchStatus status;
  final String statusDetail;
  final DateTime? startTime;
  final String broadcasterHint;
  final String homeLogo;
  final String awayLogo;
  final String sourceTag;

  bool get isSingleHeadline => awayTeam.trim().isEmpty;

  String get displayTitle {
    if (isSingleHeadline) return homeTeam;
    if (homeScore.isNotEmpty && awayScore.isNotEmpty && status != SportsMatchStatus.upcoming) {
      return '$awayTeam $awayScore : $homeScore $homeTeam';
    }
    return '$awayTeam vs $homeTeam';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'sport': sport.name,
    'leagueId': leagueId,
    'leagueName': leagueName,
    'homeTeam': homeTeam,
    'awayTeam': awayTeam,
    'homeScore': homeScore,
    'awayScore': awayScore,
    'status': status.name,
    'statusDetail': statusDetail,
    'startTime': startTime?.toIso8601String(),
    'broadcasterHint': broadcasterHint,
    'homeLogo': homeLogo,
    'awayLogo': awayLogo,
    'sourceTag': sourceTag,
  };

  factory SportsMatchItem.fromJson(Map<String, dynamic> json) =>
      SportsMatchItem(
        id: json['id'] as String? ?? '',
        sport: SportCategory.parse(json['sport']),
        leagueId: json['leagueId'] as String? ?? '',
        leagueName: json['leagueName'] as String? ?? '',
        homeTeam: json['homeTeam'] as String? ?? '',
        awayTeam: json['awayTeam'] as String? ?? '',
        homeScore: json['homeScore'] as String? ?? '',
        awayScore: json['awayScore'] as String? ?? '',
        status: SportsMatchStatus.parse(json['status']),
        statusDetail: json['statusDetail'] as String? ?? '',
        startTime: json['startTime'] is String
            ? DateTime.tryParse(json['startTime'] as String)
            : null,
        broadcasterHint: json['broadcasterHint'] as String? ?? '',
        homeLogo: json['homeLogo'] as String? ?? '',
        awayLogo: json['awayLogo'] as String? ?? '',
        sourceTag: json['sourceTag'] as String? ?? 'espn',
      );
}

/// 路由至 `/sports-live/play` 的播放参数。
class SportsLivePlaybackArgs {
  const SportsLivePlaybackArgs({
    required this.channelId,
    required this.channels,
    this.initialLineIndex,
    this.matchContext,
  });

  final String channelId;
  final List<LiveChannel> channels;
  final int? initialLineIndex;
  final SportsMatchItem? matchContext;
}
