import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/update_available_dialog.dart';
import 'package:kazumi/request/clients/download_http_client.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/update/release_feed_parser.dart';
import 'package:kazumi/services/update/update_download_source.dart';
import 'package:kazumi/services/update/update_downloader.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:kazumi/utils/device.dart';
import 'package:kazumi/utils/version.dart';

enum InstallationType {
  windowsExe('EXE'),
  windowsMsix('MSIX'),
  windowsPortable('ZIP'),
  linuxDeb('DEB'),
  linuxTar('TAR'),
  macosDmg('DMG'),
  androidMobileApk('APK'),
  androidTvApk('TV APK'),
  ios('IPA'),
  unknown('未知类型');

  const InstallationType(this.label);

  final String label;

  /// Types without a matching asset are updated from the release page.
  bool get downloadsInApp => getUpdateFilePatterns(this).isNotEmpty;
}

class UpdateInfo {
  final String version;
  final String description;
  final String downloadUrl;
  final String releaseNotes;
  final String publishedAt;
  final InstallationType? installationType;
  final List<InstallationType> availableInstallationTypes;
  final List<dynamic> assets;
  final Map<UpdateDownloadSource, String> releasePageUrls;
  final List<UpdateDownloadSource> detectedSources;

  UpdateInfo({
    required this.version,
    required this.description,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.publishedAt,
    this.installationType,
    this.availableInstallationTypes = const [],
    this.assets = const [],
    this.releasePageUrls = const {},
    this.detectedSources = const [],
  });

  InstallationType get recommendedInstallationType {
    if (availableInstallationTypes.isNotEmpty) {
      return availableInstallationTypes.first;
    }
    return installationType ?? InstallationType.unknown;
  }

  String releasePageUrlFor(UpdateDownloadSource source) {
    final direct = releasePageUrls[source]?.trim() ?? '';
    if (direct.isNotEmpty) return direct;
    final primary = releaseNotes.trim();
    if (primary.isNotEmpty) return primary;
    for (final url in releasePageUrls.values) {
      final trimmed = url.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }
}

Map<String, dynamic>? getUpdateAssetForType(
    List<dynamic> assets, InstallationType type) {
  final patterns =
      getUpdateFilePatterns(type).map((p) => p.toLowerCase()).toList();
  if (patterns.isEmpty) return null;

  for (final item in assets) {
    if (item is! Map) continue;
    final asset = Map<String, dynamic>.from(item);
    final name = (asset['name'] as String?)?.toLowerCase() ?? '';
    if (patterns.every((pattern) => name.contains(pattern))) {
      return asset;
    }
  }
  return null;
}

String getUpdateFileHashFromAsset(Map<String, dynamic> asset) {
  final digest = asset['digest'] as String? ?? '';
  if (digest.startsWith('sha256:')) {
    return digest.substring(7).trim().toLowerCase();
  }
  return '';
}

Map<String, dynamic>? findSha256SumsAsset(List<dynamic> assets) {
  for (final item in assets) {
    if (item is! Map) continue;
    final asset = Map<String, dynamic>.from(item);
    final name = (asset['name'] as String?)?.trim().toLowerCase() ?? '';
    if (name == 'sha256sums.txt') {
      return asset;
    }
  }
  return null;
}

List<String> getUpdateFilePatterns(InstallationType installationType) {
  switch (installationType) {
    case InstallationType.windowsExe:
      return ['windows', '.exe'];
    case InstallationType.windowsMsix:
      return ['windows', '.msix'];
    case InstallationType.windowsPortable:
      return ['windows', '.zip'];
    case InstallationType.macosDmg:
      return ['macos', '.dmg'];
    case InstallationType.androidMobileApk:
      return ['android-mobile', '.apk'];
    case InstallationType.androidTvApk:
      return ['android-tv', '.apk'];
    case InstallationType.linuxDeb:
    case InstallationType.linuxTar:
    case InstallationType.ios:
    case InstallationType.unknown:
      return [];
  }
}

List<InstallationType> detectAvailableInstallationTypes({
  required bool isWindows,
  required bool isLinux,
  required bool isMacOS,
  required bool isIOS,
  required bool isAndroid,
  required bool isTelevisionBuild,
}) {
  if (isWindows) {
    return const [
      InstallationType.windowsExe,
      InstallationType.windowsPortable,
    ];
  }
  if (isLinux) {
    return const [InstallationType.linuxDeb, InstallationType.linuxTar];
  }
  if (isMacOS) return const [InstallationType.macosDmg];
  if (isIOS) return const [InstallationType.ios];
  if (isAndroid) {
    return isTelevisionBuild
        ? const [InstallationType.androidTvApk]
        : const [InstallationType.androidMobileApk];
  }
  return const [InstallationType.unknown];
}

List<InstallationType> resolveAvailableInstallationTypes(
  List<InstallationType> detectedTypes,
  List<dynamic> assets,
) {
  final matched = detectedTypes
      .where((type) => getUpdateAssetForType(assets, type) != null)
      .toList();
  return matched.isNotEmpty ? matched : detectedTypes;
}

typedef UpdateTextFetcher = Future<String> Function(
  String url, {
  Map<String, dynamic> headers,
});

/// 根据更新源域名构造合适的请求头（仅 GitHub API 附带 GitHub 专用头）。
Map<String, dynamic> buildReleaseApiHeaders(String updateUrl) {
  final host = Uri.tryParse(updateUrl.trim())?.host.toLowerCase() ?? '';
  if (host == 'api.github.com') {
    return const {
      'Accept': 'application/vnd.github+json, application/json',
      'X-GitHub-Api-Version': '2022-11-28',
    };
  }
  return const {
    'Accept': 'application/json',
  };
}

const Map<String, dynamic> _releaseWebHtmlHeaders = {
  'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
};

bool _isValidSha256(String hash) => RegExp(r'^[a-f0-9]{64}$').hasMatch(hash);

bool _isBlankString(Object? value) =>
    value is! String || value.trim().isEmpty;

class AutoUpdater {
  static final AutoUpdater _instance = AutoUpdater._internal();

