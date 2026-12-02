import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/services/update/update_download_source.dart';
import 'package:kazumi/services/update/update_downloader.dart';

class ParsedRemoteRelease {
  const ParsedRemoteRelease({
    required this.source,
    required this.apiUrl,
    required this.version,
    required this.description,
    required this.releasePageUrl,
    required this.publishedAt,
    required this.assets,
  });

  final UpdateDownloadSource source;
  final String apiUrl;
  final String version;
  final String description;
  final String releasePageUrl;
  final String publishedAt;
  final List<Map<String, dynamic>> assets;

  ParsedRemoteRelease copyWith({
    UpdateDownloadSource? source,
    String? apiUrl,
    String? version,
    String? description,
    String? releasePageUrl,
    String? publishedAt,
    List<Map<String, dynamic>>? assets,
  }) {
    return ParsedRemoteRelease(
      source: source ?? this.source,
      apiUrl: apiUrl ?? this.apiUrl,
      version: version ?? this.version,
      description: description ?? this.description,
      releasePageUrl: releasePageUrl ?? this.releasePageUrl,
      publishedAt: publishedAt ?? this.publishedAt,
      assets: assets ?? this.assets,
    );
  }
}

class ParsedGithubWebRelease {
  const ParsedGithubWebRelease({
    required this.release,
    required this.expandedAssetsUrl,
  });

  final ParsedRemoteRelease release;
  final String expandedAssetsUrl;
}

String _asTrimmedString(Object? value) => value is String ? value.trim() : '';

String _resolveRelativeUrl(String baseUrl, String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null) return '';
  if (parsed.hasScheme) {
    final scheme = parsed.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') ? trimmed : '';
  }
  final base = Uri.tryParse(baseUrl);
  if (base == null || !base.hasAuthority) return '';
  return base.resolveUri(parsed).toString();
}

String _extractTagFromReleasePath(String pathOrUrl) {
  final match = RegExp(
    r'/releases/tag/([^/?#]+)',
    caseSensitive: false,
  ).firstMatch(pathOrUrl);
  if (match == null) return '';
  return Uri.decodeComponent(match.group(1)!).trim();
}

String _extractTagFromExpandedAssetsUrl(String url) {
  final match = RegExp(
    r'/releases/expanded_assets/([^/?#]+)',
    caseSensitive: false,
  ).firstMatch(url);
  if (match == null) return '';
  return Uri.decodeComponent(match.group(1)!).trim();
}

String _extractFileNameFromUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.pathSegments.isEmpty) return '';
  final last = uri.pathSegments.last.trim();
  return last;
}

String _normalizePublishedDate(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (DateTime.tryParse(trimmed) != null) {
    return trimmed;
  }
  // 兼容类似 "2026-12-02 00:11:03 +0800" 或 "2026-12-02 06:12"
  final withOffset = RegExp(
    r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}(?::\d{2})?)\s*([+-]\d{2}):?(\d{2})$',
  ).firstMatch(trimmed);
  if (withOffset != null) {
    final date = withOffset.group(1)!;
    final time = withOffset.group(2)!;
    final normalizedTime = time.length == 5 ? '$time:00' : time;
    return '${date}T$normalizedTime${withOffset.group(3)}:${withOffset.group(4)}';
  }
  final plainDateTime = RegExp(
    r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}(?::\d{2})?)$',
  ).firstMatch(trimmed);
  if (plainDateTime != null) {
    final date = plainDateTime.group(1)!;
    final time = plainDateTime.group(2)!;
    final normalizedTime = time.length == 5 ? '$time:00' : time;
    return '${date}T$normalizedTime';
  }
  final dateOnly = RegExp(r'\b(\d{4}-\d{2}-\d{2})\b').firstMatch(trimmed);
  if (dateOnly != null) {
    return dateOnly.group(1)!;
  }
  return trimmed;
}

