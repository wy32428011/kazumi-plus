import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:kazumi/services/memory/app_memory_governor.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/platform/webview_feature_service.dart';
import 'package:kazumi/services/video_source/video_source_format.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';
import 'package:kazumi/webview/video/video_webview_controller.dart';

/// WebView 视频源解析服务
///
/// 使用 WebView 解析视频页面，提取视频源 URL。
/// - 切集窗口内复用同一个 WebView 实例（`unloadPage` 释放页面 DOM）；
/// - Android TV / 系统低内存压力下嗅探结束立即回收原生 WebView；桌面与手机端空闲
///   [idleEvictionDelay] 无新请求后自动销毁后台 WebView；
/// - 全部嗅探任务与空闲销毁动作严格串行于同一 `_resolveTail` 链条，并辅以递增
///   `_requestEpoch` 世代校验，100% 杜绝空闲计时器与并发新请求之间的误杀竞态。
class WebViewVideoSourceService implements IVideoSourceService {
  WebViewVideoSourceService({
    VideoWebviewController Function()? webviewFactory,
    Future<void> Function()? ensureWebViewAvailable,
    Duration idleEvictionDelay = defaultIdleEvictionDelay,
  }) : _webviewFactory =
           webviewFactory ?? VideoWebviewControllerFactory.getController,
       _ensureWebViewAvailable =
           ensureWebViewAvailable ?? _defaultEnsureWebViewAvailable,
       _idleEvictionDelay = idleEvictionDelay {
    _unregisterMemoryTrim = AppMemoryGovernor.instance.registerTrimCallback(({
      required aggressive,
    }) {
      if (_activeRequest == null && _webview != null && !_isDisposed) {
        _enqueueIdleWebviewDisposal(expectedEpoch: _requestEpoch);
      }
    });
  }

  static const Duration defaultIdleEvictionDelay = Duration(seconds: 15);

  static Future<void> _defaultEnsureWebViewAvailable() async {
    await WebViewFeatureService.ensureInitialized();
    WebViewFeatureService.requireAvailable();
  }

  final VideoWebviewController Function() _webviewFactory;
  final Future<void> Function() _ensureWebViewAvailable;
  final Duration _idleEvictionDelay;

  VideoWebviewController? _webview;
  StreamSubscription<String>? _logSubscription;
  Timer? _idleEvictionTimer;
  VoidCallback? _unregisterMemoryTrim;

  // 单个服务实例持有一个 WebView，因此解析任务与空闲销毁动作均按实例串行执行。
  // 下载并行通过多个服务实例实现。
  Future<void>? _resolveTail = Future<void>.value();
  _ResolveRequest? _activeRequest;
  int _requestEpoch = 0;

  bool get _isDisposed => _resolveTail == null;

  @visibleForTesting
  bool get hasActiveWebView => _webview != null;

  final StreamController<String> _logController =
      StreamController<String>.broadcast();
  Stream<String> get onLog => _logController.stream;

