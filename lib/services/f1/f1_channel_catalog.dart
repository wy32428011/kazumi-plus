import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_channel_normalizer.dart';
import 'package:kazumi/services/live/live_playlist_parser.dart';

/// 精准筛选、归一化并排序 F1 赛事转播频道及高速线路。
///
/// 从多份公开 IPTV 订阅中只提取 F1 相关转播台（五星体育、CCTV-5+、CCTV-5、广东体育、
/// 劲爆体育、爱尔达/纬来体育及 Sky Sports F1 / DAZN F1 等国际台），同时完整保留用户
/// 自行添加的自定义 F1 订阅频道。
class F1ChannelCatalog {
  F1ChannelCatalog._();

  static const F1LiveChannelMeta _metaWxty = F1LiveChannelMeta(
    channelId: 'f1-wxty',
    displayName: '五星体育',
    roleTag: '国语 F1 全程转播',
    regionLabel: '上海',
    priority: 1,
    epgKey: '五星体育',
  );

  static const F1LiveChannelMeta _metaCctv5Plus = F1LiveChannelMeta(
    channelId: 'f1-cctv5p',
    displayName: 'CCTV-5+ 体育赛事',
    roleTag: '央视 F1 赛事直播',
    regionLabel: '央视',
    priority: 2,
    epgKey: 'CCTV5+',
    fallbackLogo: 'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/CCTV5+.png',
  );

  static const F1LiveChannelMeta _metaCctv5 = F1LiveChannelMeta(
    channelId: 'f1-cctv5',
    displayName: 'CCTV-5 体育',
    roleTag: '央视 F1 正赛直播',
    regionLabel: '央视',
    priority: 3,
    epgKey: 'CCTV5',
    fallbackLogo: 'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/CCTV5.png',
  );

  static const F1LiveChannelMeta _metaGdty = F1LiveChannelMeta(
    channelId: 'f1-gdty',
    displayName: '广东体育',
    roleTag: '粤语 F1 赛事转播',
    regionLabel: '广东',
    priority: 4,
    epgKey: '广东体育',
    fallbackLogo:
        'https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/%E5%B9%BF%E4%B8%9C%E4%BD%93%E8%82%B2.png',
  );

  static const F1LiveChannelMeta _metaJbty = F1LiveChannelMeta(
    channelId: 'f1-jbty',
    displayName: '劲爆体育',
    roleTag: '国内综合体育频道',
    regionLabel: '国内',
    priority: 5,
    epgKey: '劲爆体育',
  );

  static const F1LiveChannelMeta _metaElta = F1LiveChannelMeta(
    channelId: 'f1-elta',
    displayName: '爱尔达体育',
    roleTag: '华语 F1 全程转播',
    regionLabel: '台湾',
    priority: 6,
    epgKey: '爱尔达体育',
  );

  static const F1LiveChannelMeta _metaVlty = F1LiveChannelMeta(
    channelId: 'f1-vlty',
    displayName: '纬来体育',
    roleTag: '华语体育频道',
    regionLabel: '台湾',
    priority: 7,
    epgKey: '纬来体育',
  );

  static const F1LiveChannelMeta _metaSkyF1 = F1LiveChannelMeta(
    channelId: 'f1-sky-f1',
    displayName: 'Sky Sports F1',
    roleTag: '英国 F1 专属频道',
    regionLabel: '国际原声',
    priority: 8,
    epgKey: 'SkySportsF1',
  );

  static const F1LiveChannelMeta _metaDaznF1 = F1LiveChannelMeta(
    channelId: 'f1-dazn-f1',
    displayName: 'DAZN F1 / 国际 F1',
    roleTag: '国际 F1 专属信号',
    regionLabel: '国际原声',
    priority: 9,
    epgKey: 'DAZNF1',
  );

