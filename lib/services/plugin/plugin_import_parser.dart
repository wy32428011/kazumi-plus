import 'dart:convert';

import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/utils/encoding.dart';

class PluginImportParseResult {
  const PluginImportParseResult({
    required this.plugins,
    required this.failures,
    required this.duplicateCount,
  });

  final List<Plugin> plugins;
  final List<String> failures;
  final int duplicateCount;

  int get failureCount => failures.length;
}

class PluginImportParser {
  const PluginImportParser._();

  static final RegExp _ruleLinkPayloadPrefixPattern = RegExp(
    r'^[A-Za-z0-9+/_=%\-\s]+',
  );
  static final RegExp _whitespacePattern = RegExp(r'\s+');

  static PluginImportParseResult parse(String input) {
    final value = input.trim();
    if (value.isEmpty) {
      return const PluginImportParseResult(
        plugins: [],
        failures: ['导入内容为空'],
        duplicateCount: 0,
      );
    }

    final parsed = <Plugin>[];
    final failures = <String>[];
    Object? jsonValue;
    var decodedAsJson = false;
    try {
      jsonValue = json.decode(value);
      decodedAsJson = true;
    } on FormatException {
      // Share links and text files are parsed below.
    }

    if (decodedAsJson) {
      if (jsonValue is Map && jsonValue['mediaSources'] is List) {
        final sources = jsonValue['mediaSources'] as List;
        for (var index = 0; index < sources.length; index++) {
          _parseAnimekoSource(sources[index], index + 1, parsed, failures);
        }
      } else if (jsonValue is List) {
        for (var index = 0; index < jsonValue.length; index++) {
          final item = jsonValue[index];
          if (item is Map &&
              item.containsKey('factoryId') &&
              item['arguments'] is Map) {
            _parseAnimekoSource(item, index + 1, parsed, failures);
          } else {
            _parseEntry(item, index + 1, parsed, failures);
          }
        }
      } else {
        _parseEntry(jsonValue, 1, parsed, failures);
      }
    } else {
      final segments = findKazumiRuleLinkSegments(value).toList();
      if (segments.isEmpty) {
        failures.add('未找到有效的 JSON 或 kazumi:// 规则链接');
      } else {
        for (var index = 0; index < segments.length; index++) {
          final segment = segments[index];
          _parseRuleLinkSegment(
            segment.scheme,
            segment.rawPayload,
            index + 1,
            parsed,
            failures,
          );
        }
      }
    }

    final uniquePlugins = <String, Plugin>{};
    var duplicateCount = 0;
    for (final plugin in parsed) {
      final key = pluginIdentityKey(plugin);
      if (uniquePlugins.containsKey(key)) {
        duplicateCount++;
      }
      uniquePlugins[key] = plugin;
    }

    return PluginImportParseResult(
      plugins: List.unmodifiable(uniquePlugins.values),
      failures: List.unmodifiable(failures),
      duplicateCount: duplicateCount,
    );
  }

  static void _parseAnimekoSource(
    Object? rawSource,
    int index,
    List<Plugin> plugins,
    List<String> failures,
  ) {
    try {
      if (rawSource is! Map) {
        throw const FormatException('Animeko 数据源项必须是 JSON object');
      }
      final factoryId = (rawSource['factoryId'] ?? '').toString().trim();
      final args = rawSource['arguments'];
      if (args is! Map) {
        throw const FormatException('缺少 arguments 字段');
      }
      final name = (args['name'] ?? '').toString().trim();
      if (name.isEmpty) {
        throw const FormatException('Animeko 数据源名称不能为空');
      }
      final searchConfig = args['searchConfig'] is Map
          ? Map<String, dynamic>.from(args['searchConfig'] as Map)
          : const <String, dynamic>{};

      final Map<String, dynamic> converted;
      if (factoryId == 'json-api') {
        converted = _convertAnimekoJsonApi(
          rawSource,
          name,
          searchConfig,
        );
      } else {
        converted = _convertAnimekoWebSelector(
          rawSource,
          name,
          searchConfig,
        );
      }

      _parseEntry(converted, index, plugins, failures);
    } catch (error) {
      failures.add('第 $index 条 (Animeko)：$error');
    }
  }

