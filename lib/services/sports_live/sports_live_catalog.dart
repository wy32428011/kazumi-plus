import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/services/live/live_channel_normalizer.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';

class _PresetChannelRule {
  const _PresetChannelRule({
    required this.id,
    required this.displayName,
    required this.category,
    required this.region,
    required this.roleTag,
    required this.priority,
    required this.matchPattern,
    this.excludePattern,
    this.epgKey = '',
    this.fallbackLogo = '',
  });

  final String id;
  final String displayName;
  final SportCategory category;
  final SportsRegionTag region;
  final String roleTag;
  final int priority;
  final RegExp matchPattern;
  final RegExp? excludePattern;
  final String epgKey;
  final String fallbackLogo;
}

/// 体育赛事直播全品类聚合器：
/// - 从多份公开订阅精确提取体育频道并过滤非体育杂项台与已知失效域名；
/// - 合并 `doms9/events.m3u8` 等单场实时赛事多路信号为单张比赛卡片；
/// - 依据实时赛程自动智能匹配可用单场赛事流与转播台。
class SportsLiveCatalog {
  SportsLiveCatalog._();

  static const List<String> _brokenLogoHosts = ['livecdn.zbds.org'];

  static const List<String> _blockedStreamHosts = [
    // 既有失效/纯音频源
    'live.xmcdn.com',
    'cdn.qd.je',
    '163189.xyz',
    'cdn.iptv8k.top',
    'ottrrs.hl.chinamobile.com',
    'kkk.888.3116598.xyz',
    'stream1.freetv.fun',
    'dassby.qqff.top',
    // 2026-12-02 实网复测：伪 HTTP 200 地区封锁/频道不存在文本页节点
    '69.30.245.50',
    '74.91.26.218',
    '192.151.150.154',
    '63.141.230.178',
    'api2.52tb.xyz',
    // 2026-12-02 实网复测：TLS 握手失败或全量 404 失效节点
    'epg.pw',
    'php.jdshipin.com',
    'nmglive.imfc.cn',
    'iptv12k.com',
    // 2026-12-02 实网复测：doms9 单场流全量 403(绑 IP/过期 Token) / 410 / 404 / TLS 中断域名
    'khala.futvivosk.com',
    'envivosenhd.beer',
    'domhsd.com',
    'fubo18.com',
    'ftlly.com',
    'candyshop.st',
    'sportsbite.org',
    'rtmpcdn.com',
    'webcast-origin.b-cdn.net',
    'chatgpt.hereisman.net',
    'futbol-tv.online',
    'mlb9.com',
  ];

  static const List<String> _blockedUrlPrefixes = [
    'http://121.199.48.54/live1/jsbv',
    'http://8.138.7.223/tv/migu.php',
    'http://38.75.136.137:98/gslb/dsdqca/',
    'http://193.47.62.',
  ];