  static const Duration _defaultSecondarySourceGraceTimeout =
      Duration(seconds: 4);
  static const Duration _releaseMetadataTimeout = Duration(seconds: 10);

  factory AutoUpdater() => _instance;

  AutoUpdater._internal()
      : _updateUrlOverride = null,
        _updateUrlsOverride = null,
        _currentVersionOverride = null,
        _textFetcher = null,
        _installationTypesDetector = null,
        _secondarySourceGraceTimeout = _defaultSecondarySourceGraceTimeout,
        _preferredDownloadSourceOverride = null;

  @visibleForTesting
  AutoUpdater.forTesting({
    String? updateUrl,
    List<String>? updateUrls,
    String? currentVersion,
    UpdateTextFetcher? textFetcher,
    List<InstallationType> Function()? installationTypesDetector,
    Duration? secondarySourceGraceTimeout,
    UpdateDownloadSource? preferredDownloadSource,
  })  : _updateUrlOverride = updateUrl,
        _updateUrlsOverride = updateUrls,
        _currentVersionOverride = currentVersion,
        _textFetcher = textFetcher,
        _installationTypesDetector = installationTypesDetector,
        _secondarySourceGraceTimeout =
            secondarySourceGraceTimeout ?? _defaultSecondarySourceGraceTimeout,
        _preferredDownloadSourceOverride = preferredDownloadSource;

  final String? _updateUrlOverride;
  final List<String>? _updateUrlsOverride;
  final String? _currentVersionOverride;
  final UpdateTextFetcher? _textFetcher;
  final List<InstallationType> Function()? _installationTypesDetector;
  final Duration _secondarySourceGraceTimeout;
  final UpdateDownloadSource? _preferredDownloadSourceOverride;

  final DownloadHttpClient _downloadClient = DownloadHttpClient.instance;

  List<String> get _effectiveUpdateUrls {
    final urlsOverride = _updateUrlsOverride;
    if (urlsOverride != null) {
      final resolved = <String>[];
      final seen = <String>{};
      for (final raw in urlsOverride) {
        final normalized = ApiEndpoints.resolveUpdateUrl(raw);
        if (normalized.isEmpty) continue;
        if (seen.add(normalized.toLowerCase())) {
          resolved.add(normalized);
        }
      }
      return List.unmodifiable(resolved);
    }

    final singleOverride = _updateUrlOverride;
    if (singleOverride != null) {
      final normalized = ApiEndpoints.resolveUpdateUrl(singleOverride);
      return normalized.isEmpty ? const [] : [normalized];
    }

    return ApiEndpoints.effectiveUpdateUrls;
  }

  String get _effectiveUpdateUrl =>
      _effectiveUpdateUrls.isNotEmpty ? _effectiveUpdateUrls.first : '';

  String get _currentVersion => _currentVersionOverride ?? ApiEndpoints.version;

  UpdateDownloadSource get _preferredDownloadSource {
    final override = _preferredDownloadSourceOverride;
    if (override != null) return override;
    try {
      final stored = GStorage.getSetting(SettingsKeys.updateDownloadSource);
      return UpdateDownloadSource.fromStorageKey(stored);
    } catch (_) {
      return UpdateDownloadSource.gitee;
    }
  }