UpdateDownloadSource _detectSource(String requestUrl, String releasePageUrl) {
  var source = detectUpdateSourceFromUrl(requestUrl);
  if (source == UpdateDownloadSource.mirror && releasePageUrl.isNotEmpty) {
    final pageSource = detectUpdateSourceFromUrl(releasePageUrl);
    if (pageSource != UpdateDownloadSource.mirror) {
      source = pageSource;
    }
  }
  return source;
}

/// 解析标准 Release JSON（GitHub API / Gitee OpenAPI v5）、
/// Gitee 网页版 JSON（`Accept: application/json`）以及 Gitee 网页版 HTML。
ParsedRemoteRelease parseReleasePayload(
  String raw, {
  required String requestUrl,
  String? canonicalUpdateUrl,
}) {
  final effectiveUrl = canonicalUpdateUrl?.trim().isNotEmpty == true
      ? canonicalUpdateUrl!.trim()
      : requestUrl.trim();
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('更新响应为空');
  }

  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    final decoded = json.decode(trimmed);
    if (decoded is! Map) {
      throw const FormatException('Invalid update response');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (_asTrimmedString(map['tag_name']).isNotEmpty) {
      return _parseStandardReleaseJson(
        map,
        requestUrl: requestUrl,
        canonicalUpdateUrl: effectiveUrl,
      );
    }
    if (map['release'] is Map) {
      return _parseGiteeWebReleaseJson(
        map,
        requestUrl: requestUrl,
        canonicalUpdateUrl: effectiveUrl,
      );
    }
    throw const FormatException('无效的响应数据');
  }

  if (isGiteeUpdateUrl(requestUrl) || isGiteeUpdateUrl(effectiveUrl)) {
    return parseGiteeWebReleaseHtml(
      trimmed,
      requestUrl: requestUrl,
      canonicalUpdateUrl: effectiveUrl,
    );
  }

  throw const FormatException('无效的响应数据');
}

ParsedRemoteRelease _parseStandardReleaseJson(
  Map<String, dynamic> map, {
  required String requestUrl,
  required String canonicalUpdateUrl,
}) {
  final remoteVersion = _asTrimmedString(map['tag_name']);
  if (remoteVersion.isEmpty) {
    throw const FormatException('无效的响应数据');
  }

  final rawHtmlUrl = _asTrimmedString(map['html_url']);
  final releasePageUrl = rawHtmlUrl.isNotEmpty
      ? rawHtmlUrl
      : ApiEndpoints.deriveReleasePageUrl(
          canonicalUpdateUrl,
          tagName: remoteVersion,
        );
  final rawPublishedAt = _asTrimmedString(map['published_at']);
  final publishedAt = rawPublishedAt.isNotEmpty
      ? rawPublishedAt
      : _asTrimmedString(map['created_at']);

  final rawAssets = map['assets'] is List ? map['assets'] as List : const [];
  final assets = <Map<String, dynamic>>[
    for (final item in rawAssets)
      if (item is Map) Map<String, dynamic>.from(item),
  ];

  final source = _detectSource(canonicalUpdateUrl, releasePageUrl);
  return ParsedRemoteRelease(
    source: source,
    apiUrl: requestUrl,
    version: remoteVersion,
    description: (map['body'] as String?) ?? '',
    releasePageUrl: releasePageUrl,
    publishedAt: publishedAt,
    assets: assets,
  );
}

