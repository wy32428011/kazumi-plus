import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/update_available_dialog.dart';
import 'package:kazumi/request/clients/download_http_client.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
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

  UpdateInfo({
    required this.version,
    required this.description,
    required this.downloadUrl,
    required this.releaseNotes,
    required this.publishedAt,
    this.installationType,
    this.availableInstallationTypes = const [],
    this.assets = const [],
  });
  InstallationType get recommendedInstallationType {
    if (availableInstallationTypes.isNotEmpty) {
      return availableInstallationTypes.first;
    }
    return installationType ?? InstallationType.unknown;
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

class AutoUpdater {
  static final AutoUpdater _instance = AutoUpdater._internal();

  factory AutoUpdater() => _instance;

  AutoUpdater._internal()
      : _updateUrlOverride = null,
        _currentVersionOverride = null,
        _textFetcher = null,
        _installationTypesDetector = null;

  @visibleForTesting
  AutoUpdater.forTesting({
    String? updateUrl,
    String? currentVersion,
    UpdateTextFetcher? textFetcher,
    List<InstallationType> Function()? installationTypesDetector,
  })  : _updateUrlOverride = updateUrl,
        _currentVersionOverride = currentVersion,
        _textFetcher = textFetcher,
        _installationTypesDetector = installationTypesDetector;

  final String? _updateUrlOverride;
  final String? _currentVersionOverride;
  final UpdateTextFetcher? _textFetcher;
  final List<InstallationType> Function()? _installationTypesDetector;

  final DownloadHttpClient _downloadClient = DownloadHttpClient.instance;

  String get _effectiveUpdateUrl {
    final raw = _updateUrlOverride ?? ApiEndpoints.latestApp;
    return ApiEndpoints.resolveUpdateUrl(raw);
  }

  String get _currentVersion => _currentVersionOverride ?? ApiEndpoints.version;

  Future<String> _fetchPlainText(
    String url, {
    Map<String, dynamic> headers = const {},
  }) {
    final fetcher = _textFetcher;
    if (fetcher != null) {
      return fetcher(url, headers: headers);
    }
    return _downloadClient.getPlain(url, headers: headers);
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
    final updateUrl = _effectiveUpdateUrl;
    if (updateUrl.isEmpty) return null;
    try {
      final data = await _latestRelease(updateUrl);

      final remoteVersion = (data['tag_name'] as String?)?.trim() ?? '';
      if (remoteVersion.isEmpty) {
        throw Exception('无效的响应数据');
      }

      if (needUpdate(_currentVersion, remoteVersion)) {
        final assets = data['assets'] is List ? data['assets'] as List : const [];
        final availableTypes = resolveAvailableInstallationTypes(
          _detectAvailableInstallationTypes(),
          assets,
        );

        final rawHtmlUrl = (data['html_url'] as String?)?.trim() ?? '';
        final releaseNotesUrl = rawHtmlUrl.isNotEmpty
            ? rawHtmlUrl
            : ApiEndpoints.deriveReleasePageUrl(
                updateUrl,
                tagName: remoteVersion,
              );
        final rawPublishedAt = (data['published_at'] as String?)?.trim() ?? '';
        final publishedAt = rawPublishedAt.isNotEmpty
            ? rawPublishedAt
            : (data['created_at'] as String?)?.trim() ?? '';

        return UpdateInfo(
          version: remoteVersion,
          description: (data['body'] as String?) ?? '发现新版本',
          downloadUrl: '',
          releaseNotes: releaseNotesUrl,
          publishedAt: publishedAt,
          installationType: availableTypes.first,
          availableInstallationTypes: availableTypes,
          assets: assets,
        );
      }

      return null;
    } catch (e) {
      KazumiLogger().e('Update: check for updates failed', error: e);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _latestRelease(String updateUrl) async {
    final raw = await _fetchPlainText(
      updateUrl,
      headers: buildReleaseApiHeaders(updateUrl),
    );
    final data = json.decode(raw);
    if (data is! Map) {
      throw Exception('Invalid update response');
    }
    return Map<String, dynamic>.from(data);
  }

  /// 优先使用 Asset 自带的 `digest`；Gitee 等无 `digest` 的源从同 Release 的 `SHA256SUMS.txt` 回退解析。
  Future<String> resolveExpectedHash(
    List<dynamic> assets,
    Map<String, dynamic> asset,
    UpdateDownloadSource source,
  ) async {
    final directHash = getUpdateFileHashFromAsset(asset);
    if (RegExp(r'^[a-f0-9]{64}$').hasMatch(directHash)) {
      return directHash;
    }

    final assetName = (asset['name'] as String?)?.trim() ?? '';
    final sumsAsset = findSha256SumsAsset(assets);
    if (assetName.isEmpty || sumsAsset == null) {
      return directHash;
    }

    var sumsUrl = getUpdateDownloadUrlFromAsset(sumsAsset, source);
    if (sumsUrl.isEmpty && source != UpdateDownloadSource.github) {
      sumsUrl =
          getUpdateDownloadUrlFromAsset(sumsAsset, UpdateDownloadSource.github);
    }
    if (sumsUrl.isEmpty) {
      return directHash;
    }

    try {
      final sumsText = await _fetchPlainText(sumsUrl);
      final parsed = findSha256InSums(sumsText, assetName);
      if (parsed.isNotEmpty) {
        return parsed;
      }
    } catch (e) {
      KazumiLogger().w(
        'Update: failed to fetch SHA256SUMS.txt fallback',
        error: e,
      );
    }
    return directHash;
  }

  Future<void> autoCheckForUpdates() async {
    if (_effectiveUpdateUrl.isEmpty) return;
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
    if (_effectiveUpdateUrl.isEmpty) {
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
      KazumiDialog.showToast(message: '检查更新失败');
    }
  }

  Future<void> _showUpdateDialog(UpdateInfo updateInfo,
      {bool isAutoCheck = false}) async {
    var disableAutoUpdate = false;
    final choice = await KazumiDialog.show<UpdateDialogChoice>(
      builder: (context) => UpdateAvailableDialog(
        updateInfo: updateInfo,
        onDisableAutoUpdateChanged:
            isAutoCheck ? (value) => disableAutoUpdate = value : null,
      ),
    );
    if (disableAutoUpdate) {
      GStorage.putSetting(SettingsKeys.autoUpdate, false);
      KazumiDialog.showToast(message: '已关闭自动更新');
    }
    if (choice != null) {
      _downloadUpdateWithType(updateInfo, choice.type, choice.source);
    }
  }

  Future<void> _downloadUpdateWithType(
      UpdateInfo updateInfo, InstallationType selectedType,
      UpdateDownloadSource source) async {
    try {
      if (!selectedType.downloadsInApp) {
        String releaseUrl = updateInfo.releaseNotes;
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

      final expectedHash = await resolveExpectedHash(
        updateInfo.assets,
        asset,
        source,
      );
      final downloadInfo = UpdateInfo(
        version: updateInfo.version,
        description: updateInfo.description,
        downloadUrl: downloadUrl,
        releaseNotes: updateInfo.releaseNotes,
        publishedAt: updateInfo.publishedAt,
        installationType: selectedType,
        availableInstallationTypes: [selectedType],
        assets: updateInfo.assets,
      );

      _downloadUpdate(downloadInfo, expectedHash);
    } catch (e) {
      KazumiDialog.showToast(message: '下载失败: ${e.toString()}');
      KazumiLogger().e('Update: download update failed', error: e);
    }
  }

  Future<void> _downloadUpdate(
      UpdateInfo updateInfo, String expectedHash) async {
    if (_downloadDialogs.isRunning) return;
    await _downloadDialogs.run((task) async {
      _downloadProgress.value = 0;
      final cancelToken = CancelToken();
      final downloadPath = await task.loading(
        action: () => _downloadFile(updateInfo.downloadUrl, updateInfo.version,
            expectedHash, cancelToken),
        onCancel: cancelToken.cancel,
        builder: (context) {
          return AlertDialog(
            title: const Text('正在下载更新'),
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

      KazumiDialog.show(
        builder: (context) {
          return AlertDialog(
            title: const Text('下载失败'),
            content: Text(errorMessage),
            actions: [
              TextButton(
                onPressed: () => KazumiDialog.dismiss(context: context),
                child: const Text('确定'),
              ),
            ],
          );
        },
      );

      KazumiLogger().e(
          'Update: download failed | source=${updateInfo.downloadUrl} | '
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