  static Map<String, dynamic> _convertAnimekoJsonApi(
    Map rawSource,
    String name,
    Map<String, dynamic> searchConfig,
  ) {
    final search = searchConfig['search'] is Map
        ? Map<String, dynamic>.from(searchConfig['search'] as Map)
        : const <String, dynamic>{};
    final searchReq = search['request'] is Map
        ? Map<String, dynamic>.from(search['request'] as Map)
        : const <String, dynamic>{};
    final subject = searchConfig['subject'] is Map
        ? Map<String, dynamic>.from(searchConfig['subject'] as Map)
        : const <String, dynamic>{};
    final subjectReq = subject['request'] is Map
        ? Map<String, dynamic>.from(subject['request'] as Map)
        : const <String, dynamic>{};

    final rawBaseUrl = (searchConfig['baseUrl'] ?? '').toString().trim();
    final searchUrl = (searchReq['url'] ?? '')
        .toString()
        .replaceAll('{keyword}', '@keyword')
        .replaceAll('{page}', '1')
        .replaceAll('{pageSize}', (search['pageSize'] ?? 20).toString());
    final baseUrl = _deriveBaseUrl(rawBaseUrl, searchUrl);
    final usePost = (searchReq['method'] ?? 'GET')
            .toString()
            .trim()
            .toUpperCase() ==
        'POST';
    final play = searchConfig['play'] is Map
        ? Map<String, dynamic>.from(searchConfig['play'] as Map)
        : const <String, dynamic>{};

    return {
      'api': '1',
      'type': 'anime',
      'name': name,
      'version': '1.0.0',
      'muliSources': true,
      'useWebview': true,
      'useNativePlayer': true,
      'usePost': usePost,
      'userAgent': (searchConfig['userAgent'] ?? '').toString(),
      'baseURL': baseUrl,
      'searchURL': searchUrl,
      'searchList': (search['selectItems'] ?? r'$[*]').toString(),
      'searchName': (search['selectName'] ?? r'$.title').toString(),
      'searchResult': (search['selectId'] ?? r'$.id').toString(),
      'chapterRoads': (subject['channelFormatGrouped'] is Map
              ? (subject['channelFormatGrouped'] as Map)['selectChannels']
              : '')
          .toString(),
      'chapterResult': (subject['episodes'] is Map
              ? (subject['episodes'] as Map)['selectEpisodes']
              : '')
          .toString(),
      'referer': (play['referer'] ?? baseUrl).toString(),
      'enabled': true,
      if (subjectReq.isNotEmpty) 'chapterURL': (subjectReq['url'] ?? '').toString(),
    };
  }

