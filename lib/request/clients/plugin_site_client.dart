import 'package:dio/dio.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_error_mapper.dart';
import 'package:kazumi/utils/http_headers.dart';

class PluginSiteClient {
  PluginSiteClient._();

  static final PluginSiteClient instance = PluginSiteClient._();

  Future<String> requestText(
    String url, {
    required String method,
    Map<String, dynamic> headers = const {},
    Map<String, dynamic> queryParameters = const {},
    Object? data,
    CancelToken? cancelToken,
  }) async {
    try {
      final cleanedQuery = <String, dynamic>{
        for (final entry in queryParameters.entries)
          if (entry.value != null) entry.key: entry.value,
      };
      final response = await DioFactory.pluginDio.request<String>(
        url,
        queryParameters: cleanedQuery.isEmpty ? null : cleanedQuery,
        data: data,
        options: Options(
          method: method.toUpperCase(),
          responseType: ResponseType.plain,
          headers: _headers(headers),
          sendTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 18),
        ),
        cancelToken: cancelToken,
      );
      return response.data ?? '';
    } on DioException catch (e) {
      throw await NetworkErrorMapper.mapException(e);
    }
  }

  Map<String, dynamic> _headers(Map<String, dynamic> headers) {
    final normalized = <String, dynamic>{
      'User-Agent': getRandomUA(),
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.8,*/*;q=0.7',
      'Accept-Language': getRandomAcceptedLanguage(),
      'Connection': 'keep-alive',
    };

    // 合并自定义请求头，按大小写不敏感覆盖默认项，避免出现重复头。
    for (final entry in headers.entries) {
      if (entry.value == null) continue;
      final lowerKey = entry.key.toLowerCase();
      normalized.removeWhere((k, _) => k.toLowerCase() == lowerKey);
      normalized[entry.key] = entry.value;
    }
    return normalized;
  }
}