  @override
  Future<VideoSource> resolve(
    String episodeUrl, {
    required bool useLegacyParser,
    int offset = 0,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final resolveTail = _resolveTail;
    if (resolveTail == null) {
      throw const VideoSourceCancelledException();
    }

    // 立即递增请求世代并作废任何待触发的空闲回收定时器，防止新请求排队期间被旧定时器误杀。
    _requestEpoch++;
    _idleEvictionTimer?.cancel();
    _idleEvictionTimer = null;

    _activeRequest?.cancel();
    final request = _ResolveRequest();
    _activeRequest = request;

    final resolveFuture = resolveTail.then(
      (_) => _runResolve(
        request,
        episodeUrl,
        useLegacyParser: useLegacyParser,
        offset: offset,
        timeout: timeout,
      ),
    );

    _resolveTail = resolveFuture.then<void>((_) {}, onError: (_) {});
    return resolveFuture;
  }

  Future<VideoSource> _runResolve(
    _ResolveRequest request,
    String episodeUrl, {
    required bool useLegacyParser,
    required int offset,
    required Duration timeout,
  }) async {
    try {
      request.throwIfNotCurrent(_activeRequest);

      final directUri = Uri.tryParse(episodeUrl);
      final directPath = directUri?.path.toLowerCase() ?? '';
      if (directUri != null &&
          const {'http', 'https'}.contains(directUri.scheme) &&
          directUri.host.isNotEmpty &&
          RegExp(
            r'\.(m3u8|mp4|mkv|webm|mov|avi|m4v|ts)$',
          ).hasMatch(directPath)) {
        // 动漫与影视的媒体直链均不需要网页组件；保留带签名的原始 URL 和续播偏移。
        return VideoSource(
          url: episodeUrl,
          offset: offset,
          type: VideoSourceType.online,
          format: directPath.endsWith('.m3u8')
              ? VideoSourceFormat.hls
              : VideoSourceFormat.auto,
        );
      }

      _idleEvictionTimer?.cancel();
      _idleEvictionTimer = null;

      if (_webview == null) {
        await _ensureWebViewAvailable();
        request.throwIfNotCurrent(_activeRequest);

        final candidate = _webviewFactory();
        try {
          await candidate.init();
        } catch (_) {
          try {
            await candidate.dispose();
          } catch (_) {}
          rethrow;
        }

        if (_isDisposed) {
          try {
            await candidate.dispose();
          } catch (_) {}
          throw const VideoSourceCancelledException();
        }

        _webview = candidate;
        _logSubscription = candidate.onLog.listen((log) {
          if (!_logController.isClosed) {
            _logController.add(log);
          }
        });
      }

      var didStartLoad = false;
      try {
        request.throwIfNotCurrent(_activeRequest);
        didStartLoad = true;
        await _webview!.loadUrl(episodeUrl, useLegacyParser, offset: offset);

        request.throwIfNotCurrent(_activeRequest);

        final parserFuture = _webview!.onVideoURLParser.first.timeout(
          timeout,
          onTimeout: () {
            request.throwIfNotCurrent(_activeRequest);
            throw VideoSourceTimeoutException(timeout);
          },
        );
        final cancelFuture = request.cancelled.then<VideoParserEvent>((_) {
          throw const VideoSourceCancelledException();
        });
        final event = await Future.any([parserFuture, cancelFuture]);

        request.throwIfNotCurrent(_activeRequest);

        return VideoSource(
          url: event.url,
          offset: event.offset,
          type: VideoSourceType.online,
          format: event.format,
        );
      } catch (e) {
        if (e is VideoSourceCancelledException) {
          rethrow;
        }
        request.throwIfNotCurrent(_activeRequest);
        rethrow;
      } finally {
        if (didStartLoad) {
          try {
            await _webview?.unloadPage();
          } catch (_) {}
        }
      }
    } finally {
      if (identical(_activeRequest, request)) {
        _activeRequest = null;
      }
      // 无论本次是网页嗅探还是从网页集切到了媒体直链集，只要队列已无后续活跃请求且持有 WebView，
      // 均执行平台分级空闲回收策略（TV/低内存压力立即销毁，否则启动空闲倒计时），防止切直链后泄漏。
      if (_activeRequest == null && _webview != null && !_isDisposed) {
        if (PlatformEnvironmentService.isTelevision ||
            AppMemoryGovernor.instance.isUnderRecentMemoryPressure ||
            AppMemoryGovernor.instance.currentTier ==
                DeviceMemoryTier.television) {
          await _disposeIdleWebviewInternal(expectedEpoch: _requestEpoch);
        } else {
          _scheduleIdleEviction(_requestEpoch);
        }
      }
    }
  }

  void _scheduleIdleEviction(int expectedEpoch) {
    _idleEvictionTimer?.cancel();
    _idleEvictionTimer = Timer(_idleEvictionDelay, () {
      _idleEvictionTimer = null;
      if (_activeRequest == null &&
          _webview != null &&
          !_isDisposed &&
          _requestEpoch == expectedEpoch) {
        _enqueueIdleWebviewDisposal(expectedEpoch: expectedEpoch);
      }
    });
  }

  void _enqueueIdleWebviewDisposal({required int expectedEpoch}) {
    final tail = _resolveTail;
    if (tail == null) return;
    _resolveTail = tail
        .then(
          (_) => _disposeIdleWebviewInternal(expectedEpoch: expectedEpoch),
        )
        .then<void>((_) {}, onError: (_) {});
  }

  Future<void> _disposeIdleWebviewInternal({required int expectedEpoch}) async {
    _idleEvictionTimer?.cancel();
    _idleEvictionTimer = null;
    if (_isDisposed ||
        _activeRequest != null ||
        _requestEpoch != expectedEpoch) {
      return;
    }
    final webview = _webview;
    if (webview == null) return;
    _webview = null;
    await _logSubscription?.cancel();
    _logSubscription = null;
    try {
      await webview.dispose();
    } catch (_) {}
  }

  @override
  void cancel() {
    _activeRequest?.cancel();
  }

  @override
  Future<void> dispose() async {
    _requestEpoch++;
    _idleEvictionTimer?.cancel();
    _idleEvictionTimer = null;
    _unregisterMemoryTrim?.call();
    _unregisterMemoryTrim = null;
    final resolveTail = _resolveTail;
    _resolveTail = null;
    cancel();
    await resolveTail;
    _activeRequest = null;
    await _logSubscription?.cancel();
    _logSubscription = null;
    if (!_logController.isClosed) {
      await _logController.close();
    }
    final webview = _webview;
    _webview = null;
    try {
      await webview?.dispose();
    } catch (_) {}
  }
}

class _ResolveRequest {
  final Completer<void> _cancelled = Completer<void>();

  Future<void> get cancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
    }
  }

  void throwIfNotCurrent(_ResolveRequest? current) {
    if (_cancelled.isCompleted || !identical(current, this)) {
      throw const VideoSourceCancelledException();
    }
  }
}
