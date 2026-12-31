import 'package:dio/dio.dart';
import 'package:kazumi/modules/search/plugin_search_module.dart';
import 'package:kazumi/plugins/api_rule_config.dart';
import 'package:kazumi/plugins/catalog_rule_config.dart';
import 'package:kazumi/request/clients/plugin_site_client.dart';
import 'package:kazumi/request/core/network_exception.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/source_traffic_guard.dart';
import 'package:kazumi/services/plugin/api_rule_strategy.dart';
import 'package:kazumi/services/plugin/plugin_cookie_manager.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart';
import 'package:kazumi/services/plugin/xpath_rule_strategy.dart';

abstract interface class RuleRequestExecutor {
  Future<String> execute(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    CancelToken? cancelToken,
  });
}

class RuleEngine {
  RuleEngine({
    RuleRequestExecutor? requestExecutor,
    ApiRuleStrategy apiStrategy = const ApiRuleStrategy(),
    XPathRuleStrategy xpathStrategy = const XPathRuleStrategy(),
    bool logFailures = true,
  }) : _requestExecutor = requestExecutor ?? _DefaultRuleRequestExecutor(),
       _apiStrategy = apiStrategy,
       _xpathStrategy = xpathStrategy,
       _logFailures = logFailures;

  final RuleRequestExecutor _requestExecutor;
  final ApiRuleStrategy _apiStrategy;
  final XPathRuleStrategy _xpathStrategy;
  final bool _logFailures;

  static const int _maxTransientRetries = 2;
  static const List<Duration> _retryDelays = [
    Duration(milliseconds: 400),
    Duration(milliseconds: 900),
  ];

  /// 资料请求沿用规则请求执行器；API 与 XPath 仅在响应提取阶段分流。
  Future<String> requestCatalog(
    RuleExecutionConfig config,
    CatalogOperation operation,
    Map<String, Object?> variables, {
    required String phase,
    CancelToken? cancelToken,
  }) async {
    try {
      final request = _apiStrategy.prepareRequest(operation.request, variables);
      final raw = await _executeWithRetry(
        request,
        config,
        phase: phase,
        cancelToken: cancelToken,
      );
      if (config.antiCrawlerConfig.enabled &&
          _xpathStrategy.detectsCaptchaChallenge(
            raw,
            config.antiCrawlerConfig,
          )) {
        throw CaptchaRequiredException(config.pluginName);
      }
      return raw;
    } on CaptchaRequiredException {
      rethrow;
    } catch (error, stackTrace) {
      if (_isCancellation(error)) {
        rethrow;
      }
      if (_isCaptchaChallengeResponse(
        SearchErrorException(config.pluginName, cause: error),
        config,
        mode: operation.mode,
      )) {
        throw CaptchaRequiredException(config.pluginName);
      }
      _logFailure(config, phase, error, stackTrace);
      throw CatalogErrorException(config.pluginName, phase, cause: error);
    }
  }

  Future<RuleSearchTrace> search(
    RuleExecutionConfig config,
    String keyword, {
    CancelToken? cancelToken,
  }) async {
    late final PreparedRuleRequest request;
    try {
      request = config.searchMode == RuleMode.api
          ? _apiStrategy.prepareRequest(
              config.searchApiConfig.request,
              <String, Object?>{'keyword': keyword},
            )
          : _xpathStrategy.prepareSearchRequest(config, keyword);
    } catch (error, stackTrace) {
      _logFailure(config, 'search request preparation', error, stackTrace);
      throw SearchErrorException(config.pluginName, cause: error);
    }

    late final String raw;
    try {
      raw = await _executeRequest(
        request,
        config,
        phase: 'search request',
        wrapError: (error) =>
            SearchErrorException(config.pluginName, cause: error),
        cancelToken: cancelToken,
      );
    } on SearchErrorException catch (error) {
      if (_isCaptchaChallengeResponse(error, config)) {
        throw CaptchaRequiredException(config.pluginName);
      }
      rethrow;
    }
    try {
      final parsed = config.searchMode == RuleMode.api
          ? _apiStrategy.parseSearch(raw, config.searchApiConfig)
          : _xpathStrategy.parseSearch(raw, config);
      if (parsed.items.isEmpty) {
        throw NoResultException(config.pluginName);
      }
      _logDiagnostics(config, 'search', parsed.diagnostics);
      return RuleSearchTrace(
        rawResponse: raw,
        response: PluginSearchResponse(
          pluginName: config.pluginName,
          data: parsed.items,
        ),
        matchedFragments: parsed.matchedFragments,
        diagnostics: parsed.diagnostics,
      );
    } on CaptchaRequiredException {
      rethrow;
    } on NoResultException {
      rethrow;
    } catch (error, stackTrace) {
      if (_isCancellation(error)) rethrow;
      _logFailure(config, 'search response parsing', error, stackTrace);
      throw SearchErrorException(config.pluginName, cause: error);
    }
  }