  void _savePreferredDownloadSource(UpdateDownloadSource source) {
    if (!source.isUserSelectablePreference) return;
    if (_preferredDownloadSourceOverride != null) return;
    try {
      GStorage.putSetting(SettingsKeys.updateDownloadSource, source.storageKey);
    } catch (_) {
      // 测试环境未初始化 Hive 时忽略持久化。
    }
  }

  Future<String> _fetchPlainText(
    String url, {
    Map<String, dynamic> headers = const {},
    Duration? receiveTimeout,
    CancelToken? cancelToken,
  }) {
    final fetcher = _textFetcher;
    if (fetcher != null) {
      return fetcher(url, headers: headers);
    }
    return _downloadClient.getPlain(
      url,
      headers: headers,
      receiveTimeout: receiveTimeout,
      cancelToken: cancelToken,
    );
  }

  List<InstallationType> _detectAvailableInstallationTypes() {
    final detector = _installationTypesDetector;
    if (detector != null) {
      return detector();
    }
    return detectAvailableInstallationTypes(
      isWindows: Platform.isWindows,
      isLinux: Platform.isLinux,
      isMacOS: Platform.isMacOS,
      isIOS: Platform.isIOS,
      isAndroid: Platform.isAndroid,
      isTelevisionBuild: PlatformEnvironmentService.isTelevisionBuild,
    );
  }

  Future<UpdateInfo?> checkForUpdates() async {
    final updateUrls = _effectiveUpdateUrls;
    if (updateUrls.isEmpty) return null;
    try {
      final releases = await _fetchLatestReleases(updateUrls);
      return _mergeReleases(releases);
    } catch (e) {
      KazumiLogger().e('Update: check for updates failed', error: e);
      rethrow;
    }
  }

  Future<List<ParsedRemoteRelease>> _fetchLatestReleases(
    List<String> urls,
  ) async {
    if (urls.length == 1) {
      return [
        await _latestRelease(
          urls.first,
          receiveTimeout: _releaseMetadataTimeout,
        ),
      ];
    }

    final done = Completer<void>();
    final results = <ParsedRemoteRelease>[];
    final errors = <Object>[];
    final tokens = <String, CancelToken>{
      for (final url in urls) url: CancelToken(),
    };
    var remaining = urls.length;
    Timer? graceTimer;

    void finishIfReady() {
      if (done.isCompleted) return;
      graceTimer?.cancel();
      graceTimer = null;
      for (final token in tokens.values) {
        if (!token.isCancelled) {
          token.cancel('Update check already completed');
        }
      }
      done.complete();
    }

    void startGraceTimerIfNeeded() {
      if (graceTimer != null || done.isCompleted || remaining <= 0) return;
      graceTimer = Timer(_secondarySourceGraceTimeout, () {
        if (done.isCompleted) return;
        KazumiLogger().i(
          'Update: continuing with ${results.length} ready source(s) after '
          '${_secondarySourceGraceTimeout.inMilliseconds}ms grace timeout',
        );
        finishIfReady();
      });
    }

    for (final url in urls) {
      final token = tokens[url]!;
      unawaited(() async {
        try {
          final release = await _latestRelease(
            url,
            cancelToken: token,
            receiveTimeout: _releaseMetadataTimeout,
          );
          if (done.isCompleted) return;
          results.add(release);
          remaining--;
          if (remaining == 0) {
            finishIfReady();
          } else {
            startGraceTimerIfNeeded();
          }
        } catch (error) {
          if (done.isCompleted || token.isCancelled) return;
          KazumiLogger().w(
            'Update: source check failed | url=$url',
            error: error,
          );
          errors.add(error);
          remaining--;
          if (remaining == 0) {
            finishIfReady();
          }
        }
      }());
    }

    await done.future;
    graceTimer?.cancel();

    if (results.isEmpty) {
      if (errors.isNotEmpty) {
        throw errors.first;
      }
      throw Exception('检查更新失败');
    }
    return results;
  }

