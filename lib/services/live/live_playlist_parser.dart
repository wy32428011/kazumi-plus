import 'package:kazumi/modules/live/live_models.dart';

class ParsedLiveEntry {
  const ParsedLiveEntry({
    required this.name,
    required this.group,
    required this.url,
    this.logoUrl = '',
    this.epgId = '',
    this.headers = const {},
  });

  final String name;
  final String group;
  final String url;
  final String logoUrl;
  final String epgId;
  final Map<String, String> headers;
}

class ParsedLivePlaylist {
  const ParsedLivePlaylist({required this.entries, this.epgUrls = const []});

  final List<ParsedLiveEntry> entries;
  final List<String> epgUrls;
}

/// 纯 Dart 解析器：支持标准 M3U/M3U8（含 `#EXTVLCOPT`、`#KODIPROP` 与 `|User-Agent=` 尾标）
/// 以及 TVBox / 电视壳子常用的 `分组,#genre#` + `频道名,URL1#URL2` TXT 格式。
class LivePlaylistParser {
  LivePlaylistParser._();

  static final RegExp _epgAttrRx = RegExp(
    r'(?:x-tvg-url|url-tvg)\s*=\s*"([^"]+)"',
    caseSensitive: false,
  );
  static final RegExp _extinfAttrRx = RegExp(
    r'([a-zA-Z0-9_-]+)\s*=\s*"([^"]*)"',
  );
  static final RegExp _urlSplitRx = RegExp(
    r'#(?=(?:https?|rtmp|rtsp|rtp|udp)://)',
    caseSensitive: false,
  );
  static final RegExp _ipv6HostRx = RegExp(
    r'^https?://\[[0-9a-fA-F:]+\]',
    caseSensitive: false,
  );

  static bool isIpv6Url(String url) {
    if (_ipv6HostRx.hasMatch(url)) return true;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.contains(':');
  }