  PluginSearchResponse? tryParseHarvestedSearch(
    RuleExecutionConfig config,
    String raw,
  ) {
    if (raw.trim().isEmpty) return null;
    if (config.searchMode == RuleMode.api || config.usePost) return null;
    try {
      final parsed = _xpathStrategy.parseSearch(raw, config);
      if (parsed.items.isEmpty) return null;
      _logDiagnostics(config, 'harvested search', parsed.diagnostics);
      return PluginSearchResponse(
        pluginName: config.pluginName,
        data: parsed.items,
      );
    } catch (error) {
      if (_logFailures) {
        KazumiLogger().i(
          'Plugin: ${config.pluginName} harvested page not parseable, '
          'falling back to re-search ($error)',
        );
      }
      return null;
    }
  }

  Future<RuleChapterTrace> queryChapters(
    RuleExecutionConfig config,
    String source, {
    CancelToken? cancelToken,
  }) async {
    late final PreparedRuleRequest request;
    try {
      request = config.chapterMode == RuleMode.api
          ? _apiStrategy.prepareRequest(
              config.chapterApiConfig.request,
              <String, Object?>{'source': source},
            )
          : _xpathStrategy.prepareChapterRequest(config, source);
    } catch (error, stackTrace) {
      _logFailure(config, 'chapter request preparation', error, stackTrace);
      throw ChapterErrorException(config.pluginName, cause: error);
    }

    final raw = await _executeRequest(
      request,
      config,
      phase: 'chapter request',
      wrapError: (error) =>
          ChapterErrorException(config.pluginName, cause: error),
      cancelToken: cancelToken,
    );
    try {
      final parsed = config.chapterMode == RuleMode.api
          ? _apiStrategy.parseChapters(
              raw,
              config.chapterApiConfig,
              source: source,
              baseUrl: config.baseUrl,
            )
          : _xpathStrategy.parseChapters(raw, config);
      if (parsed.roads.isEmpty) {
        throw ChapterErrorException(config.pluginName);
      }
      _logDiagnostics(config, 'chapter', parsed.diagnostics);
      return RuleChapterTrace(
        rawResponse: raw,
        roads: parsed.roads,
        diagnostics: parsed.diagnostics,
      );
    } on ChapterErrorException {
      rethrow;
    } catch (error, stackTrace) {
      if (_isCancellation(error)) rethrow;
      _logFailure(config, 'chapter response parsing', error, stackTrace);
      throw ChapterErrorException(config.pluginName, cause: error);
    }
  }

  Future<String> _executeRequest(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    required String phase,
    required Object Function(Object error) wrapError,
    CancelToken? cancelToken,
  }) async {
    try {
      return await _executeWithRetry(
        request,
        config,
        phase: phase,
        cancelToken: cancelToken,
      );
    } catch (error, stackTrace) {
      if (_isCancellation(error)) rethrow;
      _logFailure(config, phase, error, stackTrace);
      throw wrapError(error);
    }
  }

  /// 对临时性网络超时/抖动与 502/503/504 进行指数退避重试，避免偶发失败直接丢源。
  Future<String> _executeWithRetry(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    required String phase,
    CancelToken? cancelToken,
  }) async {
    var attempt = 0;
    while (true) {
      try {
        return await _requestExecutor.execute(
          request,
          config,
          cancelToken: cancelToken,
        );
      } catch (error) {
        if (_isCancellation(error) ||
            attempt >= _maxTransientRetries ||
            !_isTransientError(error, config)) {
          rethrow;
        }
        final delay = _retryDelays[attempt];
        attempt++;
        if (_logFailures) {
          KazumiLogger().i(
            'Plugin: ${config.pluginName} $phase transient failure, '
            'retrying ($attempt/$_maxTransientRetries) in ${delay.inMilliseconds}ms',
          );
        }
        await Future<void>.delayed(delay);
        if (cancelToken?.isCancelled == true) rethrow;
      }
    }
  }

  bool _isTransientError(Object error, RuleExecutionConfig config) {
    if (error is NetworkException) {
      if (error.type == NetworkExceptionType.connectionTimeout ||
          error.type == NetworkExceptionType.sendTimeout ||
          error.type == NetworkExceptionType.receiveTimeout ||
          error.type == NetworkExceptionType.connectionError) {
        return true;
      }
      if (error.type == NetworkExceptionType.badResponse &&
          error.rawError is DioException) {
        final dioError = error.rawError as DioException;
        final status = dioError.response?.statusCode;
        // 403/429/503 若带 Cloudflare 验证头，交由反爬流程处理，不盲目重试。
        final cfMitigated = dioError.response?.headers.value('cf-mitigated');
        if (cfMitigated?.toLowerCase() == 'challenge') return false;
        return status == 502 || status == 504;
      }
    }
    if (error is DioException) {
      return error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError;
    }
    return false;
  }

  bool _isCancellation(Object error) {
    return (error is NetworkException &&
            error.type == NetworkExceptionType.cancel) ||
        (error is DioException && CancelToken.isCancel(error));
  }

  bool _isCaptchaChallengeResponse(
    SearchErrorException error,
    RuleExecutionConfig config, {
    String? mode,
  }) {
    if ((mode ?? config.searchMode) != RuleMode.xpath ||
        !config.antiCrawlerConfig.enabled) {
      return false;
    }

    final cause = error.cause;
    if (cause is! NetworkException ||
        cause.type != NetworkExceptionType.badResponse) {
      return false;
    }

    final rawError = cause.rawError;
    if (rawError is! DioException) return false;

    final response = rawError.response;
    final cfMitigated = response?.headers.value('cf-mitigated');
    if (cfMitigated?.toLowerCase() == 'challenge') {
      return true;
    }

    final data = response?.data;
    final raw = data is String ? data : data?.toString() ?? '';
    if (raw.trim().isEmpty) return false;

    try {
      return _xpathStrategy.detectsCaptchaChallenge(
        raw,
        config.antiCrawlerConfig,
      );
    } catch (detectError, stackTrace) {
      _logFailure(
        config,
        'failed response captcha detection',
        detectError,
        stackTrace,
      );
      return false;
    }
  }

  void _logDiagnostics(
    RuleExecutionConfig config,
    String phase,
    List<String> diagnostics,
  ) {
    if (!_logFailures || diagnostics.isEmpty) return;
    final preview = diagnostics.take(3).join('; ');
    KazumiLogger().w(
      'Plugin: ${config.pluginName} $phase skipped ${diagnostics.length} '
      'node(s): $preview',
    );
  }

  void _logFailure(
    RuleExecutionConfig config,
    String phase,
    Object error,
    StackTrace stackTrace,
  ) {
    if (!_logFailures) return;
    KazumiLogger().w(
      'Plugin: ${config.pluginName} $phase failed',
      error: error,
      stackTrace: stackTrace,
    );
  }
}