  static final RegExp _cctv5PlusRx = RegExp(
    r'CCTV[-_\s]*5\+',
    caseSensitive: false,
  );
  static final RegExp _cctv5Rx = RegExp(
    r'CCTV[-_\s]*5(?:\b|[^\d+]|$)',
    caseSensitive: false,
  );
  static final RegExp _skyF1Rx = RegExp(
    r'sky\s*sports?\s*f1|sky\s*f1',
    caseSensitive: false,
  );
  static final RegExp _daznOrF1Rx = RegExp(
    r'dazn\s*f1|formula\s*1|\bf1\s*tv\b|\bf1\s*live\b',
    caseSensitive: false,
  );

  /// 已知长期断链的台标镜像域名与无视频轨/失效代理域名。
  static const List<String> _brokenLogoHosts = ['livecdn.zbds.org'];
  static const List<String> _blockedStreamHosts = [
    'live.xmcdn.com', // 喜马拉雅纯音频广播流，无视频画面
    'cdn.qd.je', // 已知长期 502 代理
    '163189.xyz', // 已知长期 502 代理
    'cdn.iptv8k.top', // 已知长期失效代理
  ];

  /// 实测高吞吐、低延迟（国内直连）线路路径特征，用于在首次测速前优先排序。
  static bool isPreferredDomesticFastLine(String url) {
    final lower = url.toLowerCase();
    if (LivePlaylistParser.isIpv6Url(url)) return false;
    return lower.contains('/newlive/live/') ||
        lower.contains('/tsfile/live/') ||
        lower.contains('/live/bfgd/') ||
        lower.contains('tv.8610000.cn') ||
        lower.contains('xhyx.gz.cn') ||
        RegExp(
          r'^http://(?:110\.72\.|223\.112\.|58\.54\.|120\.76\.|120\.40\.|120\.238\.|183\.237\.|218\.13\.|61\.143\.|124\.228\.)',
        ).hasMatch(lower) ||
        LiveChannelNormalizer.isKnownFastCdn(url);
  }

  /// 匹配公开订阅条目是否为 F1 转播频道；非目标频道返回 null。
  static F1LiveChannelMeta? matchPresetChannel(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return null;
    if (name.contains('五星体育') || name.contains('上海五星')) {
      return _metaWxty;
    }
    if (_cctv5PlusRx.hasMatch(name)) {
      return _metaCctv5Plus;
    }
    if (_cctv5Rx.hasMatch(name) && !name.contains('5+')) {
      return _metaCctv5;
    }
    if (name.contains('广东体育')) {
      return _metaGdty;
    }
    if (name.contains('劲爆体育')) {
      return _metaJbty;
    }
    if (name.contains('爱尔达') ||
        name.contains('愛爾達') ||
        name.toLowerCase().contains('elta')) {
      return _metaElta;
    }
    if (name.contains('纬来体育') || name.contains('緯來體育')) {
      return _metaVlty;
    }
    if (_skyF1Rx.hasMatch(name)) {
      return _metaSkyF1;
    }
    if (_daznOrF1Rx.hasMatch(name)) {
      return _metaDaznF1;
    }
    return null;
  }

  static bool _isUsableLogoUrl(String url) {
    if (url.isEmpty) return false;
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host.isNotEmpty && !_brokenLogoHosts.any(host.contains);
  }

  static String _sanitizeStreamUrl(String rawUrl) {
    var cleaned = rawUrl.trim();
    if (cleaned.contains('&amp;')) {
      cleaned = cleaned.replaceAll('&amp;', '&');
    }
    // 剔除 TXT 源附加的 `$说明` 后缀，避免请求 404。
    final dollar = cleaned.indexOf(r'$');
    if (dollar > 0) {
      cleaned = cleaned.substring(0, dollar).trim();
    }
    return cleaned;
  }