  static bool isSupportedStreamUrl(String url, {bool includeMulticast = false}) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' ||
        scheme == 'https' ||
        scheme == 'rtmp' ||
        scheme == 'rtsp') {
      return uri.host.isNotEmpty;
    }
    if (includeMulticast && (scheme == 'rtp' || scheme == 'udp')) {
      return uri.host.isNotEmpty;
    }
    return false;
  }

  static ParsedLivePlaylist parse(
    String content, {
    LivePlaylistFormat format = LivePlaylistFormat.auto,
    bool includeMulticast = false,
  }) {
    final normalized = content.replaceFirst('\uFEFF', '');
    final lines = normalized.split(RegExp(r'\r?\n'));

    final resolvedFormat = switch (format) {
      LivePlaylistFormat.m3u => LivePlaylistFormat.m3u,
      LivePlaylistFormat.txt => LivePlaylistFormat.txt,
      LivePlaylistFormat.auto => _detectFormat(lines),
    };

    return resolvedFormat == LivePlaylistFormat.m3u
        ? _parseM3u(lines, includeMulticast: includeMulticast)
        : _parseTxt(lines, includeMulticast: includeMulticast);
  }

  static LivePlaylistFormat _detectFormat(List<String> lines) {
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTM3U') || line.startsWith('#EXTINF')) {
        return LivePlaylistFormat.m3u;
      }
      if (line.contains(',#genre#')) {
        return LivePlaylistFormat.txt;
      }
    }
    return LivePlaylistFormat.txt;
  }

  static ParsedLivePlaylist _parseM3u(
    List<String> lines, {
    required bool includeMulticast,
  }) {
    final entries = <ParsedLiveEntry>[];
    final epgUrls = <String>[];

    String? pendingName;
    String pendingGroup = '';
    String pendingLogo = '';
    String pendingEpgId = '';
    final pendingHeaders = <String, String>{};

    void resetPending() {
      pendingName = null;
      pendingGroup = '';
      pendingLogo = '';
      pendingEpgId = '';
      pendingHeaders.clear();
    }

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTM3U')) {
        final match = _epgAttrRx.firstMatch(line);
        if (match != null) {
          for (final item in (match.group(1) ?? '').split(',')) {
            final u = item.trim();
            if (u.startsWith('http://') || u.startsWith('https://')) {
              epgUrls.add(u);
            }
          }
        }
        continue;
      }

      if (line.startsWith('#EXTINF')) {
        resetPending();
        final commaIdx = _findExtinfTitleComma(line);
        final metaPart = commaIdx >= 0 ? line.substring(0, commaIdx) : line;
        final titlePart = commaIdx >= 0
            ? line.substring(commaIdx + 1).trim()
            : '';

        final attrs = <String, String>{};
        for (final m in _extinfAttrRx.allMatches(metaPart)) {
          final key = m.group(1)?.toLowerCase() ?? '';
          final val = m.group(2)?.trim() ?? '';
          if (key.isNotEmpty && val.isNotEmpty) {
            attrs[key] = val;
          }
        }

        pendingGroup = attrs['group-title'] ?? '';
        pendingLogo = attrs['tvg-logo'] ?? '';
        final tvgName = attrs['tvg-name'] ?? '';
        final tvgId = attrs['tvg-id'] ?? '';
        pendingName = titlePart.isNotEmpty ? titlePart : tvgName;
        pendingEpgId = tvgId.isNotEmpty ? tvgId : tvgName;

        if (attrs['http-user-agent'] case final ua?) {
          pendingHeaders['User-Agent'] = ua;
        }
        if (attrs['http-referrer'] case final ref?) {
          pendingHeaders['Referer'] = ref;
        }
        if (attrs['http-origin'] case final origin?) {
          pendingHeaders['Origin'] = origin;
        }
        continue;
      }

      if (line.startsWith('#EXTGRP:')) {
        if (pendingName != null && pendingGroup.isEmpty) {
          pendingGroup = line.substring('#EXTGRP:'.length).trim();
        }
        continue;
      }

      if (line.startsWith('#EXTVLCOPT:')) {
        final opt = line.substring('#EXTVLCOPT:'.length).trim();
        final eq = opt.indexOf('=');
        if (eq > 0) {
          final k = opt.substring(0, eq).trim().toLowerCase();
          final v = opt.substring(eq + 1).trim();
          if (v.isNotEmpty) {
            if (k == 'http-user-agent') {
              pendingHeaders['User-Agent'] = v;
            } else if (k == 'http-referrer') {
              pendingHeaders['Referer'] = v;
            } else if (k == 'http-origin') {
              pendingHeaders['Origin'] = v;
            }
          }
        }
        continue;
      }

      if (line.startsWith('#KODIPROP:')) {
        final prop = line.substring('#KODIPROP:'.length).trim();
        final eq = prop.indexOf('=');
        if (eq > 0) {
          final k = prop.substring(0, eq).trim().toLowerCase();
          final v = prop.substring(eq + 1).trim();
          if (k == 'inputstream.adaptive.stream_headers' && v.isNotEmpty) {
            _mergeQueryHeaders(v, pendingHeaders);
          }
        }
        continue;
      }

      if (line.startsWith('#')) {
        continue;
      }

      final title = pendingName;
      if (title != null && title.isNotEmpty) {
        final (cleanUrl, inlineHeaders) = _splitInlineHeaders(line);
        if (isSupportedStreamUrl(
          cleanUrl,
          includeMulticast: includeMulticast,
        )) {
          final mergedHeaders = <String, String>{
            ...pendingHeaders,
            ...inlineHeaders,
          };
          entries.add(
            ParsedLiveEntry(
              name: title,
              group: pendingGroup,
              url: cleanUrl,
              logoUrl: pendingLogo,
              epgId: pendingEpgId.isNotEmpty ? pendingEpgId : title,
              headers: Map<String, String>.unmodifiable(mergedHeaders),
            ),
          );
        }
      }
      resetPending();
    }

    return ParsedLivePlaylist(
      entries: entries,
      epgUrls: epgUrls.toSet().toList(growable: false),
    );
  }

  static ParsedLivePlaylist _parseTxt(
    List<String> lines, {
    required bool includeMulticast,
  }) {
    final entries = <ParsedLiveEntry>[];
    var currentGroup = '';

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
        continue;
      }

      final commaIdx = line.indexOf(',');
      if (commaIdx <= 0) continue;

      final left = line.substring(0, commaIdx).trim();
      final right = line.substring(commaIdx + 1).trim();
      if (left.isEmpty || right.isEmpty) continue;

      if (right.toLowerCase() == '#genre#') {
        currentGroup = left;
        continue;
      }

      for (final part in right.split(_urlSplitRx)) {
        final rawUrl = part.trim();
        if (rawUrl.isEmpty) continue;
        final (cleanUrl, inlineHeaders) = _splitInlineHeaders(rawUrl);
        if (!isSupportedStreamUrl(
          cleanUrl,
          includeMulticast: includeMulticast,
        )) {
          continue;
        }
        entries.add(
          ParsedLiveEntry(
            name: left,
            group: currentGroup,
            url: cleanUrl,
            epgId: left,
            headers: Map<String, String>.unmodifiable(inlineHeaders),
          ),
        );
      }
    }

    return ParsedLivePlaylist(entries: entries);
  }

  /// 跳过 `#EXTINF` 引号内的逗号，精准定位末尾频道名称分隔符。
  static int _findExtinfTitleComma(String line) {
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line.codeUnitAt(i);
      if (ch == 0x22 /* " */) {
        inQuotes = !inQuotes;
      } else if (ch == 0x2C /* , */ && !inQuotes) {
        return i;
      }
    }
    return -1;
  }

  static (String, Map<String, String>) _splitInlineHeaders(String rawUrl) {
    final pipeIdx = rawUrl.indexOf('|');
    if (pipeIdx <= 0) {
      return (rawUrl, const {});
    }
    final cleanUrl = rawUrl.substring(0, pipeIdx).trim();
    final tail = rawUrl.substring(pipeIdx + 1).trim();
    final headers = <String, String>{};
    _mergeQueryHeaders(tail, headers);
    return (cleanUrl, headers);
  }

  static void _mergeQueryHeaders(String raw, Map<String, String> target) {
    for (final pair in raw.split('&')) {
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      final k = pair.substring(0, eq).trim();
      final v = Uri.decodeComponent(pair.substring(eq + 1).trim());
      if (v.isEmpty) continue;
      final lower = k.toLowerCase();
      if (lower == 'user-agent') {
        target['User-Agent'] = v;
      } else if (lower == 'referer' || lower == 'referrer') {
        target['Referer'] = v;
      } else if (lower == 'origin') {
        target['Origin'] = v;
      } else {
        target[k] = v;
      }
    }
  }

  /// 合并直播播放请求头：补齐默认 `User-Agent`，并在存在 `Referer` 且缺少 `Origin`
  /// 时自动派生标准 `Origin: scheme://host[:port]`（兼容强校验 Origin 的海外 HLS CDN）。
  static Map<String, String> buildPlaybackHeaders(
    Map<String, String> raw, {
    required String fallbackUserAgent,
  }) {
    final merged = <String, String>{};
    var hasUserAgent = false;
    var hasOrigin = false;
    String? referer;

    raw.forEach((k, v) {
      final key = k.trim();
      final val = v.trim();
      if (key.isEmpty || val.isEmpty) return;
      final lower = key.toLowerCase();
      if (lower == 'user-agent') {
        hasUserAgent = true;
        merged['User-Agent'] = val;
      } else if (lower == 'referer' || lower == 'referrer') {
        referer = val;
        merged['Referer'] = val;
      } else if (lower == 'origin') {
        hasOrigin = true;
        merged['Origin'] = val;
      } else {
        merged[key] = val;
      }
    });

    if (!hasUserAgent && fallbackUserAgent.trim().isNotEmpty) {
      merged['User-Agent'] = fallbackUserAgent;
    }

    if (!hasOrigin && referer != null) {
      final refUri = Uri.tryParse(referer!);
      if (refUri != null &&
          (refUri.scheme == 'http' || refUri.scheme == 'https') &&
          refUri.host.isNotEmpty) {
        final isDefaultPort =
            !refUri.hasPort ||
            (refUri.scheme == 'http' && refUri.port == 80) ||
            (refUri.scheme == 'https' && refUri.port == 443);
        final hostDisplay =
            refUri.host.contains(':') && !refUri.host.startsWith('[')
                ? '[${refUri.host}]'
                : refUri.host;
        merged['Origin'] =
            isDefaultPort
                ? '${refUri.scheme}://$hostDisplay'
                : '${refUri.scheme}://$hostDisplay:${refUri.port}';
      }
    }

    return merged;
  }
}