class _DefaultRuleRequestExecutor implements RuleRequestExecutor {
  @override
  Future<String> execute(
    PreparedRuleRequest request,
    RuleExecutionConfig config, {
    CancelToken? cancelToken,
  }) async {
    final method = request.method.toUpperCase();
    // 即使 XPath 章节请求未显式开启 includeCookies，若规则开启反爬或已存有 Cookie，
    // 也自动携带，避免过验证后拉取选集列表失败。
    final shouldLoadCookies =
        request.includeCookies || config.antiCrawlerConfig.enabled;
    final cookieHeader = shouldLoadCookies
        ? await _cookieHeaderFor(config.pluginName, request.url)
        : '';
    final verifiedUserAgent = cookieHeader.isNotEmpty
        ? PluginCookieManager.instance.userAgentFor(config.pluginName)
        : null;
    final normalizedReferer = _normalizeReferer(config.baseUrl);
    final headers = <String, dynamic>{
      if (normalizedReferer.isNotEmpty) 'referer': normalizedReferer,
      if (config.userAgent.isNotEmpty) 'user-agent': config.userAgent,
      if (cookieHeader.isNotEmpty) 'cookie': cookieHeader,
      for (final entry in request.headers.entries)
        entry.key.toLowerCase(): entry.value,
      if (verifiedUserAgent != null && verifiedUserAgent.isNotEmpty)
        'user-agent': verifiedUserAgent,
    };
    if (method == 'POST') {
      switch (request.bodyType) {
        case ApiBodyType.json:
          headers.putIfAbsent('content-type', () => 'application/json');
          break;
        case ApiBodyType.form:
          headers.putIfAbsent(
            'content-type',
            () => 'application/x-www-form-urlencoded',
          );
          break;
      }
    }
    return SourceTrafficGuard.instance.run<String>(
      url: request.url,
      method: method,
      query: request.query,
      cancelToken: cancelToken,
      deduplicate: method == 'GET',
      action: (innerToken) => PluginSiteClient.instance.requestText(
        request.url,
        method: method,
        headers: headers,
        queryParameters: request.query,
        data: method == 'POST' ? request.body : null,
        cancelToken: innerToken,
      ),
    );
  }

  String _normalizeReferer(String baseUrl) {
    final trimmed = baseUrl.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.endsWith('/') ? trimmed : '$trimmed/';
  }

  Future<String> _cookieHeaderFor(String pluginName, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return '';
    try {
      final cookies = await PluginCookieManager.instance.loadForRequest(
        pluginName,
        uri,
      );
      return cookies
          .map((cookie) => '${cookie.name}=${cookie.value}')
          .join('; ');
    } catch (_) {
      return '';
    }
  }
}