  UpdateInfo? _mergeReleases(List<ParsedRemoteRelease> releases) {
    if (releases.isEmpty) return null;

    // 只合并版本号最高的一组发布信息，避免同步延迟时把旧版本资产混入新版本。
    String? bestVersion;
    final highestReleases = <ParsedRemoteRelease>[];
    for (final release in releases) {
      if (compareVersions(release.version, release.version) == null) {
        continue;
      }
      if (bestVersion == null) {
        bestVersion = release.version;
        highestReleases.add(release);
        continue;
      }
      final diff = compareVersions(release.version, bestVersion);
      if (diff == null) continue;
      if (diff > 0) {
        bestVersion = release.version;
        highestReleases
          ..clear()
          ..add(release);
      } else if (diff == 0) {
        highestReleases.add(release);
      }
    }

    if (bestVersion == null || !needUpdate(_currentVersion, bestVersion)) {
      return null;
    }

    final preferred = _preferredDownloadSource;
    final orderedReleases = [
      ...highestReleases.where((r) => r.source == preferred),
      ...highestReleases.where((r) => r.source != preferred),
    ];

    final mergedAssets = _mergeReleaseAssets(orderedReleases);
    final availableTypes = resolveAvailableInstallationTypes(
      _detectAvailableInstallationTypes(),
      mergedAssets,
    );

    final releasePageUrls = <UpdateDownloadSource, String>{};
    for (final release in highestReleases) {
      final url = release.releasePageUrl.trim();
      if (url.isNotEmpty && !releasePageUrls.containsKey(release.source)) {
        releasePageUrls[release.source] = url;
      }
    }

    final detectedSources = orderUpdateDownloadSources(
      highestReleases.map((r) => r.source),
    );

    final primaryRelease = orderedReleases.first;
    final description = orderedReleases
        .map((r) => r.description)
        .firstWhere((text) => text.trim().isNotEmpty, orElse: () => '发现新版本');
    final publishedAt = orderedReleases
        .map((r) => r.publishedAt)
        .firstWhere((text) => text.trim().isNotEmpty, orElse: () => '');
    final releaseNotesUrl = primaryRelease.releasePageUrl.trim().isNotEmpty
        ? primaryRelease.releasePageUrl.trim()
        : releasePageUrls.values.firstWhere(
            (url) => url.isNotEmpty,
            orElse: () => '',
          );

    return UpdateInfo(
      version: bestVersion,
      description: description,
      downloadUrl: '',
      releaseNotes: releaseNotesUrl,
      publishedAt: publishedAt,
      installationType: availableTypes.first,
      availableInstallationTypes: availableTypes,
      assets: mergedAssets,
      releasePageUrls: Map.unmodifiable(releasePageUrls),
      detectedSources: List.unmodifiable(detectedSources),
    );
  }

  List<Map<String, dynamic>> _mergeReleaseAssets(
    List<ParsedRemoteRelease> releases,
  ) {
    final mergedByName = <String, Map<String, dynamic>>{};

    for (final release in releases) {
      for (final raw in release.assets) {
        final asset = Map<String, dynamic>.from(raw);
        final name = (asset['name'] as String?)?.trim() ?? '';
        if (name.isEmpty) continue;
        final key = name.toLowerCase();

        final existing = mergedByName[key];
        final target = existing ?? Map<String, dynamic>.from(asset);
        target['name'] = (target['name'] as String?)?.trim().isNotEmpty == true
            ? target['name']
            : name;

        final browserUrl =
            (asset['browser_download_url'] as String?)?.trim() ?? '';
        final mirrorUrl =
            (asset['mirror_download_url'] as String?)?.trim() ?? '';
        final giteeUrl =
            (asset['gitee_download_url'] as String?)?.trim() ?? '';
        final githubUrl =
            (asset['github_download_url'] as String?)?.trim() ?? '';

        if (giteeUrl.isNotEmpty) {
          target['gitee_download_url'] = giteeUrl;
        }
        if (githubUrl.isNotEmpty) {
          target['github_download_url'] = githubUrl;
        }
        if (mirrorUrl.isNotEmpty) {
          target['mirror_download_url'] = mirrorUrl;
        }

        if (browserUrl.isNotEmpty) {
          if (isGiteeUpdateUrl(browserUrl) ||
              release.source == UpdateDownloadSource.gitee) {
            if (_isBlankString(target['gitee_download_url'])) {
              target['gitee_download_url'] = browserUrl;
            }
          } else if (isGitHubUpdateUrl(browserUrl) ||
              release.source == UpdateDownloadSource.github) {
            if (_isBlankString(target['github_download_url'])) {
              target['github_download_url'] = browserUrl;
            }
          } else if (_isBlankString(target['browser_download_url'])) {
            target['browser_download_url'] = browserUrl;
          }
        }

        final existingHash = getUpdateFileHashFromAsset(target);
        final incomingHash = getUpdateFileHashFromAsset(asset);
        if (!_isValidSha256(existingHash) && _isValidSha256(incomingHash)) {
          target['digest'] = asset['digest'];
        }

        mergedByName[key] = target;
      }
    }

    return mergedByName.values.toList();
  }