ParsedRemoteRelease _parseGiteeWebReleaseJson(
  Map<String, dynamic> map, {
  required String requestUrl,
  required String canonicalUpdateUrl,
}) {
  final outer = Map<String, dynamic>.from(map['release'] as Map);
  final tagMap =
      outer['tag'] is Map ? Map<String, dynamic>.from(outer['tag'] as Map) : null;
  final inner = outer['release'] is Map
      ? Map<String, dynamic>.from(outer['release'] as Map)
      : outer;

  var remoteVersion = _asTrimmedString(tagMap?['name']);
  final rawPath = _asTrimmedString(inner['path']);
  if (remoteVersion.isEmpty && rawPath.isNotEmpty) {
    remoteVersion = _extractTagFromReleasePath(rawPath);
  }
  if (remoteVersion.isEmpty) {
    remoteVersion = _asTrimmedString(inner['tag_name']);
  }
  if (remoteVersion.isEmpty) {
    throw const FormatException('无效的 Gitee 发行版数据');
  }

  final baseOrigin = _originOrDefault(requestUrl, 'https://gitee.com');
  final releasePageUrl = rawPath.isNotEmpty
      ? _resolveRelativeUrl(baseOrigin, rawPath)
      : ApiEndpoints.deriveReleasePageUrl(
          canonicalUpdateUrl,
          tagName: remoteVersion,
        );

  final publishedAt = _normalizePublishedDate(
    _asTrimmedString(inner['created_at']).isNotEmpty
        ? _asTrimmedString(inner['created_at'])
        : _asTrimmedString(inner['published_at']),
  );
  final description = _asTrimmedString(inner['description']).isNotEmpty
      ? (inner['description'] as String)
      : ((inner['body'] as String?) ?? '');

  final rawAttachFiles = inner['attach_files'] is List
      ? inner['attach_files'] as List
      : const [];
  final assets = <Map<String, dynamic>>[];
  final seenNames = <String>{};
  for (final item in rawAttachFiles) {
    if (item is! Map) continue;
    final attach = Map<String, dynamic>.from(item);
    if (attach['censor_failed'] == true) continue;
    final cliUrl = _resolveRelativeUrl(
      baseOrigin,
      _asTrimmedString(attach['cli_download_url']),
    );
    final webDownloadUrl = _resolveRelativeUrl(
      baseOrigin,
      _asTrimmedString(attach['download_url']),
    );
    final downloadUrl = cliUrl.isNotEmpty ? cliUrl : webDownloadUrl;
    if (downloadUrl.isEmpty) continue;
    var name = _asTrimmedString(attach['name']);
    if (name.isEmpty) {
      name = _extractFileNameFromUrl(downloadUrl);
    }
    if (name.isEmpty || !seenNames.add(name.toLowerCase())) continue;
    assets.add({
      'name': name,
      'browser_download_url': downloadUrl,
    });
  }

  return ParsedRemoteRelease(
    source: UpdateDownloadSource.gitee,
    apiUrl: requestUrl,
    version: remoteVersion,
    description: description,
    releasePageUrl: releasePageUrl,
    publishedAt: publishedAt,
    assets: assets,
  );
}