  static final List<_PresetChannelRule> _presetRules = [
    // === 国内核心体育台 ===
    _PresetChannelRule(
      id: 'sl-cctv5',
      displayName: 'CCTV-5 体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '央视综合体育主力频道',
      priority: 1,
      matchPattern: RegExp(
        r'CCTV[-_\s]*5(?:\b|[^\d+]|$)',
        caseSensitive: false,
      ),
      excludePattern: RegExp(r'5\+'),
      epgKey: 'CCTV5',
      fallbackLogo:
          'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/CCTV5.png',
    ),
    _PresetChannelRule(
      id: 'sl-cctv5p',
      displayName: 'CCTV-5+ 体育赛事',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '央视高帧率体育赛事台',
      priority: 2,
      matchPattern: RegExp(r'CCTV[-_\s]*5\+', caseSensitive: false),
      epgKey: 'CCTV5+',
      fallbackLogo:
          'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/CCTV5+.png',
    ),
    _PresetChannelRule(
      id: 'sl-cctv16',
      displayName: 'CCTV-16 奥林匹克',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '央视奥林匹克综合体育',
      priority: 3,
      matchPattern: RegExp(r'CCTV[-_\s]*16\b|奥林匹克', caseSensitive: false),
      epgKey: 'CCTV16',
      fallbackLogo:
          'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/CCTV16.png',
    ),
    _PresetChannelRule(
      id: 'sl-fyzq',
      displayName: 'CCTV 风云足球',
      category: SportCategory.football,
      region: SportsRegionTag.domestic,
      roleTag: '央视足球专属频道',
      priority: 4,
      matchPattern: RegExp(r'风云足球'),
      epgKey: '风云足球',
    ),
    _PresetChannelRule(
      id: 'sl-gefwq',
      displayName: 'CCTV 高尔夫网球',
      category: SportCategory.tennis,
      region: SportsRegionTag.domestic,
      roleTag: '央视网球 / 高尔夫频道',
      priority: 5,
      matchPattern: RegExp(r'高尔夫\s*网球|高网|高尔夫网球'),
      epgKey: '高尔夫网球',
    ),
    _PresetChannelRule(
      id: 'sl-ystq',
      displayName: 'CCTV 央视台球',
      category: SportCategory.cueGolf,
      region: SportsRegionTag.domestic,
      roleTag: '斯诺克 / 台球专业频道',
      priority: 6,
      matchPattern: RegExp(r'央视台球'),
      epgKey: '央视台球',
    ),
    _PresetChannelRule(
      id: 'sl-wxty',
      displayName: '五星体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '上海综合体育（F1/CBA/足球）',
      priority: 7,
      matchPattern: RegExp(r'五星体育|上海五星'),
      epgKey: '五星体育',
    ),
    _PresetChannelRule(
      id: 'sl-gdty',
      displayName: '广东体育',
      category: SportCategory.basketball,
      region: SportsRegionTag.domestic,
      roleTag: '粤语 NBA / 中超 / F1 体育台',
      priority: 8,
      matchPattern: RegExp(r'广东体育'),
      epgKey: '广东体育',
      fallbackLogo:
          'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/%E5%B9%BF%E4%B8%9C%E4%BD%93%E8%82%B2.png',
    ),
    _PresetChannelRule(
      id: 'sl-zqpd',
      displayName: '足球频道',
      category: SportCategory.football,
      region: SportsRegionTag.domestic,
      roleTag: '国内专业足球频道',
      priority: 9,
      matchPattern: RegExp(r'^足球频道$|足球频道'),
      epgKey: '足球频道',
    ),
    _PresetChannelRule(
      id: 'sl-mlzq',
      displayName: '魅力足球',
      category: SportCategory.football,
      region: SportsRegionTag.domestic,
      roleTag: '足球赛事轮播与转播',
      priority: 10,
      matchPattern: RegExp(r'魅力足球'),
      epgKey: '魅力足球',
    ),
    _PresetChannelRule(
      id: 'sl-jbty',
      displayName: '劲爆体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '国内综合体育频道',
      priority: 11,
      matchPattern: RegExp(r'劲爆体育'),
      excludePattern: RegExp(r'dj|音乐', caseSensitive: false),
      epgKey: '劲爆体育',
    ),
    _PresetChannelRule(
      id: 'sl-sdty',
      displayName: '山东体育休闲',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '山东地方体育频道',
      priority: 12,
      matchPattern: RegExp(r'山东体育'),
      epgKey: '山东体育',
    ),
    _PresetChannelRule(
      id: 'sl-lnty',
      displayName: '辽宁体育',
      category: SportCategory.basketball,
      region: SportsRegionTag.domestic,
      roleTag: 'CBA / 辽宁男篮地方台',
      priority: 13,
      matchPattern: RegExp(r'辽宁体育'),
      epgKey: '辽宁体育',
    ),
    _PresetChannelRule(
      id: 'sl-btv6',
      displayName: '北京体育休闲',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '北京综合体育频道',
      priority: 14,
      matchPattern: RegExp(r'北京体育'),
      epgKey: '北京体育休闲',
    ),
    _PresetChannelRule(
      id: 'sl-sxty',
      displayName: '陕西体育休闲',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '陕西地方体育频道',
      priority: 15,
      matchPattern: RegExp(r'陕西体育'),
      epgKey: '陕西体育休闲',
    ),
    _PresetChannelRule(
      id: 'sl-ahty',
      displayName: '安徽综艺体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '安徽地方体育台',
      priority: 16,
      matchPattern: RegExp(r'安徽.*体育'),
      epgKey: '安徽综艺体育',
    ),
    _PresetChannelRule(
      id: 'sl-newtv-jpty',
      displayName: 'NewTV 精品体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '未来电视体育专区',
      priority: 17,
      matchPattern: RegExp(r'精品体育'),
    ),
    _PresetChannelRule(
      id: 'sl-newtv-cjty',
      displayName: 'NewTV 超级体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '未来电视赛事频道',
      priority: 18,
      matchPattern: RegExp(r'超级体育'),
    ),
    _PresetChannelRule(
      id: 'sl-jclq',
      displayName: '睛彩篮球',
      category: SportCategory.basketball,
      region: SportsRegionTag.domestic,
      roleTag: '篮球赛事专题台',
      priority: 19,
      matchPattern: RegExp(r'睛彩篮球'),
    ),
    _PresetChannelRule(
      id: 'sl-jcymq',
      displayName: '睛彩羽毛球',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '羽毛球专项频道',
      priority: 20,
      matchPattern: RegExp(r'睛彩羽毛球'),
    ),
    _PresetChannelRule(
      id: 'sl-jcjj',
      displayName: '睛彩竞技',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '综合竞技体育台',
      priority: 21,
      matchPattern: RegExp(r'睛彩竞技'),
    ),
    _PresetChannelRule(
      id: 'sl-shdy',
      displayName: '四海钓鱼',
      category: SportCategory.otherSports,
      region: SportsRegionTag.domestic,
      roleTag: '垂钓休闲运动频道',
      priority: 22,
      matchPattern: RegExp(r'四海钓鱼|快乐垂钓'),
    ),

    // === 港澳台体育台 ===
    _PresetChannelRule(
      id: 'sl-vlty',
      displayName: '纬来体育',
      category: SportCategory.basketball,
      region: SportsRegionTag.hkTw,
      roleTag: '华语 NBA / 职棒 / 赛车直播',
      priority: 25,
      matchPattern: RegExp(r'纬来体育|緯來體育'),
      excludePattern: RegExp(r'戏剧|日本|电影|综合|育乐|精彩'),
      epgKey: '纬来体育',
    ),
    _PresetChannelRule(
      id: 'sl-vlyl',
      displayName: '纬来育乐',
      category: SportCategory.otherSports,
      region: SportsRegionTag.hkTw,
      roleTag: '台湾综合体育与电竞',
      priority: 26,
      matchPattern: RegExp(r'纬来育乐|緯來育樂'),
    ),
    _PresetChannelRule(
      id: 'sl-elta',
      displayName: '爱尔达体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.hkTw,
      roleTag: '华语欧冠 / 英超 / F1 转播',
      priority: 27,
      matchPattern: RegExp(r'爱尔达|愛爾達|elta', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-eleven',
      displayName: 'ELEVEN 体育',
      category: SportCategory.otherSports,
      region: SportsRegionTag.hkTw,
      roleTag: '台湾综合体育频道',
      priority: 28,
      matchPattern: RegExp(r'eleven\s*体育|eleven\s*sports', caseSensitive: false),
    ),

    // === 国际一线 & 海外免翻 FAST 体育台 ===
    _PresetChannelRule(
      id: 'sl-fifa-plus',
      displayName: 'FIFA+ 官方足球',
      category: SportCategory.football,
      region: SportsRegionTag.international,
      roleTag: '国际足联免费正版直播与集锦',
      priority: 30,
      matchPattern: RegExp(r'fifa\s*\+', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-bein-xtra',
      displayName: 'beIN Sports XTRA',
      category: SportCategory.football,
      region: SportsRegionTag.international,
      roleTag: '国际免费足球 / 综合体育台',
      priority: 31,
      matchPattern: RegExp(r'bein\s*sports?\s*xtra', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-bein-main',
      displayName: 'beIN Sports 国际',
      category: SportCategory.football,
      region: SportsRegionTag.international,
      roleTag: '国际顶级足球联赛转播',
      priority: 32,
      matchPattern: RegExp(r'bein\s*sports?', caseSensitive: false),
      excludePattern: RegExp(r'xtra', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-espn',
      displayName: 'ESPN 主频道',
      category: SportCategory.basketball,
      region: SportsRegionTag.international,
      roleTag: 'NBA / NFL / 全球赛事主力台',
      priority: 33,
      matchPattern: RegExp(r'^espn(?:\s*hd|\s*\(\d+p\))?$', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-espn2',
      displayName: 'ESPN 2',
      category: SportCategory.otherSports,
      region: SportsRegionTag.international,
      roleTag: 'ESPN 第二体育频道',
      priority: 34,
      matchPattern: RegExp(r'^espn\s*2', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-nba-tv',
      displayName: 'NBA TV 专属频道',
      category: SportCategory.basketball,
      region: SportsRegionTag.international,
      roleTag: 'NBA 赛事 / 赛前赛后解析',
      priority: 35,
      matchPattern: RegExp(r'\bnba\s*tv\b', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-sky-pl',
      displayName: 'Sky Sports Premier League',
      category: SportCategory.football,
      region: SportsRegionTag.international,
      roleTag: '英国英超官方转播台',
      priority: 36,
      matchPattern: RegExp(r'sky\s*sports?\s*premier\s*league', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-sky-football',
      displayName: 'Sky Sports Football',
      category: SportCategory.football,
      region: SportsRegionTag.international,
      roleTag: '英国足球专属频道',
      priority: 37,
      matchPattern: RegExp(r'sky\s*sports?\s*football', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-tnt-sports',
      displayName: 'TNT Sports 1',
      category: SportCategory.football,
      region: SportsRegionTag.international,
      roleTag: '英国欧冠 / 英超 / UFC 频道',
      priority: 38,
      matchPattern: RegExp(r'^tnt\s*sports?\s*1\b', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-sky-f1',
      displayName: 'Sky Sports F1',
      category: SportCategory.motorsport,
      region: SportsRegionTag.international,
      roleTag: '英国 F1 专属频道',
      priority: 39,
      matchPattern: RegExp(r'sky\s*sports?\s*f1', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-floracing',
      displayName: 'FloRacing 赛车',
      category: SportCategory.motorsport,
      region: SportsRegionTag.international,
      roleTag: '国际赛车赛事 24/7 免费流',
      priority: 40,
      matchPattern: RegExp(r'floracing', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-sky-racing',
      displayName: 'Sky Racing 竞速',
      category: SportCategory.motorsport,
      region: SportsRegionTag.international,
      roleTag: '国际速度赛直播',
      priority: 41,
      matchPattern: RegExp(r'sky\s*racing\s*[12]', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-tennis-intl',
      displayName: 'Tennis Channel 网球频道',
      category: SportCategory.tennis,
      region: SportsRegionTag.international,
      roleTag: 'ATP / WTA 网球赛事频道',
      priority: 42,
      matchPattern: RegExp(r'tennis\s*channel', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-sky-tennis',
      displayName: 'Sky Sports Tennis',
      category: SportCategory.tennis,
      region: SportsRegionTag.international,
      roleTag: '英国网球巡回赛频道',
      priority: 43,
      matchPattern: RegExp(r'sky\s*sports?\s*tennis', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-golf-channel',
      displayName: 'Golf Channel 高尔夫',
      category: SportCategory.cueGolf,
      region: SportsRegionTag.international,
      roleTag: 'PGA / 国际高尔夫频道',
      priority: 44,
      matchPattern: RegExp(r'golf\s*channel|sky\s*sports?\s*golf', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-ufc-fight',
      displayName: '搏击格斗频道 (UFC / Bellator / Action)',
      category: SportCategory.combat,
      region: SportsRegionTag.international,
      roleTag: 'MMA / 拳击 / 摔角赛事',
      priority: 45,
      matchPattern: RegExp(
        r'ufc|bellator|sky\s*sports?\s*action|wwe|boxing',
        caseSensitive: false,
      ),
    ),
    _PresetChannelRule(
      id: 'sl-freesports',
      displayName: 'World of Freesports',
      category: SportCategory.otherSports,
      region: SportsRegionTag.international,
      roleTag: '国际极限与综合运动 FAST 频道',
      priority: 46,
      matchPattern: RegExp(r'world\s*of\s*freesports', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-sportsgrid',
      displayName: 'SportsGrid 赛事直播网',
      category: SportCategory.otherSports,
      region: SportsRegionTag.international,
      roleTag: '北美综合体育资讯与直播',
      priority: 47,
      matchPattern: RegExp(r'sportsgrid', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-accdn',
      displayName: 'ACC Digital Network',
      category: SportCategory.basketball,
      region: SportsRegionTag.international,
      roleTag: 'NCAA 大学篮球与橄榄球官方流',
      priority: 48,
      matchPattern: RegExp(r'accdn|acc\s*digital\s*network', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-pac12',
      displayName: 'Pac-12 Insider',
      category: SportCategory.otherSports,
      region: SportsRegionTag.international,
      roleTag: '北美高校综合体育免费台',
      priority: 49,
      matchPattern: RegExp(r'pac-?12\s*insider', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-nfl-nhl',
      displayName: 'NFL / NHL 北美体育台',
      category: SportCategory.otherSports,
      region: SportsRegionTag.international,
      roleTag: '美式橄榄球 / 北美冰球',
      priority: 50,
      matchPattern: RegExp(r'\b(nfl|nhl)\s*network\b', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-fox-sports',
      displayName: 'Fox Sports 1 / 2',
      category: SportCategory.otherSports,
      region: SportsRegionTag.international,
      roleTag: 'Fox 北美综合体育频道',
      priority: 51,
      matchPattern: RegExp(r'fox\s*sports?\s*[12]\b', caseSensitive: false),
    ),
    _PresetChannelRule(
      id: 'sl-red-bull',
      displayName: 'Red Bull TV',
      category: SportCategory.motorsport,
      region: SportsRegionTag.international,
      roleTag: '红牛极限运动与赛车直播',
      priority: 52,
      matchPattern: RegExp(r'red\s*bull\s*tv', caseSensitive: false),
    ),
  ];

  static final RegExp _eventPrefixRx = RegExp(r'^\s*\[([^\]]+)\]\s*(.+)$');
  static final RegExp _eventTrailingSourceRx = RegExp(
    r'(?:\s*\([^)]*\))+\s*$',
  );
  static final RegExp _eventTrailingLineNumRx = RegExp(r'\s+\d{1,2}\s*$');

  static bool isPreferredDomesticFastLine(String url) {
    final lower = url.toLowerCase();
    if (LivePlaylistParser.isIpv6Url(url)) return false;
    return lower.contains('/newlive/live/') ||
        lower.contains('/tsfile/live/') ||
        lower.contains('/live/bfgd/') ||
        lower.contains('tv.8610000.cn') ||
        lower.contains('xhyx.gz.cn') ||
        RegExp(
          r'^http://(?:110\.72\.|223\.112\.|58\.54\.|120\.76\.|120\.40\.|120\.238\.|183\.237\.|183\.129\.|183\.11\.|218\.13\.|61\.143\.|124\.228\.|124\.90\.|221\.226\.|112\.46\.|118\.122\.)',
        ).hasMatch(lower) ||
        LiveChannelNormalizer.isKnownFastCdn(url);
  }

  static String _sanitizeStreamUrl(String rawUrl) {
    var cleaned = rawUrl.trim();
    if (cleaned.contains('&amp;')) {
      cleaned = cleaned.replaceAll('&amp;', '&');
    }
    final dollar = cleaned.indexOf(r'$');
    if (dollar > 0) {
      cleaned = cleaned.substring(0, dollar).trim();
    }
    return cleaned;
  }

  static bool isPlayablePublicUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return false;
    }
    final lower = url.toLowerCase();
    if (uri.path.toLowerCase().endsWith('.mpd')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.')) {
      return false;
    }
    if (_blockedStreamHosts.any(host.contains)) return false;
    if (_blockedUrlPrefixes.any(lower.startsWith)) return false;
    if (url.codeUnits.any((c) => c > 127)) return false;
    return true;
  }

  static bool _isUsableLogoUrl(String url) {
    if (url.isEmpty) return false;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.isNotEmpty && !_brokenLogoHosts.any(host.contains);
  }

  /// 将联赛/项目名称映射到标准 [SportCategory]。
  static SportCategory classifySportTag(String rawText) {
    final lower = rawText.toLowerCase();
    if (lower.contains('nba') ||
        lower.contains('ncaa') ||
        lower.contains('basketball') ||
        lower.contains('cba') ||
        lower.contains('wnba') ||
        lower.contains('euroleague') ||
        rawText.contains('篮球') ||
        rawText.contains('男篮') ||
        rawText.contains('女篮')) {
      return SportCategory.basketball;
    }
    if (lower.contains('premier league') ||
        lower.contains('laliga') ||
        lower.contains('la liga') ||
        lower.contains('bundesliga') ||
        lower.contains('serie a') ||
        lower.contains('ligue 1') ||
        lower.contains('champions league') ||
        lower.contains('europa') ||
        lower.contains('copa') ||
        lower.contains('dfb') ||
        lower.contains('brasileir') ||
        lower.contains('liga mx') ||
        lower.contains('liga ') ||
        lower.contains('concacaf') ||
        lower.contains('primera') ||
        lower.contains('soccer') ||
        lower.contains('football') ||
        lower.contains('fifa') ||
        lower.contains('mls') ||
        rawText.contains('足球') ||
        rawText.contains('英超') ||
        rawText.contains('欧冠') ||
        rawText.contains('西甲') ||
        rawText.contains('意甲') ||
        rawText.contains('德甲') ||
        rawText.contains('法甲') ||
        rawText.contains('中超') ||
        rawText.contains('亚冠') ||
        rawText.contains('世界杯')) {
      return SportCategory.football;
    }
    if (lower.contains('f1') ||
        lower.contains('formula') ||
        lower.contains('motogp') ||
        lower.contains('nascar') ||
        lower.contains('racing') ||
        lower.contains('rally') ||
        lower.contains('indy') ||
        rawText.contains('赛车') ||
        rawText.contains('大奖赛') ||
        rawText.contains('摩托车')) {
      return SportCategory.motorsport;
    }
    if (lower.contains('tennis') ||
        lower.contains('atp') ||
        lower.contains('wta') ||
        lower.contains('wimbledon') ||
        lower.contains('roland') ||
        rawText.contains('网球')) {
      return SportCategory.tennis;
    }
    if (lower.contains('ufc') ||
        lower.contains('mma') ||
        lower.contains('boxing') ||
        lower.contains('wwe') ||
        lower.contains('bellator') ||
        lower.contains('fight') ||
        rawText.contains('搏击') ||
        rawText.contains('拳击') ||
        rawText.contains('摔跤') ||
        rawText.contains('格斗')) {
      return SportCategory.combat;
    }
    if (lower.contains('golf') ||
        lower.contains('snooker') ||
        lower.contains('billiard') ||
        lower.contains('pga') ||
        rawText.contains('台球') ||
        rawText.contains('斯诺克') ||
        rawText.contains('高尔夫')) {
      return SportCategory.cueGolf;
    }
    return SportCategory.otherSports;
  }

  /// 解析 `[League] Team A vs Team B 1 (Provider)` 单场赛事名并剥离纯线路后缀以合并同场多线。
  static ({
    bool isEvent,
    String leagueTag,
    String normalizedTitle,
    SportCategory category,
  })
  parseEventStreamTitle(String rawName, String rawGroup) {
    final trimmed = rawName.trim();
    final bracket = _eventPrefixRx.firstMatch(trimmed);
    if (bracket != null) {
      final league = bracket.group(1)!.trim();
      var body = bracket.group(2)!.trim();
      body = body.replaceAll(_eventTrailingSourceRx, '').trim();
      body = body.replaceAll(_eventTrailingLineNumRx, '').trim();
      final title = body.isEmpty ? trimmed : '[$league] $body';
      return (
        isEvent: true,
        leagueTag: league,
        normalizedTitle: title,
        category: classifySportTag('$league $body'),
      );
    }
    if (rawGroup.toLowerCase().contains('live event')) {
      var body = trimmed.replaceAll(_eventTrailingSourceRx, '').trim();
      body = body.replaceAll(_eventTrailingLineNumRx, '').trim();
      return (
        isEvent: true,
        leagueTag: 'Live',
        normalizedTitle: body.isEmpty ? trimmed : body,
        category: classifySportTag(body),
      );
    }
    return (
      isEvent: false,
      leagueTag: '',
      normalizedTitle: trimmed,
      category: SportCategory.otherSports,
    );
  }

  static _PresetChannelRule? _matchPresetRule(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return null;
    for (final rule in _presetRules) {
      if (rule.excludePattern != null && rule.excludePattern!.hasMatch(name)) {
        continue;
      }
      if (rule.matchPattern.hasMatch(name)) {
        return rule;
      }
    }
    return null;
  }

  static String _shortId(String seed) =>
      sha256.convert(utf8.encode(seed)).toString().substring(0, 14);

  /// 聚合全网体育订阅并排序去重。
  static List<SportsLiveChannelEntry> aggregate({
    required List<({LiveSubscription subscription, ParsedLivePlaylist playlist})>
    sources,
    required bool Function(String url) isCoolingDown,
    required int? Function(String url) latencyProvider,
    required int? Function(String url) throughputProvider,
    required String? Function(String channelId) pinnedLineProvider,
  }) {
    final buckets = <String, _SportsBucket>{};

    for (final src in sources) {
      final sub = src.subscription;
      if (!sub.enabled) continue;
      final isEventFeed = sub.id == 'kazumi-plus.sports-live.doms9-events';
      final isDoms9TvFeed = sub.id == 'kazumi-plus.sports-live.doms9-tv';

      for (final entry in src.playlist.entries) {
        final streamUrl = _sanitizeStreamUrl(entry.url);
        if (!isPlayablePublicUrl(streamUrl)) continue;
        final isIpv6 = LivePlaylistParser.isIpv6Url(streamUrl);
        if (sub.isPreset && isIpv6) continue;

        // `doms9/TV.m3u8` 混入了与 `events.m3u8` 重复的短时效 Live Events，
        // 仅应保留其 24/7 固定国际体育台，避免关闭单场源后仍泄漏大量过期单场死链。
        if (isDoms9TvFeed &&
            (_eventPrefixRx.hasMatch(entry.name) ||
                entry.group.toLowerCase().contains('live event'))) {
          continue;
        }

        late String id;
        late String displayName;
        late SportCategory category;
        late SportsRegionTag region;
        late String roleTag;
        late int priority;
        var isEventStream = false;
        var leagueTag = '';
        var isCustom = !sub.isPreset;
        var epgKey = entry.epgId;
        var fallbackLogo = '';

        final parsedEvent =
            (isEventFeed ||
                _eventPrefixRx.hasMatch(entry.name) ||
                entry.group.toLowerCase().contains('live event'))
            ? parseEventStreamTitle(entry.name, entry.group)
            : null;

        if (parsedEvent != null && parsedEvent.isEvent) {
          isEventStream = true;
          leagueTag = parsedEvent.leagueTag;
          displayName = parsedEvent.normalizedTitle;
          category = parsedEvent.category;
          region = SportsRegionTag.liveEvent;
          roleTag = leagueTag.isEmpty ? '实时单场直播流' : '$leagueTag 实时直播信号';
          priority = 60;
          id = 'sl-ev-${_shortId(displayName.toLowerCase())}';
        } else {
          final rule = _matchPresetRule(entry.name);
          if (rule != null) {
            id = rule.id;
            displayName = rule.displayName;
            category = rule.category;
            region = rule.region;
            roleTag = rule.roleTag;
            priority = rule.priority;
            if (epgKey.isEmpty) epgKey = rule.epgKey;
            fallbackLogo = rule.fallbackLogo;
          } else if (sub.id == 'kazumi-plus.sports-live.iptv-org') {
            final clean = LiveChannelNormalizer.stripNoiseWords(entry.name);
            if (clean.isEmpty) continue;
            id = 'sl-org-${_shortId(clean.toLowerCase())}';
            displayName = clean;
            category = classifySportTag('$clean ${entry.group}');
            region = SportsRegionTag.international;
            roleTag = 'iptv-org 全球体育台';
            priority = 120;
          } else if (!sub.isPreset) {
            final clean = LiveChannelNormalizer.stripNoiseWords(entry.name);
            final name = clean.isEmpty ? entry.name.trim() : clean;
            id = 'sl-custom-${_shortId('${sub.id}:$name')}';
            displayName = name;
            category = classifySportTag('$name ${entry.group}');
            region = SportsRegionTag.custom;
            roleTag = sub.name;
            priority = 0;
            isCustom = true;
          } else {
            // 预置综合源中的非体育台（新闻/影视/娱乐等）直接跳过。
            continue;
          }
        }

        final bucket = buckets.putIfAbsent(
          id,
          () => _SportsBucket(
            id: id,
            name: displayName,
            category: category,
            region: region,
            roleTag: roleTag,
            priority: priority,
            isEventStream: isEventStream,
            leagueTag: leagueTag,
            isCustom: isCustom,
            logoUrl: _isUsableLogoUrl(entry.logoUrl)
                ? entry.logoUrl
                : fallbackLogo,
            epgId: epgKey,
          ),
        );
        if (bucket.logoUrl.isEmpty && _isUsableLogoUrl(entry.logoUrl)) {
          bucket.logoUrl = entry.logoUrl;
        }
        if (bucket.seenUrls.add(streamUrl)) {
          bucket.lines.add((
            priority: sub.priority,
            line: LiveStreamLine(
              id: LiveStreamLine.computeId(streamUrl),
              url: streamUrl,
              subscriptionId: sub.id,
              subscriptionName: sub.name,
              rawTitle: entry.name,
              headers: entry.headers,
              isIpv6: isIpv6,
            ),
          ));
        }
      }
    }

    final result = <SportsLiveChannelEntry>[];
    for (final bucket in buckets.values) {
      if (bucket.lines.isEmpty) continue;
      final pinned = pinnedLineProvider(bucket.id);

      bucket.lines.sort((a, b) {
        final aPinned = pinned != null && a.line.url == pinned;
        final bPinned = pinned != null && b.line.url == pinned;
        if (aPinned != bPinned) return aPinned ? -1 : 1;

        final aCool = isCoolingDown(a.line.url);
        final bCool = isCoolingDown(b.line.url);
        if (aCool != bCool) return aCool ? 1 : -1;

        final aKbps = throughputProvider(a.line.url);
        final bKbps = throughputProvider(b.line.url);
        final aSlow = aKbps != null && aKbps < 180;
        final bSlow = bKbps != null && bKbps < 180;
        if (aSlow != bSlow) return aSlow ? 1 : -1;
        if (aKbps != null && bKbps != null && aKbps != bKbps) {
          return bKbps.compareTo(aKbps);
        }

        final aFast = isPreferredDomesticFastLine(a.line.url);
        final bFast = isPreferredDomesticFastLine(b.line.url);
        if (aFast != bFast) return aFast ? -1 : 1;

        if (a.line.isIpv6 != b.line.isIpv6) {
          return a.line.isIpv6 ? 1 : -1;
        }

        final aLat = latencyProvider(a.line.url);
        final bLat = latencyProvider(b.line.url);
        if (aLat != null && bLat != null && aLat != bLat) {
          return aLat.compareTo(bLat);
        }

        return a.priority.compareTo(b.priority);
      });

      result.add(
        SportsLiveChannelEntry(
          channel: LiveChannel(
            id: bucket.id,
            name: bucket.name,
            group: bucket.isEventStream ? '实时单场' : bucket.category.label,
            logoUrl: bucket.logoUrl,
            epgId: bucket.epgId,
            lines: [for (final l in bucket.lines) l.line],
          ),
          category: bucket.category,
          region: bucket.region,
          roleTag: bucket.roleTag,
          priority: bucket.priority,
          isEventStream: bucket.isEventStream,
          leagueTag: bucket.leagueTag,
          isCustom: bucket.isCustom,
        ),
      );
    }

    result.sort((a, b) {
      final pCmp = a.priority.compareTo(b.priority);
      if (pCmp != 0) return pCmp;
      final lineCmp = b.channel.lines.length.compareTo(a.channel.lines.length);
      if (lineCmp != 0) return lineCmp;
      return a.channel.name.compareTo(b.channel.name);
    });
    return result;
  }

  /// 为一场实时比赛自动匹配关联的单场赛事流与常用转播频道。
  static List<SportsLiveChannelEntry> matchChannelsForEvent(
    SportsMatchItem match,
    List<SportsLiveChannelEntry> allEntries,
  ) {
    final matched = <SportsLiveChannelEntry>[];
    final seenIds = <String>{};

    void addIfPresent(SportsLiveChannelEntry item) {
      if (seenIds.add(item.channel.id)) {
        matched.add(item);
      }
    }

    // 1. 央视节目单自带明确台标提示，优先置顶。
    if (match.broadcasterHint.isNotEmpty) {
      final hintLower = match.broadcasterHint.toLowerCase();
      for (final entry in allEntries) {
        if (entry.channel.id == hintLower ||
            entry.channel.name.toLowerCase().contains(hintLower)) {
          addIfPresent(entry);
        }
      }
    }

    // 2. 精确按球队英文/中文 token 匹配实时单场事件流。
    final tokens = <String>{
      ..._extractTeamTokens(match.homeTeam),
      ..._extractTeamTokens(match.awayTeam),
    };
    if (tokens.isNotEmpty) {
      for (final entry in allEntries) {
        if (!entry.isEventStream) continue;
        final lowerName = entry.channel.name.toLowerCase();
        if (tokens.any(lowerName.contains)) {
          addIfPresent(entry);
        }
      }
    }

    // 3. 补充对应运动项目的主力转播台。
    final preferredIds = switch (match.sport) {
      SportCategory.basketball => const [
        'sl-cctv5',
        'sl-gdty',
        'sl-wxty',
        'sl-lnty',
        'sl-vlty',
        'sl-nba-tv',
        'sl-espn',
      ],
      SportCategory.football => const [
        'sl-cctv5',
        'sl-cctv5p',
        'sl-fyzq',
        'sl-zqpd',
        'sl-sky-pl',
        'sl-sky-football',
        'sl-tnt-sports',
        'sl-bein-xtra',
        'sl-fifa-plus',
      ],
      SportCategory.tennis => const [
        'sl-gefwq',
        'sl-cctv5p',
        'sl-tennis-intl',
        'sl-sky-tennis',
      ],
      SportCategory.motorsport => const [
        'sl-wxty',
        'sl-cctv5p',
        'sl-gdty',
        'sl-sky-f1',
        'sl-floracing',
      ],
      SportCategory.combat => const ['sl-cctv5', 'sl-ufc-fight', 'sl-tnt-sports'],
      SportCategory.cueGolf => const [
        'sl-ystq',
        'sl-gefwq',
        'sl-golf-channel',
      ],
      _ => const ['sl-cctv5', 'sl-cctv5p', 'sl-wxty', 'sl-espn'],
    };

    for (final pid in preferredIds) {
      for (final entry in allEntries) {
        if (entry.channel.id == pid) {
          addIfPresent(entry);
        }
      }
    }

    // 4. 补入同项目其余频道（控制总量避免列表冗余）。
    for (final entry in allEntries) {
      if (matched.length >= 20) break;
      if (entry.category == match.sport) {
        addIfPresent(entry);
      }
    }

    return matched;
  }

  static List<String> _extractTeamTokens(String teamName) {
    final cleaned = teamName
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\u4e00-\u9fa5\s]'), ' ')
        .trim();
    if (cleaned.isEmpty) return const [];
    const stopWords = {
      'fc',
      'cf',
      'sc',
      'ac',
      'united',
      'city',
      'club',
      'team',
      'vs',
      'the',
      'la',
      'de',
      'real',
    };
    return [
      for (final part in cleaned.split(RegExp(r'\s+')))
        if (part.length >= 3 && !stopWords.contains(part)) part,
    ];
  }
}

class _SportsBucket {
  _SportsBucket({
    required this.id,
    required this.name,
    required this.category,
    required this.region,
    required this.roleTag,
    required this.priority,
    required this.isEventStream,
    required this.leagueTag,
    required this.isCustom,
    required this.logoUrl,
    required this.epgId,
  });

  final String id;
  final String name;
  final SportCategory category;
  final SportsRegionTag region;
  final String roleTag;
  final int priority;
  final bool isEventStream;
  final String leagueTag;
  final bool isCustom;
  String logoUrl;
  final String epgId;
  final Set<String> seenUrls = {};
  final List<({int priority, LiveStreamLine line})> lines = [];
}