  static Map<String, dynamic> _convertAnimekoWebSelector(
    Map rawSource,
    String name,
    Map<String, dynamic> searchConfig,
  ) {
    final rawSearchUrl = (searchConfig['searchUrl'] ?? '').toString().trim();
    final searchUrl = rawSearchUrl.replaceAll('{keyword}', '@keyword');
    final rawBaseUrl = (searchConfig['rawBaseUrl'] ?? '').toString().trim();
    final baseUrl = _deriveBaseUrl(rawBaseUrl, rawSearchUrl);

    final matchVideo = searchConfig['matchVideo'] is Map
        ? Map<String, dynamic>.from(searchConfig['matchVideo'] as Map)
        : const <String, dynamic>{};
    final addHeaders = matchVideo['addHeadersToVideo'] is Map
        ? Map<String, dynamic>.from(matchVideo['addHeadersToVideo'] as Map)
        : const <String, dynamic>{};

    final subjectFormat = (searchConfig['subjectFormatId'] ?? '').toString();
    String searchList = '';
    String searchName = '.';
    String searchResult = '.';

    if (subjectFormat == 'a' && searchConfig['selectorSubjectFormatA'] is Map) {
      final selA = searchConfig['selectorSubjectFormatA'] as Map;
      searchList = _cssToXPath((selA['selectLists'] ?? '').toString());
    } else if (subjectFormat == 'indexed' &&
        searchConfig['selectorSubjectFormatIndexed'] is Map) {
      final selIdx = searchConfig['selectorSubjectFormatIndexed'] as Map;
      searchList = _cssToXPath((selIdx['selectLinks'] ?? '').toString());
      final nameXPath = _cssToXPath((selIdx['selectNames'] ?? '').toString());
      if (nameXPath.isNotEmpty) searchName = nameXPath;
    } else if (subjectFormat == 'json-path-indexed' &&
        searchConfig['selectorSubjectFormatJsonPathIndexed'] is Map) {
      final selJp = searchConfig['selectorSubjectFormatJsonPathIndexed'] as Map;
      searchList = (selJp['selectLinks'] ?? '').toString();
      searchName = (selJp['selectNames'] ?? '').toString();
    }

    String chapterRoads = '';
    String chapterResult = '';
    final channelFormat = (searchConfig['channelFormatId'] ?? '').toString();
    if (channelFormat == 'index-grouped' &&
        searchConfig['selectorChannelFormatFlattened'] is Map) {
      final ch = searchConfig['selectorChannelFormatFlattened'] as Map;
      chapterRoads =
          _cssToXPath((ch['selectEpisodeLists'] ?? '').toString());
      final epSel = (ch['selectEpisodesFromList'] ?? 'a').toString();
      chapterResult = _cssToXPath(epSel, relative: true);
    } else if (searchConfig['selectorChannelFormatNoChannel'] is Map) {
      final ch = searchConfig['selectorChannelFormatNoChannel'] as Map;
      final epSel = (ch['selectEpisodes'] ?? 'a').toString();
      chapterRoads = _cssToXPath(epSel);
      chapterResult = '.';
    }

    return {
      'api': '1',
      'type': 'anime',
      'name': name,
      'version': '1.0.0',
      'muliSources': true,
      'useWebview': true,
      'useNativePlayer': true,
      'usePost': false,
      'userAgent': (addHeaders['userAgent'] ?? searchConfig['userAgent'] ?? '')
          .toString(),
      'referer': (addHeaders['referer'] ?? baseUrl).toString(),
      'baseURL': baseUrl,
      'searchURL': searchUrl,
      'searchList': searchList,
      'searchName': searchName,
      'searchResult': searchResult,
      'chapterRoads': chapterRoads,
      'chapterResult': chapterResult,
      'enabled': true,
    };
  }

