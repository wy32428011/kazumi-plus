import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/request/core/network_exception.dart';
import 'package:kazumi/services/update/auto_updater.dart';
import 'package:kazumi/services/update/release_feed_parser.dart';
import 'package:kazumi/services/update/update_download_source.dart';
import 'package:kazumi/services/update/update_downloader.dart';
import 'package:kazumi/utils/version.dart';

void main() {
  group('needUpdate', () {
    test('handles leading v prefix and build metadata', () {
      expect(needUpdate('0.1.0', 'v0.2.0'), isTrue);
      expect(needUpdate('v0.1.0+1', 'v0.1.0+2'), isFalse);
      expect(needUpdate('0.1.0+1', '0.1.1+2'), isTrue);
      expect(needUpdate('v0.2.0', '0.1.9'), isFalse);
      expect(needUpdate('V1.0.0', 'v1.0.0'), isFalse);
    });

    test('handles prerelease versions according to semver precedence', () {
      expect(needUpdate('0.2.0-beta.1', '0.2.0'), isTrue);
      expect(needUpdate('0.2.0', '0.2.0-beta.1'), isFalse);
      expect(needUpdate('0.2.0-beta.1', '0.2.0-beta.2'), isTrue);
      expect(needUpdate('0.2.0-beta.2', '0.2.0-beta.10'), isTrue);
      expect(needUpdate('0.2.0-alpha.1', '0.2.0-beta.1'), isTrue);
    });

    test('returns false instead of throwing on invalid version strings', () {
      expect(needUpdate('0.1.0', 'invalid-tag'), isFalse);
      expect(needUpdate('', 'v0.2.0'), isFalse);
      expect(needUpdate('0.1.0', 'v0.2.'), isFalse);
    });
  });

  group('installation type detection and asset matching', () {
    final releaseAssets = <Map<String, dynamic>>[
      {
        'name': 'Kazumi-Plus-v0.2.0-windows-x64-setup.exe',
        'browser_download_url':
            'https://github.com/example/kazumi-plus/releases/download/v0.2.0/Kazumi-Plus-v0.2.0-windows-x64-setup.exe',
        'digest': 'sha256:1111',
      },
      {
        'name': 'Kazumi-Plus-v0.2.0-windows-x64.zip',
        'browser_download_url':
            'https://github.com/example/kazumi-plus/releases/download/v0.2.0/Kazumi-Plus-v0.2.0-windows-x64.zip',
      },
      {
        'name': 'Kazumi-Plus-v0.2.0-android-mobile-arm64.apk',
        'browser_download_url':
            'https://github.com/example/kazumi-plus/releases/download/v0.2.0/Kazumi-Plus-v0.2.0-android-mobile-arm64.apk',
      },
      {
        'name': 'Kazumi-Plus-v0.2.0-android-tv.apk',
        'browser_download_url':
            'https://github.com/example/kazumi-plus/releases/download/v0.2.0/Kazumi-Plus-v0.2.0-android-tv.apk',
      },
      {
        'name': 'Kazumi-Plus-v0.2.0-macos.dmg',
        'browser_download_url':
            'https://github.com/example/kazumi-plus/releases/download/v0.2.0/Kazumi-Plus-v0.2.0-macos.dmg',
      },
      {
        'name': 'Kazumi-Plus-v0.2.0-ios.ipa',
        'browser_download_url':
            'https://github.com/example/kazumi-plus/releases/download/v0.2.0/Kazumi-Plus-v0.2.0-ios.ipa',
      },
    ];

    test('Windows prefers EXE installer and keeps ZIP as fallback', () {
      final types = detectAvailableInstallationTypes(
        isWindows: true,
        isLinux: false,
        isMacOS: false,
        isIOS: false,
        isAndroid: false,
        isTelevisionBuild: false,
      );
      expect(
        types,
        equals([
          InstallationType.windowsExe,
          InstallationType.windowsPortable,
        ]),
      );

      final exeAsset =
          getUpdateAssetForType(releaseAssets, InstallationType.windowsExe);
      expect(exeAsset?['name'], 'Kazumi-Plus-v0.2.0-windows-x64-setup.exe');
      expect(getUpdateFileHashFromAsset(exeAsset!), '1111');

      final zipAsset = getUpdateAssetForType(
          releaseAssets, InstallationType.windowsPortable);
      expect(zipAsset?['name'], 'Kazumi-Plus-v0.2.0-windows-x64.zip');
    });

    test('Android distinguishes mobile and TV packages', () {
      final mobileTypes = detectAvailableInstallationTypes(
        isWindows: false,
        isLinux: false,
        isMacOS: false,
        isIOS: false,
        isAndroid: true,
        isTelevisionBuild: false,
      );
      final tvTypes = detectAvailableInstallationTypes(
        isWindows: false,
        isLinux: false,
        isMacOS: false,
        isIOS: false,
        isAndroid: true,
        isTelevisionBuild: true,
      );

      expect(mobileTypes, equals([InstallationType.androidMobileApk]));
      expect(tvTypes, equals([InstallationType.androidTvApk]));

      expect(
        getUpdateAssetForType(releaseAssets, InstallationType.androidMobileApk)
            ?['name'],
        'Kazumi-Plus-v0.2.0-android-mobile-arm64.apk',
      );
      expect(
        getUpdateAssetForType(releaseAssets, InstallationType.androidTvApk)
            ?['name'],
        'Kazumi-Plus-v0.2.0-android-tv.apk',
      );
    });

    test('iOS does not match in-app asset and falls back to release page', () {
      expect(InstallationType.ios.downloadsInApp, isFalse);
      expect(
        getUpdateAssetForType(releaseAssets, InstallationType.ios),
        isNull,
      );
    });

    test('resolveAvailableInstallationTypes filters to assets present in release',
        () {
      final zipOnlyAssets = [releaseAssets[1]];
      final resolved = resolveAvailableInstallationTypes(
        const [InstallationType.windowsExe, InstallationType.windowsPortable],
        zipOnlyAssets,
      );
      expect(resolved, equals([InstallationType.windowsPortable]));
    });
  });

  group('getAvailableUpdateDownloadSources and labels', () {
    test('defaults to GitHub when mirror_download_url is absent', () {
      final githubOnlyAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.2.0-windows-x64-setup.exe',
        'browser_download_url': 'https://github.com/example/file.exe',
      };
      expect(
        getAvailableUpdateDownloadSources(githubOnlyAsset),
        equals([UpdateDownloadSource.github]),
      );
      expect(
        getUpdateDownloadSourceLabel(
          UpdateDownloadSource.github,
          githubOnlyAsset,
        ),
        equals('GitHub'),
      );
    });

    test('labels Gitee primary download URL as Gitee', () {
      final giteeAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'browser_download_url':
            'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
      };
      expect(
        getAvailableUpdateDownloadSources(giteeAsset),
        equals([UpdateDownloadSource.gitee]),
      );
      expect(
        getUpdateDownloadUrlFromAsset(giteeAsset, UpdateDownloadSource.gitee),
        equals(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        ),
      );
      expect(
        getUpdateDownloadUrlFromAsset(giteeAsset, UpdateDownloadSource.github),
        isEmpty,
      );
      expect(
        getUpdateDownloadSourceLabel(
          UpdateDownloadSource.gitee,
          giteeAsset,
        ),
        equals('Gitee'),
      );
    });

    test('lists Gitee and GitHub when dual-source URLs exist', () {
      final dualPlatformAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'gitee_download_url':
            'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'github_download_url':
            'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
      };
      expect(
        getAvailableUpdateDownloadSources(dualPlatformAsset),
        equals([UpdateDownloadSource.gitee, UpdateDownloadSource.github]),
      );
      expect(
        getUpdateDownloadUrlFromAsset(
          dualPlatformAsset,
          UpdateDownloadSource.gitee,
        ),
        contains('gitee.com'),
      );
      expect(
        getUpdateDownloadUrlFromAsset(
          dualPlatformAsset,
          UpdateDownloadSource.github,
        ),
        contains('github.com'),
      );
      expect(
        resolvePreferredUpdateDownloadSource(
          getAvailableUpdateDownloadSources(dualPlatformAsset),
          UpdateDownloadSource.github,
        ),
        equals(UpdateDownloadSource.github),
      );
    });

    test('does not leak explicit Gitee asset browser_download_url to GitHub', () {
      final giteeCdnAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'gitee_download_url': 'https://cdn.example.com/file.exe',
        'browser_download_url': 'https://cdn.example.com/file.exe',
      };
      expect(
        getAvailableUpdateDownloadSources(giteeCdnAsset),
        equals([UpdateDownloadSource.gitee]),
      );
      expect(
        getUpdateDownloadUrlFromAsset(
          giteeCdnAsset,
          UpdateDownloadSource.github,
        ),
        isEmpty,
      );
    });

    test('lists mirror and GitHub when both URLs exist', () {
      final dualAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.2.0-windows-x64-setup.exe',
        'mirror_download_url': 'https://mirror.example.com/file.exe',
        'browser_download_url': 'https://github.com/example/file.exe',
      };
      expect(
        getAvailableUpdateDownloadSources(dualAsset),
        equals([UpdateDownloadSource.mirror, UpdateDownloadSource.github]),
      );
      expect(
        getUpdateDownloadSourceLabel(UpdateDownloadSource.mirror, dualAsset),
        equals('镜像'),
      );
      expect(
        getUpdateDownloadSourceLabel(UpdateDownloadSource.github, dualAsset),
        equals('GitHub'),
      );
    });
  });

  group('ApiEndpoints update channel configuration', () {
    test('defaults to independent Gitee and GitHub dual Kazumi Plus release endpoints',
        () {
      expect(ApiEndpoints.isUpdateConfigured, isTrue);
      expect(ApiEndpoints.hasMultipleUpdateSources, isTrue);
      expect(
        ApiEndpoints.defaultPlusUpdateUrl,
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/latest'),
      );
      expect(
        ApiEndpoints.legacyDefaultGiteeApiUpdateUrl,
        equals(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
      );
      expect(
        ApiEndpoints.defaultGithubUpdateUrl,
        equals(
          'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
        ),
      );
      expect(
        ApiEndpoints.effectiveUpdateUrls,
        equals([
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ]),
      );
      expect(
        ApiEndpoints.effectiveLatestApp,
        equals(ApiEndpoints.defaultPlusUpdateUrl),
      );
      expect(
        ApiEndpoints.isUpstreamKazumiUpdateUrl(ApiEndpoints.effectiveLatestApp),
        isFalse,
      );
      expect(
        ApiEndpoints.releasePageUrl,
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases'),
      );
    });

    test('resolveUpdateUrls handles dual defaults, overrides, and disabling', () {
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: ApiEndpoints.defaultGiteeUpdateUrl,
          hasPrimaryOverride: false,
          githubRaw: ApiEndpoints.defaultGithubUpdateUrl,
          hasGithubOverride: false,
        ),
        equals([
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ]),
      );
      // 仅显式传入默认 Gitee 源（网页版或历史 API 地址）时仍自动配对默认 GitHub 源
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: ApiEndpoints.defaultGiteeUpdateUrl,
          hasPrimaryOverride: true,
          githubRaw: ApiEndpoints.defaultGithubUpdateUrl,
          hasGithubOverride: false,
        ),
        equals([
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ]),
      );
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: ApiEndpoints.legacyDefaultGiteeApiUpdateUrl,
          hasPrimaryOverride: true,
          githubRaw: ApiEndpoints.defaultGithubUpdateUrl,
          hasGithubOverride: false,
        ),
        equals([
          ApiEndpoints.legacyDefaultGiteeApiUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ]),
      );
      // 显式传空串关闭应用内更新检测
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: '',
          hasPrimaryOverride: true,
          githubRaw: ApiEndpoints.defaultGithubUpdateUrl,
          hasGithubOverride: false,
        ),
        isEmpty,
      );
      // 显式传入自定义第三方更新源且未覆盖 GitHub 源时保持隔离
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: 'https://updates.example.com/latest.json',
          hasPrimaryOverride: true,
          githubRaw: ApiEndpoints.defaultGithubUpdateUrl,
          hasGithubOverride: false,
        ),
        equals(['https://updates.example.com/latest.json']),
      );
      // 显式传入上游原版渠道被拦截
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: 'https://api.github.com/repos/Predidit/Kazumi/releases/latest',
          hasPrimaryOverride: true,
          githubRaw: ApiEndpoints.defaultGithubUpdateUrl,
          hasGithubOverride: false,
        ),
        isEmpty,
      );
      // 同时覆盖双源时按顺序去重返回
      expect(
        ApiEndpoints.resolveUpdateUrls(
          primaryRaw: 'https://gitee.com/api/v5/repos/fork-user/kazumi-plus/releases/latest',
          hasPrimaryOverride: true,
          githubRaw: 'https://api.github.com/repos/fork-user/kazumi-plus/releases/latest',
          hasGithubOverride: true,
        ),
        equals([
          'https://gitee.com/api/v5/repos/fork-user/kazumi-plus/releases/latest',
          'https://api.github.com/repos/fork-user/kazumi-plus/releases/latest',
        ]),
      );
    });

    test('resolveUpdateUrl validates scheme and blocks upstream Predidit/Kazumi', () {
      expect(ApiEndpoints.resolveUpdateUrl(''), isEmpty);
      expect(ApiEndpoints.resolveUpdateUrl('   '), isEmpty);
      expect(ApiEndpoints.resolveUpdateUrl('ftp://example.com/latest'), isEmpty);
      expect(
        ApiEndpoints.resolveUpdateUrl(
          'https://api.github.com/repos/Predidit/Kazumi/releases/latest',
        ),
        isEmpty,
      );
      expect(
        ApiEndpoints.resolveUpdateUrl(
          'https://api.github.com/repos/predidit/kazumi/releases/latest',
        ),
        isEmpty,
      );
      expect(
        ApiEndpoints.resolveUpdateUrl('https://github.com/Predidit/Kazumi/releases'),
        isEmpty,
      );
      expect(
        ApiEndpoints.resolveUpdateUrl(
          '  https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest  ',
        ),
        equals(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
      );
      expect(
        ApiEndpoints.resolveUpdateUrl(
          '  https://api.github.com/repos/custom-owner/kazumi-plus/releases/latest  ',
        ),
        equals(
          'https://api.github.com/repos/custom-owner/kazumi-plus/releases/latest',
        ),
      );
    });

    test('deriveReleasePageUrl converts Gitee and GitHub API and web endpoints to web URLs', () {
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/latest',
          tagName: 'v0.2.12',
        ),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
          tagName: 'v0.2.5',
        ),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.5'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
        ),
        equals('https://github.com/wy32428011/kazumi-plus/releases'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
          tagName: 'v0.2.5',
        ),
        equals('https://github.com/wy32428011/kazumi-plus/releases/tag/v0.2.5'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://github.com/wy32428011/kazumi-plus/releases/latest',
          tagName: 'v0.2.12',
        ),
        equals('https://github.com/wy32428011/kazumi-plus/releases/tag/v0.2.12'),
      );
      expect(
        ApiEndpoints.deriveGiteeWebLatestReleaseUrl(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/latest'),
      );
      expect(
        ApiEndpoints.deriveGiteeApiLatestReleaseUrl(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
        equals(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
      );
      expect(
        ApiEndpoints.deriveGithubWebLatestReleaseUrl(
          'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
        ),
        equals('https://github.com/wy32428011/kazumi-plus/releases/latest'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl('https://updates.example.com/latest.json'),
        equals('https://updates.example.com/latest.json'),
      );
      expect(
        ApiEndpoints.deriveReleasePageUrl(
          'https://api.github.com/repos/Predidit/Kazumi/releases/latest',
        ),
        isEmpty,
      );
    });
  });

  group('SHA256SUMS parsing and fallback', () {
    const validSha =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
    const secondSha =
        'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';

    test('parseSha256Sums parses standard and binary checksum formats', () {
      const sumsContent = '''
# Kazumi Plus checksums
$validSha  Kazumi-Plus-v0.3.0-windows-x64-setup.exe
$secondSha *./Kazumi-Plus-v0.3.0-android-mobile-arm64.apk
short-hash  invalid.zip
''';

      expect(
        findSha256InSums(
          sumsContent,
          'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        ),
        equals(validSha),
      );
      expect(
        findSha256InSums(
          sumsContent,
          'kazumi-plus-v0.3.0-android-mobile-arm64.apk',
        ),
        equals(secondSha),
      );
      expect(findSha256InSums(sumsContent, 'invalid.zip'), isEmpty);
    });

    test('resolveExpectedHash falls back to SHA256SUMS.txt when digest is absent', () async {
      final fetchedUrls = <String>[];
      final updater = AutoUpdater.forTesting(
        textFetcher: (url, {headers = const {}}) async {
          fetchedUrls.add(url);
          return '$validSha  Kazumi-Plus-v0.3.0-windows-x64-setup.exe\n';
        },
      );
      final targetAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'browser_download_url':
            'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
      };
      final assets = [
        targetAsset,
        <String, dynamic>{
          'name': 'SHA256SUMS.txt',
          'browser_download_url':
              'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
        },
      ];

      final resolved = await updater.resolveExpectedHash(
        assets,
        targetAsset,
        UpdateDownloadSource.github,
      );
      expect(resolved, equals(validSha));
      expect(
        fetchedUrls,
        equals([
          'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
        ]),
      );
    });

    test('resolveExpectedHash uses asset digest directly without extra fetch', () async {
      var fetched = false;
      final updater = AutoUpdater.forTesting(
        textFetcher: (url, {headers = const {}}) async {
          fetched = true;
          return '';
        },
      );
      final targetAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'digest': 'sha256:$validSha',
      };

      final resolved = await updater.resolveExpectedHash(
        [targetAsset],
        targetAsset,
        UpdateDownloadSource.github,
      );
      expect(resolved, equals(validSha));
      expect(fetched, isFalse);
    });

    test('getUpdateDownloadErrorMessage exposes missing SHA256 argument error', () {
      expect(
        getUpdateDownloadErrorMessage(ArgumentError('更新缺少有效的 SHA256 校验值')),
        equals('更新缺少有效的 SHA256 校验值'),
      );
    });
  });

  group('AutoUpdater.checkForUpdates', () {
    test('detects newer Gitee release, derives release page and resolves SHA256SUMS', () async {
      const validSha =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      String? requestedUrl;
      Map<String, dynamic>? requestedHeaders;
      final fetchedUrls = <String>[];
      final updater = AutoUpdater.forTesting(
        updateUrl:
            'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        currentVersion: '0.2.5',
        installationTypesDetector: () => const [
          InstallationType.windowsExe,
          InstallationType.windowsPortable,
        ],
        textFetcher: (url, {headers = const {}}) async {
          fetchedUrls.add(url);
          if (url.endsWith('/SHA256SUMS.txt')) {
            return '$validSha  Kazumi-Plus-v0.3.0-windows-x64-setup.exe\n';
          }
          requestedUrl = url;
          requestedHeaders = headers;
          return json.encode({
            'tag_name': 'v0.3.0',
            'body': 'Gitee 新版本说明',
            'created_at': '2026-11-30T08:00:00+08:00',
            'assets': [
              {
                'name': 'SHA256SUMS.txt',
                'browser_download_url':
                    'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
              },
              {
                'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                'browser_download_url':
                    'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
              },
              {
                'name': 'Kazumi-Plus-v0.3.0-windows-x64.zip',
                'browser_download_url':
                    'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64.zip',
              },
              {
                'name': 'v0.3.0.zip',
                'browser_download_url':
                    'https://gitee.com/ZoomEnterprise/kazumi-plus/archive/refs/tags/v0.3.0.zip',
              },
              {
                'name': 'v0.3.0.tar.gz',
                'browser_download_url':
                    'https://gitee.com/ZoomEnterprise/kazumi-plus/archive/refs/tags/v0.3.0.tar.gz',
              },
            ],
          });
        },
      );

      final info = await updater.checkForUpdates();
      expect(
        requestedUrl,
        equals(
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
        ),
      );
      expect(requestedHeaders, equals({'Accept': 'application/json'}));
      expect(requestedHeaders?.containsKey('X-GitHub-Api-Version'), isFalse);
      expect(info, isNotNull);
      expect(info!.version, equals('v0.3.0'));
      expect(info.description, equals('Gitee 新版本说明'));
      expect(
        info.releaseNotes,
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.3.0'),
      );
      expect(info.publishedAt, equals('2026-11-30T08:00:00+08:00'));
      expect(
        info.recommendedInstallationType,
        equals(InstallationType.windowsExe),
      );
      expect(
        info.availableInstallationTypes,
        equals([
          InstallationType.windowsExe,
          InstallationType.windowsPortable,
        ]),
      );

      final exeAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsExe);
      final zipAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsPortable);
      expect(exeAsset?['name'], 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe');
      expect(zipAsset?['name'], 'Kazumi-Plus-v0.3.0-windows-x64.zip');
      expect(
        await updater.resolveExpectedHash(
          info.assets,
          exeAsset!,
          UpdateDownloadSource.gitee,
        ),
        equals(validSha),
      );
      expect(
        fetchedUrls,
        equals([
          'https://gitee.com/api/v5/repos/ZoomEnterprise/kazumi-plus/releases/latest',
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
        ]),
      );
    });

    test('merges Gitee and GitHub dual sources when both serve same version',
        () async {
      const validSha =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final requestedHeadersByUrl = <String, Map<String, dynamic>>{};
      final updater = AutoUpdater.forTesting(
        updateUrls: const [
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ],
        currentVersion: '0.2.5',
        preferredDownloadSource: UpdateDownloadSource.gitee,
        installationTypesDetector: () => const [
          InstallationType.windowsExe,
          InstallationType.windowsPortable,
        ],
        textFetcher: (url, {headers = const {}}) async {
          requestedHeadersByUrl[url] = headers;
          if (url == ApiEndpoints.defaultGiteeUpdateUrl) {
            return json.encode({
              'tag_name': 'v0.3.0',
              'body': 'Gitee 发布说明',
              'created_at': '2026-12-01T08:00:00+08:00',
              'assets': [
                {
                  'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                  'browser_download_url':
                      'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                },
                {
                  'name': 'SHA256SUMS.txt',
                  'browser_download_url':
                      'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
                },
              ],
            });
          }
          if (url == ApiEndpoints.defaultGithubUpdateUrl) {
            return json.encode({
              'tag_name': 'v0.3.0',
              'body': 'GitHub 发布说明',
              'html_url':
                  'https://github.com/wy32428011/kazumi-plus/releases/tag/v0.3.0',
              'published_at': '2026-12-01T00:00:00Z',
              'assets': [
                {
                  'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                  'browser_download_url':
                      'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                  'digest': 'sha256:$validSha',
                },
                {
                  'name': 'Kazumi-Plus-v0.3.0-windows-x64.zip',
                  'browser_download_url':
                      'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64.zip',
                },
                {
                  'name': 'SHA256SUMS.txt',
                  'browser_download_url':
                      'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
                },
              ],
            });
          }
          throw StateError('Unexpected url: $url');
        },
      );

      final info = await updater.checkForUpdates();
      expect(info, isNotNull);
      expect(
        requestedHeadersByUrl.keys,
        containsAll([
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ]),
      );
      expect(
        requestedHeadersByUrl[ApiEndpoints.defaultGiteeUpdateUrl]
            ?.containsKey('X-GitHub-Api-Version'),
        isFalse,
      );
      expect(
        requestedHeadersByUrl[ApiEndpoints.defaultGithubUpdateUrl]?['Accept'],
        contains('application/vnd.github+json'),
      );
      expect(info!.version, equals('v0.3.0'));
      expect(
        info.detectedSources,
        equals([UpdateDownloadSource.gitee, UpdateDownloadSource.github]),
      );
      expect(
        info.releasePageUrlFor(UpdateDownloadSource.gitee),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.3.0'),
      );
      expect(
        info.releasePageUrlFor(UpdateDownloadSource.github),
        equals('https://github.com/wy32428011/kazumi-plus/releases/tag/v0.3.0'),
      );

      final exeAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsExe);
      expect(
        getAvailableUpdateDownloadSources(exeAsset),
        equals([UpdateDownloadSource.gitee, UpdateDownloadSource.github]),
      );
      expect(getUpdateFileHashFromAsset(exeAsset!), equals(validSha));

      // ZIP 仅存在于 GitHub 时不误暴露 Gitee 源
      final zipAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsPortable);
      expect(
        getAvailableUpdateDownloadSources(zipAsset),
        equals([UpdateDownloadSource.github]),
      );
    });

    test('selects highest version without mixing stale assets from lagging source',
        () async {
      final updater = AutoUpdater.forTesting(
        updateUrls: const [
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ],
        currentVersion: '0.2.5',
        installationTypesDetector: () => const [InstallationType.windowsExe],
        textFetcher: (url, {headers = const {}}) async {
          if (url == ApiEndpoints.defaultGiteeUpdateUrl) {
            return json.encode({
              'tag_name': 'v0.3.0',
              'body': '旧版本 Gitee',
              'assets': [
                {
                  'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                  'browser_download_url':
                      'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                },
              ],
            });
          }
          return json.encode({
            'tag_name': 'v0.3.1',
            'body': '新版本 GitHub',
            'html_url':
                'https://github.com/wy32428011/kazumi-plus/releases/tag/v0.3.1',
            'assets': [
              {
                'name': 'Kazumi-Plus-v0.3.1-windows-x64-setup.exe',
                'browser_download_url':
                    'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.1/Kazumi-Plus-v0.3.1-windows-x64-setup.exe',
              },
            ],
          });
        },
      );

      final info = await updater.checkForUpdates();
      expect(info, isNotNull);
      expect(info!.version, equals('v0.3.1'));
      expect(info.detectedSources, equals([UpdateDownloadSource.github]));
      final exeAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsExe);
      expect(exeAsset?['name'], equals('Kazumi-Plus-v0.3.1-windows-x64-setup.exe'));
      expect(
        getAvailableUpdateDownloadSources(exeAsset),
        equals([UpdateDownloadSource.github]),
      );
    });

    test('falls back cleanly when one of Gitee or GitHub fails', () async {
      final updater = AutoUpdater.forTesting(
        updateUrls: const [
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ],
        currentVersion: '0.2.5',
        installationTypesDetector: () => const [InstallationType.androidMobileApk],
        textFetcher: (url, {headers = const {}}) async {
          if (isGiteeUpdateUrl(url)) {
            throw Exception('Gitee timeout');
          }
          return json.encode({
            'tag_name': 'v0.3.0',
            'body': 'GitHub 容灾版本',
            'assets': [
              {
                'name': 'Kazumi-Plus-v0.3.0-android-mobile-arm64.apk',
                'browser_download_url':
                    'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-android-mobile-arm64.apk',
              },
            ],
          });
        },
      );

      final info = await updater.checkForUpdates();
      expect(info, isNotNull);
      expect(info!.version, equals('v0.3.0'));
      expect(info.detectedSources, equals([UpdateDownloadSource.github]));
    });

    test('returns ready source after grace timeout when secondary source hangs',
        () async {
      final hangingGithub = Completer<String>();
      final updater = AutoUpdater.forTesting(
        updateUrls: const [
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ],
        currentVersion: '0.2.5',
        secondarySourceGraceTimeout: const Duration(milliseconds: 40),
        installationTypesDetector: () => const [InstallationType.windowsExe],
        textFetcher: (url, {headers = const {}}) async {
          if (url == ApiEndpoints.defaultGiteeUpdateUrl) {
            return json.encode({
              'tag_name': 'v0.3.0',
              'body': 'Gitee 快速返回',
              'assets': [
                {
                  'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                  'browser_download_url':
                      'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                },
              ],
            });
          }
          return hangingGithub.future;
        },
      );

      final info = await updater.checkForUpdates();
      expect(info, isNotNull);
      expect(info!.version, equals('v0.3.0'));
      expect(info.detectedSources, equals([UpdateDownloadSource.gitee]));
    });

    test('rethrows when both Gitee and GitHub fail', () async {
      final updater = AutoUpdater.forTesting(
        updateUrls: const [
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ],
        currentVersion: '0.2.5',
        textFetcher: (url, {headers = const {}}) async {
          throw Exception('network down: $url');
        },
      );

      await expectLater(updater.checkForUpdates(), throwsException);
    });

    test('resolveExpectedHash falls back to alternate source SHA256SUMS.txt',
        () async {
      const validSha =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final fetchedUrls = <String>[];
      final updater = AutoUpdater.forTesting(
        textFetcher: (url, {headers = const {}}) async {
          fetchedUrls.add(url);
          if (url.contains('gitee.com')) {
            throw Exception('Gitee sums unavailable');
          }
          return '$validSha  Kazumi-Plus-v0.3.0-windows-x64-setup.exe\n';
        },
      );

      final targetAsset = <String, dynamic>{
        'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'gitee_download_url':
            'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
        'github_download_url':
            'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
      };
      final sumsAsset = <String, dynamic>{
        'name': 'SHA256SUMS.txt',
        'gitee_download_url':
            'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
        'github_download_url':
            'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
      };

      final resolved = await updater.resolveExpectedHash(
        [targetAsset, sumsAsset],
        targetAsset,
        UpdateDownloadSource.gitee,
      );
      expect(resolved, equals(validSha));
      expect(
        fetchedUrls,
        equals([
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
          'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/SHA256SUMS.txt',
        ]),
      );
    });

    test('detects newer GitHub release and sends GitHub API headers', () async {
      String? requestedUrl;
      Map<String, dynamic>? requestedHeaders;
      final updater = AutoUpdater.forTesting(
        updateUrl:
            'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
        currentVersion: '0.2.0',
        installationTypesDetector: () => const [
          InstallationType.windowsExe,
          InstallationType.windowsPortable,
        ],
        textFetcher: (url, {headers = const {}}) async {
          requestedUrl = url;
          requestedHeaders = headers;
          return json.encode({
            'tag_name': 'v0.3.0',
            'body': '新版本说明',
            'html_url':
                'https://github.com/wy32428011/kazumi-plus/releases/tag/v0.3.0',
            'published_at': '2026-11-28T00:00:00Z',
            'assets': [
              {
                'name': 'Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                'browser_download_url':
                    'https://github.com/wy32428011/kazumi-plus/releases/download/v0.3.0/Kazumi-Plus-v0.3.0-windows-x64-setup.exe',
                'digest':
                    'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
              },
            ],
          });
        },
      );

      final info = await updater.checkForUpdates();
      expect(
        requestedUrl,
        equals(
          'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
        ),
      );
      expect(
        requestedHeaders?['Accept'],
        contains('application/vnd.github+json'),
      );
      expect(info, isNotNull);
      expect(info!.version, equals('v0.3.0'));
      expect(info.description, equals('新版本说明'));
      expect(
        info.recommendedInstallationType,
        equals(InstallationType.windowsExe),
      );
      expect(
        info.availableInstallationTypes,
        equals([InstallationType.windowsExe]),
      );
    });

    test('returns null when already on latest version', () async {
      final updater = AutoUpdater.forTesting(
        updateUrl:
            'https://api.github.com/repos/wy32428011/kazumi-plus/releases/latest',
        currentVersion: '0.2.0',
        textFetcher: (url, {headers = const {}}) async => json.encode({
          'tag_name': 'v0.2.0',
          'assets': const [],
        }),
      );

      expect(await updater.checkForUpdates(), isNull);
    });

    test('skips request when updateUrl is empty or points to upstream Kazumi', () async {
      var calls = 0;
      for (final blockedUrl in [
        '',
        'https://api.github.com/repos/Predidit/Kazumi/releases/latest',
      ]) {
        final updater = AutoUpdater.forTesting(
          updateUrl: blockedUrl,
          currentVersion: '0.1.0',
          textFetcher: (url, {headers = const {}}) async {
            calls++;
            return '{}';
          },
        );
        expect(await updater.checkForUpdates(), isNull);
      }
      expect(calls, equals(0));
    });

    test('parses Gitee web JSON payload with attach_files and filters censored files',
        () async {
      final updater = AutoUpdater.forTesting(
        updateUrl: ApiEndpoints.defaultGiteeUpdateUrl,
        currentVersion: '0.2.11',
        installationTypesDetector: () => const [
          InstallationType.windowsExe,
          InstallationType.windowsPortable,
        ],
        textFetcher: (url, {headers = const {}}) async {
          expect(url, equals(ApiEndpoints.defaultGiteeUpdateUrl));
          expect(headers['Accept'], equals('application/json'));
          return json.encode({
            'release': {
              'tag': {'name': 'v0.2.12'},
              'release': {
                'title': 'Kazumi Plus v0.2.12',
                'path': '/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12',
                'created_at': '2026-12-02T06:12:08+08:00',
                'description': '# Kazumi Plus v0.2.12\n- 优化直播低延迟',
                'attach_files': [
                  {
                    'name': 'SHA256SUMS.txt',
                    'download_url':
                        '/ZoomEnterprise/kazumi-plus/attach_files/1/download/SHA256SUMS.txt',
                    'cli_download_url':
                        'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/SHA256SUMS.txt',
                    'censor_failed': false,
                  },
                  {
                    'name': 'Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                    'download_url':
                        '/ZoomEnterprise/kazumi-plus/attach_files/2/download/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                    'cli_download_url':
                        'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                    'censor_failed': false,
                  },
                  {
                    'name': 'Kazumi-Plus-v0.2.12-windows-x64.zip',
                    'download_url':
                        '/ZoomEnterprise/kazumi-plus/attach_files/3/download/Kazumi-Plus-v0.2.12-windows-x64.zip',
                    'censor_failed': false,
                  },
                  {
                    'name': 'Kazumi-Plus-v0.2.12-blocked.exe',
                    'cli_download_url':
                        'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-blocked.exe',
                    'censor_failed': true,
                  },
                ],
              },
            },
          });
        },
      );

      final info = await updater.checkForUpdates();
      expect(info, isNotNull);
      expect(info!.version, equals('v0.2.12'));
      expect(info.description, contains('优化直播低延迟'));
      expect(info.publishedAt, equals('2026-12-02T06:12:08+08:00'));
      expect(
        info.releasePageUrlFor(UpdateDownloadSource.gitee),
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12'),
      );
      expect(info.detectedSources, equals([UpdateDownloadSource.gitee]));

      final exeAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsExe);
      expect(
        getUpdateDownloadUrlFromAsset(exeAsset, UpdateDownloadSource.gitee),
        equals(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
        ),
      );
      final zipAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsPortable);
      expect(
        getUpdateDownloadUrlFromAsset(zipAsset, UpdateDownloadSource.gitee),
        equals(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/attach_files/3/download/Kazumi-Plus-v0.2.12-windows-x64.zip',
        ),
      );
      expect(
        info.assets.any((a) => (a as Map)['name'] == 'Kazumi-Plus-v0.2.12-blocked.exe'),
        isFalse,
      );
    });

    test('falls back to Gitee web release JSON when legacy Gitee API returns 403',
        () async {
      final requestedUrls = <String>[];
      final updater = AutoUpdater.forTesting(
        updateUrl: ApiEndpoints.legacyDefaultGiteeApiUpdateUrl,
        currentVersion: '0.2.11',
        installationTypesDetector: () => const [InstallationType.windowsExe],
        textFetcher: (url, {headers = const {}}) async {
          requestedUrls.add(url);
          if (url == ApiEndpoints.legacyDefaultGiteeApiUpdateUrl) {
            throw const NetworkException(
              type: NetworkExceptionType.badResponse,
              message: '服务器异常，请稍后重试！',
              statusCode: 403,
            );
          }
          if (url == ApiEndpoints.defaultGiteeUpdateUrl) {
            return json.encode({
              'release': {
                'tag': {'name': 'v0.2.12'},
                'release': {
                  'path': '/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12',
                  'created_at': '2026-12-02T06:12:08+08:00',
                  'description': 'Gitee 网页版回退成功',
                  'attach_files': [
                    {
                      'name': 'Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                      'cli_download_url':
                          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                    },
                  ],
                },
              },
            });
          }
          throw StateError('Unexpected url: $url');
        },
      );

      final info = await updater.checkForUpdates();
      expect(
        requestedUrls,
        equals([
          ApiEndpoints.legacyDefaultGiteeApiUpdateUrl,
          ApiEndpoints.defaultGiteeUpdateUrl,
        ]),
      );
      expect(info, isNotNull);
      expect(info!.version, equals('v0.2.12'));
      expect(info.description, equals('Gitee 网页版回退成功'));
      expect(info.detectedSources, equals([UpdateDownloadSource.gitee]));
    });

    test('parses Gitee web HTML fallback when Gitee returns HTML instead of JSON',
        () {
      const sampleGiteeHtml = '''
<html>
  <head>
    <meta property="og:url" content="https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12">
  </head>
  <body>
    <div class="release-tag-item">
      <a class="title" href="/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12">Kazumi Plus v0.2.12</a>
      <span class="release-time" data-commit-date="2026-12-02 00:11:03 +0800">
        2026-12-02 06:12
      </span>
      <span class="tag-name" data-tag-name="v0.2.12"><span>v0.2.12</span></span>
      <div class="markdown-body">
        <rich-markdown-renderer>
          <textarea class="content" style="display:none;"># Kazumi Plus v0.2.12&#x000A;&#x000A;- HTML 实体 &gt;= 550 KB/s</textarea>
        </rich-markdown-renderer>
      </div>
      <div class="releases-download-list">
        <div class="item">
          <a href="/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/SHA256SUMS.txt">SHA256SUMS.txt</a>
        </div>
        <div class="item">
          <a href="/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe">Kazumi-Plus-v0.2.12-windows-x64-setup.exe</a>
        </div>
        <div class="item">
          <a class="download-archive" href="/ZoomEnterprise/kazumi-plus/archive/refs/tags/v0.2.12.zip">Source code (zip)</a>
        </div>
      </div>
    </div>
  </body>
</html>
''';
      final parsed = parseReleasePayload(
        sampleGiteeHtml,
        requestUrl: ApiEndpoints.defaultGiteeUpdateUrl,
      );
      expect(parsed.source, equals(UpdateDownloadSource.gitee));
      expect(parsed.version, equals('v0.2.12'));
      expect(parsed.publishedAt, equals('2026-12-02 06:12'));
      expect(DateTime.tryParse(parsed.publishedAt), isNotNull);
      expect(parsed.description, contains('HTML 实体 >= 550 KB/s'));
      expect(
        parsed.releasePageUrl,
        equals('https://gitee.com/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12'),
      );
      expect(parsed.assets.length, equals(2));
      expect(
        parsed.assets.map((e) => e['name']),
        equals(['SHA256SUMS.txt', 'Kazumi-Plus-v0.2.12-windows-x64-setup.exe']),
      );
    });

    test('falls back to GitHub web + expanded_assets when GitHub API is rate-limited and merges with Gitee',
        () async {
      const validSha =
          'e55f905f90825488f74bc9bcd3d3d5f6e7a94f709e785e88c9b8eca937a464db';
      const githubLatestHtml = '''
<html>
  <head>
    <meta property="og:url" content="https://github.com/wy32428011/kazumi-plus/releases/tag/v0.2.12">
  </head>
  <body>
    <relative-time datetime="2026-12-01T22:11:24Z">01 Dec 22:11</relative-time>
    <div data-test-selector="body-content" class="markdown-body">
      <h1>Kazumi Plus v0.2.12</h1>
      <ul><li>GitHub 网页版更新说明</li></ul>
    </div>
    <include-fragment src="https://github.com/wy32428011/kazumi-plus/releases/expanded_assets/v0.2.12"></include-fragment>
  </body>
</html>
''';
      const githubExpandedAssetsHtml = '''
<ul>
  <li><a href="/wy32428011/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe">exe</a></li>
  <li><a href="/wy32428011/kazumi-plus/releases/download/v0.2.12/SHA256SUMS.txt">SHA256SUMS.txt</a></li>
</ul>
''';

      final requestedUrls = <String>[];
      final updater = AutoUpdater.forTesting(
        updateUrls: const [
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
        ],
        currentVersion: '0.2.11',
        preferredDownloadSource: UpdateDownloadSource.gitee,
        installationTypesDetector: () => const [InstallationType.windowsExe],
        textFetcher: (url, {headers = const {}}) async {
          requestedUrls.add(url);
          if (url == ApiEndpoints.defaultGiteeUpdateUrl) {
            return json.encode({
              'release': {
                'tag': {'name': 'v0.2.12'},
                'release': {
                  'path': '/ZoomEnterprise/kazumi-plus/releases/tag/v0.2.12',
                  'created_at': '2026-12-02T06:12:08+08:00',
                  'description': 'Gitee 网页版更新说明',
                  'attach_files': [
                    {
                      'name': 'Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                      'cli_download_url':
                          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
                    },
                    {
                      'name': 'SHA256SUMS.txt',
                      'cli_download_url':
                          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/SHA256SUMS.txt',
                    },
                  ],
                },
              },
            });
          }
          if (url == ApiEndpoints.defaultGithubUpdateUrl) {
            throw const NetworkException(
              type: NetworkExceptionType.badResponse,
              message: 'API rate limit exceeded',
              statusCode: 403,
            );
          }
          if (url == 'https://github.com/wy32428011/kazumi-plus/releases/latest') {
            expect(headers['Accept'], contains('text/html'));
            return githubLatestHtml;
          }
          if (url ==
              'https://github.com/wy32428011/kazumi-plus/releases/expanded_assets/v0.2.12') {
            return githubExpandedAssetsHtml;
          }
          if (url.endsWith('/SHA256SUMS.txt')) {
            return '$validSha  Kazumi-Plus-v0.2.12-windows-x64-setup.exe\n';
          }
          throw StateError('Unexpected url: $url');
        },
      );

      final info = await updater.checkForUpdates();
      expect(info, isNotNull);
      expect(info!.version, equals('v0.2.12'));
      expect(
        info.detectedSources,
        equals([UpdateDownloadSource.gitee, UpdateDownloadSource.github]),
      );
      final exeAsset =
          getUpdateAssetForType(info.assets, InstallationType.windowsExe);
      expect(
        getAvailableUpdateDownloadSources(exeAsset),
        equals([UpdateDownloadSource.gitee, UpdateDownloadSource.github]),
      );
      expect(
        getUpdateDownloadUrlFromAsset(exeAsset, UpdateDownloadSource.gitee),
        equals(
          'https://gitee.com/ZoomEnterprise/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
        ),
      );
      expect(
        getUpdateDownloadUrlFromAsset(exeAsset, UpdateDownloadSource.github),
        equals(
          'https://github.com/wy32428011/kazumi-plus/releases/download/v0.2.12/Kazumi-Plus-v0.2.12-windows-x64-setup.exe',
        ),
      );
      expect(
        await updater.resolveExpectedHash(
          info.assets,
          exeAsset!,
          UpdateDownloadSource.github,
        ),
        equals(validSha),
      );
      expect(
        requestedUrls,
        containsAll([
          ApiEndpoints.defaultGiteeUpdateUrl,
          ApiEndpoints.defaultGithubUpdateUrl,
          'https://github.com/wy32428011/kazumi-plus/releases/latest',
          'https://github.com/wy32428011/kazumi-plus/releases/expanded_assets/v0.2.12',
        ]),
      );
    });

    test('getUpdateCheckErrorMessage formats user-facing check errors clearly', () {
      expect(
        getUpdateCheckErrorMessage(
          const NetworkException(
            type: NetworkExceptionType.receiveTimeout,
            message: 'timeout',
          ),
        ),
        equals('检查更新超时，请稍后重试'),
      );
      expect(
        getUpdateCheckErrorMessage(
          const NetworkException(
            type: NetworkExceptionType.badResponse,
            message: 'forbidden',
            statusCode: 403,
          ),
        ),
        equals('更新源暂时受限，请稍后重试'),
      );
      expect(
        getUpdateCheckErrorMessage(const SocketException('Failed host lookup')),
        equals('检查更新失败，请检查网络连接'),
      );
      expect(
        getUpdateCheckErrorMessage(Exception('unknown')),
        equals('检查更新失败，请稍后重试'),
      );
    });
  });
}