/// 解析 Gitee 发行版 HTML 页面作为最终兜底。
ParsedRemoteRelease parseGiteeWebReleaseHtml(
  String htmlText, {
  required String requestUrl,
  String? canonicalUpdateUrl,
}) {
  final effectiveUrl = canonicalUpdateUrl?.trim().isNotEmpty == true
      ? canonicalUpdateUrl!.trim()
      : requestUrl.trim();
  final document = html_parser.parse(htmlText);
  final root = document.querySelector('.release-tag-item') ?? document.body;
  final baseOrigin = _originOrDefault(requestUrl, 'https://gitee.com');

  var remoteVersion = '';
  final tagElement = root?.querySelector('.tag-name');
  if (tagElement != null) {
    remoteVersion = _asTrimmedString(tagElement.attributes['data-tag-name']);
    if (remoteVersion.isEmpty) {
      remoteVersion = tagElement.text.trim();
    }
  }
  if (remoteVersion.isEmpty) {
    final titleHref =
        _asTrimmedString(root?.querySelector('a.title')?.attributes['href']);
    remoteVersion = _extractTagFromReleasePath(titleHref);
  }
  if (remoteVersion.isEmpty) {
    final ogUrl = _asTrimmedString(
      document.querySelector('meta[property="og:url"]')?.attributes['content'],
    );
    remoteVersion = _extractTagFromReleasePath(ogUrl);
  }
  if (remoteVersion.isEmpty) {
    throw const FormatException('无法从 Gitee 发行版页面解析版本号');
  }

  final rawTitleHref =
      _asTrimmedString(root?.querySelector('a.title')?.attributes['href']);
  final releasePageUrl = rawTitleHref.contains('/releases/tag/')
      ? _resolveRelativeUrl(baseOrigin, rawTitleHref)
      : ApiEndpoints.deriveReleasePageUrl(
          effectiveUrl,
          tagName: remoteVersion,
        );

  final timeElement = root?.querySelector('.release-time');
  final rawTime = _asTrimmedString(timeElement?.text).isNotEmpty
      ? _asTrimmedString(timeElement?.text)
      : _asTrimmedString(timeElement?.attributes['data-commit-date']);
  final publishedAt = _normalizePublishedDate(rawTime);

  var description = '';
  final markdownTextarea = root?.querySelector('textarea.content');
  if (markdownTextarea != null && markdownTextarea.text.trim().isNotEmpty) {
    description = markdownTextarea.text.trim();
  } else {
    final markdownBody = root?.querySelector('.markdown-body');
    if (markdownBody != null) {
      description = _extractReadableHtmlText(markdownBody);
    }
  }

  final assets = <Map<String, dynamic>>[];
  final seenNames = <String>{};
  final linkCandidates = root?.querySelectorAll('.releases-download-list a[href]');
  final links = (linkCandidates != null && linkCandidates.isNotEmpty)
      ? linkCandidates
      : (root?.querySelectorAll('a[href*="/releases/download/"]') ??
          const <dom.Element>[]);
  for (final anchor in links) {
    final href = _asTrimmedString(anchor.attributes['href']);
    if (href.isEmpty) continue;
    if (anchor.classes.contains('download-archive') ||
        href.contains('/archive/')) {
      continue;
    }
    if (!href.contains('/releases/download/') &&
        !href.contains('/attach_files/')) {
      continue;
    }
    final resolvedUrl = _resolveRelativeUrl(baseOrigin, href);
    if (resolvedUrl.isEmpty) continue;
    var name = _extractFileNameFromUrl(resolvedUrl);
    if (name.isEmpty) {
      name = anchor.text.trim();
    }
    if (name.isEmpty || !seenNames.add(name.toLowerCase())) continue;
    assets.add({
      'name': name,
      'browser_download_url': resolvedUrl,
    });
  }

  return ParsedRemoteRelease(
    source: UpdateDownloadSource.gitee,
    apiUrl: requestUrl,
    version: remoteVersion,
    description: description,
    releasePageUrl: releasePageUrl,
    publishedAt: publishedAt,
    assets: assets,
  );
}

/// 解析 GitHub 网页版 `/releases/latest` HTML 页面，并提取 `expanded_assets` 链接。
ParsedGithubWebRelease parseGithubWebReleaseHtml(
  String htmlText, {
  required String requestUrl,
  String? canonicalUpdateUrl,
}) {
  final effectiveUrl = canonicalUpdateUrl?.trim().isNotEmpty == true
      ? canonicalUpdateUrl!.trim()
      : requestUrl.trim();
  final document = html_parser.parse(htmlText);
  final baseOrigin = _originOrDefault(requestUrl, 'https://github.com');

  var expandedAssetsUrl = '';
  for (final fragment in document.querySelectorAll('include-fragment[src]')) {
    final src = _asTrimmedString(fragment.attributes['src']);
    if (src.contains('/releases/expanded_assets/')) {
      expandedAssetsUrl = _resolveRelativeUrl(baseOrigin, src);
      break;
    }
  }

  var remoteVersion = '';
  if (expandedAssetsUrl.isNotEmpty) {
    remoteVersion = _extractTagFromExpandedAssetsUrl(expandedAssetsUrl);
  }
  if (remoteVersion.isEmpty) {
    final ogUrl = _asTrimmedString(
      document.querySelector('meta[property="og:url"]')?.attributes['content'],
    );
    remoteVersion = _extractTagFromReleasePath(ogUrl);
  }
  if (remoteVersion.isEmpty) {
    for (final anchor in document.querySelectorAll('a[href*="/releases/tag/"]')) {
      final tag = _extractTagFromReleasePath(
        _asTrimmedString(anchor.attributes['href']),
      );
      if (tag.isNotEmpty) {
        remoteVersion = tag;
        break;
      }
    }
  }
  if (remoteVersion.isEmpty) {
    throw const FormatException('无法从 GitHub 发行版页面解析版本号');
  }

  if (expandedAssetsUrl.isEmpty) {
    final repo = ApiEndpoints.extractGithubReleaseRepo(effectiveUrl);
    if (repo != null) {
      expandedAssetsUrl =
          'https://github.com/${repo.$1}/${repo.$2}/releases/expanded_assets/'
          '${Uri.encodeComponent(remoteVersion)}';
    }
  }

  final releasePageUrl = ApiEndpoints.deriveReleasePageUrl(
    effectiveUrl,
    tagName: remoteVersion,
  );
  final publishedAt = _normalizePublishedDate(
    _asTrimmedString(
      document.querySelector('relative-time[datetime]')?.attributes['datetime'],
    ),
  );
  final bodyNode = document.querySelector('[data-test-selector="body-content"]') ??
      document.querySelector('.markdown-body');
  final description =
      bodyNode == null ? '' : _extractReadableHtmlText(bodyNode);

  return ParsedGithubWebRelease(
    release: ParsedRemoteRelease(
      source: UpdateDownloadSource.github,
      apiUrl: requestUrl,
      version: remoteVersion,
      description: description,
      releasePageUrl: releasePageUrl,
      publishedAt: publishedAt,
      assets: const [],
    ),
    expandedAssetsUrl: expandedAssetsUrl,
  );
}