  static String _deriveBaseUrl(String rawBaseUrl, String fallbackUrl) {
    if (rawBaseUrl.isNotEmpty) {
      return rawBaseUrl.endsWith('/') ? rawBaseUrl : '$rawBaseUrl/';
    }
    final uri = Uri.tryParse(fallbackUrl);
    if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
      return '${uri.scheme}://${uri.authority}/';
    }
    return fallbackUrl;
  }

  /// 轻量 CSS 选择器转 XPath，用于兼容导入 Animeko web-selector 规则。
  static String _cssToXPath(String css, {bool relative = false}) {
    final trimmed = css.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('//') || trimmed.startsWith('.//')) return trimmed;

    final prefix = relative ? './/' : '//';
    final parts = trimmed.split(RegExp(r'\s+'));
    final buffer = StringBuffer();
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i].trim();
      if (part.isEmpty) continue;
      if (part == '>') {
        buffer.write('/');
        continue;
      }
      if (i > 0 && parts[i - 1] != '>') {
        buffer.write('//');
      } else if (i == 0) {
        buffer.write(prefix);
      }
      buffer.write(_convertSimpleCssToken(part));
    }
    return buffer.toString();
  }

  static String _convertSimpleCssToken(String token) {
    var remaining = token;
    String tag = '*';
    final tagMatch = RegExp(r'^[a-zA-Z][a-zA-Z0-9]*').firstMatch(remaining);
    if (tagMatch != null) {
      tag = tagMatch.group(0)!;
      remaining = remaining.substring(tag.length);
    }

    final predicates = <String>[];
    final idMatches = RegExp(r'#([a-zA-Z0-9_-]+)').allMatches(remaining);
    for (final m in idMatches) {
      predicates.add('@id="${m.group(1)}"');
    }
    final classMatches = RegExp(r'\.([a-zA-Z0-9_-]+)').allMatches(remaining);
    for (final m in classMatches) {
      predicates.add('contains(@class, "${m.group(1)}")');
    }
    final attrMatches = RegExp(r'\[([a-zA-Z0-9_-]+)(\^=|\*=|=)"?([^"\]]*)"?\]')
        .allMatches(remaining);
    for (final m in attrMatches) {
      final attr = m.group(1)!;
      final op = m.group(2)!;
      final val = m.group(3)!;
      if (op == '^=') {
        predicates.add('starts-with(@$attr, "$val")');
      } else if (op == '*=') {
        predicates.add('contains(@$attr, "$val")');
      } else {
        predicates.add('@$attr="$val"');
      }
    }

    if (predicates.isEmpty) return tag;
    return '$tag[${predicates.join(' and ')}]';
  }

  static void _parseRuleLinkSegment(
    String scheme,
    String rawPayload,
    int index,
    List<Plugin> plugins,
    List<String> failures,
  ) {
    try {
      final entry = _decodeRuleEntry(scheme, rawPayload);
      _parseEntry(entry, index, plugins, failures);
    } catch (error) {
      failures.add('第 $index 条：$error');
    }
  }

  static Map<String, dynamic> _decodeRuleEntry(
    String scheme,
    String rawPayload,
  ) {
    final payload = _ruleLinkPayloadPrefixPattern
        .firstMatch(rawPayload)
        ?.group(0)
        ?.trimRight();
    if (payload == null || payload.isEmpty) {
      throw const FormatException('Missing payload in Kazumi rule link');
    }

    final candidates = <String>[payload];
    final whitespaceMatches = _whitespacePattern.allMatches(payload).toList();
    for (final whitespaceMatch in whitespaceMatches.reversed) {
      final candidate = payload.substring(0, whitespaceMatch.start).trimRight();
      if (candidate.isNotEmpty && candidate != candidates.last) {
        candidates.add(candidate);
      }
    }

    FormatException? firstError;
    for (final candidate in candidates) {
      try {
        final decoded = json.decode(kazumiBase64ToJson('$scheme$candidate'));
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
        firstError ??= const FormatException('规则链接内容必须是 JSON object');
      } on FormatException catch (error) {
        firstError ??= error;
        // Try a shorter prefix in case prose follows the rule link.
      }
    }
    throw firstError ?? const FormatException('Invalid Kazumi rule link');
  }

  static void _parseEntry(
    Object? entry,
    int index,
    List<Plugin> plugins,
    List<String> failures,
  ) {
    try {
      late final Plugin plugin;
      if (entry is Map) {
        plugin = Plugin.fromJson(Map<String, dynamic>.from(entry));
      } else if (entry is String) {
        final decoded = json.decode(kazumiBase64ToJson(entry));
        if (decoded is! Map) {
          throw const FormatException('规则链接内容必须是 JSON object');
        }
        plugin = Plugin.fromJson(Map<String, dynamic>.from(decoded));
      } else {
        throw const FormatException('规则必须是 JSON object 或 kazumi:// 链接');
      }

      if (plugin.name.trim().isEmpty) {
        throw const FormatException('规则名称不能为空');
      }
      if (plugin.requiresNewerClient) {
        throw const FormatException('规则需要更高版本客户端');
      }
      plugin.validateCatalog();
      plugins.add(plugin);
    } catch (error) {
      failures.add('第 $index 条：$error');
    }
  }
}