  Future<ParsedRemoteRelease> _latestRelease(
    String updateUrl, {
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    if (ApiEndpoints.extractGiteeReleaseRepo(updateUrl) != null) {
      return _fetchGiteeReleaseWithFallback(
        updateUrl,
        cancelToken: cancelToken,
        receiveTimeout: receiveTimeout,
      );
    }
    if (ApiEndpoints.extractGithubReleaseRepo(updateUrl) != null) {
      return _fetchGithubReleaseWithFallback(
        updateUrl,
        cancelToken: cancelToken,
        receiveTimeout: receiveTimeout,
      );
    }
    return _fetchStructuredRelease(
      updateUrl,
      canonicalUpdateUrl: updateUrl,
      cancelToken: cancelToken,
      receiveTimeout: receiveTimeout,
    );
  }

  Future<ParsedRemoteRelease> _fetchStructuredRelease(
    String url, {
    required String canonicalUpdateUrl,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    final raw = await _fetchPlainText(
      url,
      headers: buildReleaseApiHeaders(url),
      receiveTimeout: receiveTimeout,
      cancelToken: cancelToken,
    );
    return parseReleasePayload(
      raw,
      requestUrl: url,
      canonicalUpdateUrl: canonicalUpdateUrl,
    );
  }

  Future<ParsedRemoteRelease> _fetchGiteeReleaseWithFallback(
    String updateUrl, {
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    final isApiUrl =
        Uri.tryParse(updateUrl)?.path.toLowerCase().startsWith('/api/v5/') ??
            false;
    final fallbackUrl = isApiUrl
        ? ApiEndpoints.deriveGiteeWebLatestReleaseUrl(updateUrl)
        : ApiEndpoints.deriveGiteeApiLatestReleaseUrl(updateUrl);

    try {
      return await _fetchStructuredRelease(
        updateUrl,
        canonicalUpdateUrl: updateUrl,
        cancelToken: cancelToken,
        receiveTimeout: receiveTimeout,
      );
    } catch (primaryError) {
      if (cancelToken?.isCancelled == true ||
          fallbackUrl.isEmpty ||
          fallbackUrl.toLowerCase() == updateUrl.toLowerCase()) {
        rethrow;
      }
      KazumiLogger().w(
        'Update: Gitee primary endpoint failed, trying fallback | '
        'primary=$updateUrl | fallback=$fallbackUrl',
        error: primaryError,
      );
      return _fetchStructuredRelease(
        fallbackUrl,
        canonicalUpdateUrl: updateUrl,
        cancelToken: cancelToken,
        receiveTimeout: receiveTimeout,
      );
    }
  }

  Future<ParsedRemoteRelease> _fetchGithubReleaseWithFallback(
    String updateUrl, {
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    final host = Uri.tryParse(updateUrl)?.host.toLowerCase() ?? '';
    final isApiUrl = host == 'api.github.com';
    final webUrl = ApiEndpoints.deriveGithubWebLatestReleaseUrl(updateUrl);
    final apiUrl = ApiEndpoints.deriveGithubApiLatestReleaseUrl(updateUrl);

    if (isApiUrl) {
      try {
        return await _fetchStructuredRelease(
          updateUrl,
          canonicalUpdateUrl: updateUrl,
          cancelToken: cancelToken,
          receiveTimeout: receiveTimeout,
        );
      } catch (primaryError) {
        if (cancelToken?.isCancelled == true || webUrl.isEmpty) {
          rethrow;
        }
        KazumiLogger().w(
          'Update: GitHub API endpoint failed, trying web fallback | '
          'primary=$updateUrl | fallback=$webUrl',
          error: primaryError,
        );
        return _fetchGithubWebRelease(
          webUrl,
          canonicalUpdateUrl: updateUrl,
          cancelToken: cancelToken,
          receiveTimeout: receiveTimeout,
        );
      }
    }

    try {
      return await _fetchGithubWebRelease(
        updateUrl,
        canonicalUpdateUrl: updateUrl,
        cancelToken: cancelToken,
        receiveTimeout: receiveTimeout,
      );
    } catch (primaryError) {
      if (cancelToken?.isCancelled == true || apiUrl.isEmpty) {
        rethrow;
      }
      KazumiLogger().w(
        'Update: GitHub web endpoint failed, trying API fallback | '
        'primary=$updateUrl | fallback=$apiUrl',
        error: primaryError,
      );
      return _fetchStructuredRelease(
        apiUrl,
        canonicalUpdateUrl: updateUrl,
        cancelToken: cancelToken,
        receiveTimeout: receiveTimeout,
      );
    }
  }

  Future<ParsedRemoteRelease> _fetchGithubWebRelease(
    String webUrl, {
    required String canonicalUpdateUrl,
    CancelToken? cancelToken,
    Duration? receiveTimeout,
  }) async {
    final htmlText = await _fetchPlainText(
      webUrl,
      headers: _releaseWebHtmlHeaders,
      receiveTimeout: receiveTimeout,
      cancelToken: cancelToken,
    );
    final parsed = parseGithubWebReleaseHtml(
      htmlText,
      requestUrl: webUrl,
      canonicalUpdateUrl: canonicalUpdateUrl,
    );
    if (parsed.expandedAssetsUrl.isEmpty || cancelToken?.isCancelled == true) {
      return parsed.release;
    }
    try {
      final assetsHtml = await _fetchPlainText(
        parsed.expandedAssetsUrl,
        headers: _releaseWebHtmlHeaders,
        receiveTimeout: receiveTimeout,
        cancelToken: cancelToken,
      );
      final assets = parseGithubExpandedAssetsHtml(
        assetsHtml,
        requestUrl: parsed.expandedAssetsUrl,
      );
      return parsed.release.copyWith(assets: assets);
    } catch (e) {
      if (cancelToken?.isCancelled == true) rethrow;
      KazumiLogger().w(
        'Update: GitHub expanded assets fetch failed | url=${parsed.expandedAssetsUrl}',
        error: e,
      );
      return parsed.release;
    }
  }

  /// 优先使用 Asset 自带的 `digest`；无 `digest` 时按所选下载源优先、其余可用源回退读取 `SHA256SUMS.txt`。
  Future<String> resolveExpectedHash(
    List<dynamic> assets,
    Map<String, dynamic> asset,
    UpdateDownloadSource source, {
    CancelToken? cancelToken,
  }) async {
    final directHash = getUpdateFileHashFromAsset(asset);
    if (_isValidSha256(directHash)) {
      return directHash;
    }

    final assetName = (asset['name'] as String?)?.trim() ?? '';
    final sumsAsset = findSha256SumsAsset(assets);
    if (assetName.isEmpty || sumsAsset == null) {
      return directHash;
    }

    final candidateSources = <UpdateDownloadSource>[
      source,
      ...getAvailableUpdateDownloadSources(sumsAsset).where((s) => s != source),
    ];
    final candidateUrls = <String>[];
    final seenUrls = <String>{};
    for (final candidateSource in candidateSources) {
      final url = getUpdateDownloadUrlFromAsset(sumsAsset, candidateSource);
      if (url.isNotEmpty && seenUrls.add(url)) {
        candidateUrls.add(url);
      }
    }

    for (final sumsUrl in candidateUrls) {
      if (cancelToken?.isCancelled == true) {
        throw cancelToken!.cancelError!;
      }
      try {
        final sumsText = await _fetchPlainText(
          sumsUrl,
          receiveTimeout: _releaseMetadataTimeout,
          cancelToken: cancelToken,
        );
        final parsed = findSha256InSums(sumsText, assetName);
        if (_isValidSha256(parsed)) {
          return parsed;
        }
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        KazumiLogger().w(
          'Update: failed to fetch SHA256SUMS.txt fallback | url=$sumsUrl',
          error: e,
        );
      }
    }
    return directHash;
  }

  Future<void> autoCheckForUpdates() async {
    if (_effectiveUpdateUrls.isEmpty) return;
    final autoUpdate = GStorage.getSetting(SettingsKeys.autoUpdate);
    if (!autoUpdate) return;

    try {
      final updateInfo = await checkForUpdates();
      if (updateInfo != null) {
        _showUpdateDialog(updateInfo, isAutoCheck: true);
      }
    } catch (e) {
      KazumiLogger().w('Update: auto check for updates failed', error: e);
    }
  }

  Future<void> manualCheckForUpdates() async {
    if (_effectiveUpdateUrls.isEmpty) {
      KazumiDialog.showToast(message: '尚未配置 Kazumi Plus 更新渠道，请使用独立版发布包更新。');
      return;
    }
    try {
      final updateInfo = await checkForUpdates();
      if (updateInfo != null) {
        _showUpdateDialog(updateInfo, isAutoCheck: false);
      } else {
        KazumiDialog.showToast(message: '当前已经是最新版本！');
      }
    } catch (e) {
      KazumiDialog.showToast(message: getUpdateCheckErrorMessage(e));
    }
  }

  Future<void> _showUpdateDialog(UpdateInfo updateInfo,
      {bool isAutoCheck = false}) async {
    var disableAutoUpdate = false;
    final choice = await KazumiDialog.show<UpdateDialogChoice>(
      builder: (context) => UpdateAvailableDialog(
        updateInfo: updateInfo,
        initialSource: _preferredDownloadSource,
        onDisableAutoUpdateChanged:
            isAutoCheck ? (value) => disableAutoUpdate = value : null,
      ),
    );
    if (disableAutoUpdate) {
      GStorage.putSetting(SettingsKeys.autoUpdate, false);
      KazumiDialog.showToast(message: '已关闭自动更新');
    }
    if (choice != null) {
      _savePreferredDownloadSource(choice.source);
      _downloadUpdateWithType(updateInfo, choice.type, choice.source);
    }
  }

  Future<void> _downloadUpdateWithType(
      UpdateInfo updateInfo, InstallationType selectedType,
      UpdateDownloadSource source) async {
    try {
      if (!selectedType.downloadsInApp) {
        var releaseUrl = updateInfo.releasePageUrlFor(source);
        if (releaseUrl.isEmpty) {
          releaseUrl = ApiEndpoints.deriveReleasePageUrl(_effectiveUpdateUrl);
        }
        if (releaseUrl.isEmpty) {
          releaseUrl = ApiEndpoints.releasePageUrl;
        }
        launchUrl(Uri.parse(releaseUrl), mode: LaunchMode.externalApplication);
        return;
      }

      final asset = getUpdateAssetForType(updateInfo.assets, selectedType);
      final downloadUrl = getUpdateDownloadUrlFromAsset(asset, source);
      if (asset == null || downloadUrl.isEmpty) {
        KazumiDialog.showToast(message: '没有找到 ${selectedType.label} 的下载链接');
        return;
      }

      final downloadInfo = UpdateInfo(
        version: updateInfo.version,
        description: updateInfo.description,
        downloadUrl: downloadUrl,
        releaseNotes: updateInfo.releasePageUrlFor(source),
        publishedAt: updateInfo.publishedAt,
        installationType: selectedType,
        availableInstallationTypes: [selectedType],
        assets: updateInfo.assets,
        releasePageUrls: updateInfo.releasePageUrls,
        detectedSources: updateInfo.detectedSources,
      );

      await _downloadUpdate(
        downloadInfo,
        source: source,
        selectedType: selectedType,
        asset: asset,
      );
    } catch (e) {
      KazumiDialog.showToast(message: '下载失败: ${e.toString()}');
      KazumiLogger().e('Update: download update failed', error: e);
    }
  }

  Future<void> _downloadUpdate(
    UpdateInfo updateInfo, {
    required UpdateDownloadSource source,
    required InstallationType selectedType,
    required Map<String, dynamic> asset,
  }) async {
    if (_downloadDialogs.isRunning) return;
    final sourceLabel = getUpdateDownloadSourceLabel(source, asset);
    final fallbackSources = getAvailableUpdateDownloadSources(asset)
        .where((candidate) => candidate != source)
        .toList();
    await _downloadDialogs.run((task) async {
      _downloadProgress.value = 0;
      final cancelToken = CancelToken();
      final downloadPath = await task.loading(
        action: () async {
          final expectedHash = await resolveExpectedHash(
            updateInfo.assets,
            asset,
            source,
            cancelToken: cancelToken,
          );
          return _downloadFile(
            updateInfo.downloadUrl,
            updateInfo.version,
            expectedHash,
            cancelToken,
          );
        },
        onCancel: cancelToken.cancel,
        builder: (context) {
          return AlertDialog(
            title: Text('正在从 $sourceLabel 下载更新'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder<double>(
                  valueListenable: _downloadProgress,
                  builder: (context, value, child) {
                    return Column(
                      children: [
                        LinearProgressIndicator(value: value),
                        const SizedBox(height: 8),
                        Text('${(value * 100).toStringAsFixed(1)}%'),
                      ],
                    );
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => KazumiDialog.dismiss(context: context),
                child: const Text('取消'),
              ),
            ],
          );
        },
      );

      _showDownloadCompleteDialog(downloadPath, updateInfo);
    }, onError: (e, stackTrace) {
      final errorMessage = getUpdateDownloadErrorMessage(e);
      final fallbackSource =
          fallbackSources.isNotEmpty ? fallbackSources.first : null;
      final fallbackLabel = fallbackSource == null
          ? null
          : getUpdateDownloadSourceLabel(fallbackSource, asset);

      KazumiDialog.show(
        builder: (context) {
          return AlertDialog(
            title: const Text('下载失败'),
            content: Text('$errorMessage（当前下载源：$sourceLabel）'),
            actions: [
              if (fallbackSource != null && fallbackLabel != null)
                TextButton(
                  onPressed: () {
                    KazumiDialog.dismiss(context: context);
                    _savePreferredDownloadSource(fallbackSource);
                    unawaited(
                      _downloadUpdateWithType(
                        updateInfo,
                        selectedType,
                        fallbackSource,
                      ),
                    );
                  },
                  child: Text('改用 $fallbackLabel 重试'),
                ),
              TextButton(
                onPressed: () => KazumiDialog.dismiss(context: context),
                child: const Text('确定'),
              ),
            ],
          );
        },
      );

      KazumiLogger().e(
          'Update: download failed | source=$sourceLabel (${updateInfo.downloadUrl}) | '
          '${describeUpdateDownloadError(e, stackTrace)}',
          error: e);
    });
  }

  final ValueNotifier<double> _downloadProgress = ValueNotifier(0.0);
  final _downloadDialogs = KazumiDialogController();

  void _showDownloadCompleteDialog(String filePath, UpdateInfo updateInfo) {
    KazumiDialog.show(
      builder: (context) {
        return AlertDialog(
          title: const Text('下载完成'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.check_circle,
                    color: Theme.of(context).colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('新版本 ${updateInfo.version} 已下载完成'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '安装过程中应用将会退出',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '文件位置:',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      filePath,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => KazumiDialog.dismiss(),
              child: Text(
                '稍后安装',
                style: TextStyle(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            if (isDesktop())
              TextButton(
                onPressed: () {
                  KazumiDialog.dismiss(context: context);
                  _revealInFileManager(filePath);
                },
                child: const Text('打开文件夹'),
              ),
            TextButton(
              onPressed: () {
                KazumiDialog.dismiss();
                _installUpdate(
                    filePath, updateInfo.recommendedInstallationType);
              },
              child: const Text('立即安装'),
            ),
          ],
        );
      },
    );
  }

  Future<String> _downloadFile(String url, String version, String expectedHash,
      CancelToken cancelToken) async {
    final tempDir = await getTemporaryDirectory();
    return downloadUpdateFile(
      url: url,
      filePath: '${tempDir.path}/${_getFileNameFromUrl(url, version)}',
      expectedHash: expectedHash,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        _downloadProgress.value = total > 0 ? received / total : 0;
      },
    );
  }

  void _installUpdate(
      String filePath, InstallationType installationType) async {
    try {
      KazumiDialog.showToast(message: '准备安装更新，应用即将退出...');

      await Future.delayed(const Duration(seconds: 2));

      if (Platform.isWindows) {
        if (installationType == InstallationType.windowsExe) {
          await Process.start(
            filePath,
            const [],
            mode: ProcessStartMode.detached,
          );
          // 立即退出释放单实例互斥锁（kazumi.plus.win.mutex），避免 Inno Setup 判定应用仍在运行。
          exit(0);
        } else if (installationType == InstallationType.windowsMsix) {
          final Uri fileUri = Uri.file(filePath);
          if (await canLaunchUrl(fileUri)) {
            await launchUrl(fileUri);
          } else {
            throw 'Could not launch $fileUri';
          }
        } else {
          await Process.start('explorer.exe', [filePath], runInShell: true);
        }
        await Future.delayed(const Duration(seconds: 1));
        exit(0);
      } else if (Platform.isMacOS) {
        if (filePath.endsWith('.dmg')) {
          await Process.start('open', [filePath]);
          exit(0);
        }
      } else if (Platform.isAndroid) {
        final result = await OpenFilex.open(filePath);
        if (result.type != ResultType.done) {
          KazumiDialog.showToast(message: '无法打开安装文件: ${result.message}');
          return;
        }
      }
    } catch (e) {
      KazumiDialog.showToast(message: '启动安装程序失败: ${e.toString()}');
      KazumiLogger().e('Update: launch installer failed', error: e);
    }
  }

  void _revealInFileManager(String filePath) async {
    try {
      final type = await FileSystemEntity.type(filePath);
      String targetDirOrFile;
      if (type == FileSystemEntityType.notFound) {
        KazumiDialog.showToast(message: '文件或目录不存在');
        return;
      } else if (type == FileSystemEntityType.directory) {
        targetDirOrFile = filePath;
      } else {
        targetDirOrFile = File(filePath).parent.path;
      }

      if (Platform.isWindows) {
        if (type == FileSystemEntityType.file) {
          final arg = '/select,${filePath.replaceAll('/', r'\')}';
          await Process.start('explorer.exe', [arg], runInShell: true);
        } else {
          await Process.start(
              'explorer.exe', [targetDirOrFile.replaceAll('/', r'\')],
              runInShell: true);
        }
      } else if (Platform.isMacOS) {
        if (type == FileSystemEntityType.file) {
          await Process.start('open', ['-R', filePath]);
        } else {
          await Process.start('open', [targetDirOrFile]);
        }
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [targetDirOrFile]);
      } else {
        KazumiDialog.showToast(message: '此平台不支持通过此方法打开文件管理器');
      }
    } catch (e) {
      KazumiDialog.showToast(message: '无法打开文件管理器');
      KazumiLogger().w('Update: reveal in file manager failed', error: e);
    }
  }

  String _getFileNameFromUrl(String url, String version) {
    final uri = Uri.parse(url);
    final fileName = uri.pathSegments.last;

    if (fileName.isNotEmpty) {
      return fileName;
    }
    String extension = '';
    if (Platform.isWindows) {
      extension = '.exe';
    } else if (Platform.isMacOS) {
      extension = '.dmg';
    } else if (Platform.isLinux) {
      extension = '.deb';
    } else if (Platform.isAndroid) {
      extension = '.apk';
    }
    return 'Kazumi-Plus-$version$extension';
  }
}