/// 解析 GitHub `/releases/expanded_assets/<tag>` 片段中的所有附件下载链接。
List<Map<String, dynamic>> parseGithubExpandedAssetsHtml(
  String htmlText, {
  required String requestUrl,
}) {
  final document = html_parser.parse(htmlText);
  final baseOrigin = _originOrDefault(requestUrl, 'https://github.com');
  final assets = <Map<String, dynamic>>[];
  final seenNames = <String>{};

  for (final anchor in document.querySelectorAll('a[href*="/releases/download/"]')) {
    final href = _asTrimmedString(anchor.attributes['href']);
    if (href.isEmpty) continue;
    final resolvedUrl = _resolveRelativeUrl(baseOrigin, href);
    if (resolvedUrl.isEmpty) continue;
    final name = _extractFileNameFromUrl(resolvedUrl);
    if (name.isEmpty || !seenNames.add(name.toLowerCase())) continue;
    assets.add({
      'name': name,
      'browser_download_url': resolvedUrl,
    });
  }
  return assets;
}

String _originOrDefault(String url, String fallback) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
    return fallback;
  }
  return uri.origin;
}

String _extractReadableHtmlText(dom.Element root) {
  final buffer = StringBuffer();

  void walk(dom.Node node) {
    if (node is dom.Text) {
      buffer.write(node.text);
      return;
    }
    if (node is! dom.Element) return;
    final tag = node.localName?.toLowerCase() ?? '';
    if (tag == 'script' || tag == 'style' || tag == 'link') return;
    if (tag == 'br') {
      buffer.write('\n');
      return;
    }
    final isBlock = tag == 'p' ||
        tag == 'div' ||
        tag == 'section' ||
        tag == 'h1' ||
        tag == 'h2' ||
        tag == 'h3' ||
        tag == 'h4' ||
        tag == 'h5' ||
        tag == 'h6' ||
        tag == 'ul' ||
        tag == 'ol' ||
        tag == 'li' ||
        tag == 'pre';
    if (tag == 'li') {
      if (buffer.isNotEmpty && !buffer.toString().endsWith('\n')) {
        buffer.write('\n');
      }
      buffer.write('- ');
    } else if (isBlock &&
        buffer.isNotEmpty &&
        !buffer.toString().endsWith('\n')) {
      buffer.write('\n');
    }
    for (final child in node.nodes) {
      walk(child);
    }
    if (isBlock && !buffer.toString().endsWith('\n')) {
      buffer.write('\n');
    }
  }

  walk(root);
  return buffer
      .toString()
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