  static bool _isPlayablePublicUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return false;
    }
    final host = uri.host.toLowerCase();
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.')) {
      return false;
    }
    if (_blockedStreamHosts.any(host.contains)) {
      return false;
    }
    // 跳过明显无效的非 ASCII 裸中文路径（易在 Dart HttpClient/mpv 触发编码异常）
    if (url.codeUnits.any((c) => c > 127)) {
      return false;
    }
    return true;
  }

  /// 聚合多份 F1 订阅并按实测速度 / 国内直连优先级排优。
  static List<F1LiveBroadcaster> aggregate({
    required List<({LiveSubscription subscription, ParsedLivePlaylist playlist})>
    sources,
    required bool Function(String url) isCoolingDown,
    required int? Function(String url) latencyProvider,
    required int? Function(String url) throughputProvider,
    required String? Function(String channelId) pinnedLineProvider,
  }) {
    final buckets = <String, _F1ChannelBucket>{};

    for (final src in sources) {
      final sub = src.subscription;
      if (!sub.enabled) continue;
      for (final entry in src.playlist.entries) {
        final streamUrl = _sanitizeStreamUrl(entry.url);
        if (!_isPlayablePublicUrl(streamUrl)) continue;
        final isIpv6 = LivePlaylistParser.isIpv6Url(streamUrl);
        // 预置大源中剔除默认不可达的纯 IPv6 地址，避免普通 IPv4 宽带首播卡死；
        // 用户主动添加的自定义订阅允许保留 IPv6。
        if (sub.isPreset && isIpv6) continue;

        final matchedMeta = sub.isPreset
            ? matchPresetChannel(entry.name)
            : null;
        F1LiveChannelMeta meta;
        var isCustom = !sub.isPreset;
        if (matchedMeta != null) {
          meta = matchedMeta;
        } else if (!sub.isPreset) {
          final cleanName = LiveChannelNormalizer.stripNoiseWords(entry.name);
          final customId =
              'f1-custom-${LiveStreamLine.computeId('${sub.id}:$cleanName')}';
          meta = F1LiveChannelMeta(
            channelId: customId,
            displayName: cleanName.isEmpty ? entry.name : cleanName,
            roleTag: '自定义 F1 直播源',
            regionLabel: sub.name,
            priority: 0,
            epgKey: entry.epgId.isNotEmpty ? entry.epgId : cleanName,
          );
          isCustom = true;
        } else {
          continue;
        }

        final bucket = buckets.putIfAbsent(
          meta.channelId,
          () => _F1ChannelBucket(
            meta: meta,
            isCustom: isCustom,
            logoUrl: _isUsableLogoUrl(entry.logoUrl)
                ? entry.logoUrl
                : meta.fallbackLogo,
            epgId: entry.epgId.isNotEmpty ? entry.epgId : meta.epgKey,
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

    final result = <F1LiveBroadcaster>[];
    for (final bucket in buckets.values) {
      if (bucket.lines.isEmpty) continue;
      final pinned = pinnedLineProvider(bucket.meta.channelId);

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
        F1LiveBroadcaster(
          channel: LiveChannel(
            id: bucket.meta.channelId,
            name: bucket.meta.displayName,
            group: 'F1 直播',
            logoUrl: bucket.logoUrl,
            epgId: bucket.epgId,
            lines: [for (final item in bucket.lines) item.line],
          ),
          roleTag: bucket.meta.roleTag,
          regionLabel: bucket.meta.regionLabel,
          priority: bucket.meta.priority,
          isCustom: bucket.isCustom,
        ),
      );
    }

    result.sort((a, b) {
      final pCmp = a.priority.compareTo(b.priority);
      if (pCmp != 0) return pCmp;
      return b.channel.lines.length.compareTo(a.channel.lines.length);
    });
    return result;
  }
}

class _F1ChannelBucket {
  _F1ChannelBucket({
    required this.meta,
    required this.isCustom,
    required this.logoUrl,
    required this.epgId,
  });

  final F1LiveChannelMeta meta;
  final bool isCustom;
  String logoUrl;
  final String epgId;
  final Set<String> seenUrls = {};
  final List<({int priority, LiveStreamLine line})> lines = [];
}
