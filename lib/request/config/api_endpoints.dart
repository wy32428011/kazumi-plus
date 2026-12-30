import 'package:flutter/services.dart' show appBuildName;

class ApiEndpoints {
  /// 当前版本
  static const String version = appBuildName ?? '0.0.0';

  /// 规则API级别。9 支持搜索来源模板 sourceTemplate。
  static const int apiLevel = 10;

  /// Kazumi Plus 仓库与当前发行版本所在的源码分支。
  static const String _githubRepository = 'wy32428011/kazumi-plus';
  static const String sourceUrl = 'https://github.com/$_githubRepository';
  static const String _sourceBranch = 'codex/media-channels';
  static const String sourceTreeUrl = '$sourceUrl/tree/$_sourceBranch';
  static const String sourceFilesUrl = '$sourceUrl/blob/$_sourceBranch';
  static const String projectUrl = '$sourceFilesUrl/README.md';

  static const String _giteeRepository = 'ZoomEnterprise/kazumi-plus';
  static const String giteeUrl = 'https://gitee.com/$_giteeRepository';

  /// 规则仓库
  static const String pluginShop =
      'https://raw.githubusercontent.com/Predidit/KazumiRules/main/';

  /// 规则仓库镜像
  static const String pluginShopMirror =
      'https://raw.gitcode.com/gh_mirrors/ka/KazumiRules/raw/main/';

  /// Kazumi Plus 独立版默认 Gitee 更新源（使用网页版 JSON/HTML 最新发行版入口，
  /// 避免 Gitee OpenAPI v5 匿名调用触发 403 Rate Limit Exceeded，与上游隔离）。
  static const String defaultGiteeUpdateUrl =
      'https://gitee.com/$_giteeRepository/releases/latest';

  /// 历史 Gitee OpenAPI v5 默认更新地址（保留兼容识别与回退支持）。
  static const String legacyDefaultGiteeApiUpdateUrl =
      'https://gitee.com/api/v5/repos/$_giteeRepository/releases/latest';

  /// Kazumi Plus 独立版默认 GitHub 更新源（与上游 Predidit/Kazumi 隔离）。
  static const String defaultGithubUpdateUrl =
      'https://api.github.com/repos/$_githubRepository/releases/latest';

  /// Kazumi Plus 独立版默认主发布更新源（兼容历史引用，指向 Gitee 发行版入口）。
  static const String defaultPlusUpdateUrl = defaultGiteeUpdateUrl;

  static const bool _hasCustomPrimaryUpdateUrl =
      bool.hasEnvironment('KAZUMI_PLUS_UPDATE_URL');

  /// 在线升级主更新源（默认 Gitee）
  ///
  /// 默认启用 Gitee 与 GitHub 双源更新检测；发布者或分支构建可通过
  /// `--dart-define=KAZUMI_PLUS_UPDATE_URL=...`（支持单个或逗号分隔多地址）
  /// 与 `--dart-define=KAZUMI_PLUS_GITHUB_UPDATE_URL=...` 覆盖独立渠道，
  /// 或将 `KAZUMI_PLUS_UPDATE_URL` 传入空字符串显式关闭应用内更新检测。
  static const String latestApp = String.fromEnvironment(
    'KAZUMI_PLUS_UPDATE_URL',
    defaultValue: defaultPlusUpdateUrl,
  );

  static const bool _hasCustomGithubUpdateUrl =
      bool.hasEnvironment('KAZUMI_PLUS_GITHUB_UPDATE_URL');

  /// 在线升级 GitHub 更新源（默认与 Gitee 组成双源检测）
  static const String latestAppGithub = String.fromEnvironment(
    'KAZUMI_PLUS_GITHUB_UPDATE_URL',
    defaultValue: defaultGithubUpdateUrl,
  );

  /// 经合法性与上游隔离校验后的全部生效更新接口地址列表（默认包含 Gitee 与 GitHub 双源）。
  static List<String> get effectiveUpdateUrls => resolveUpdateUrls();

  /// 经合法性与上游隔离校验后的主更新接口地址；非法或指向原版时返回空串。
  static String get effectiveLatestApp =>
      effectiveUpdateUrls.isNotEmpty ? effectiveUpdateUrls.first : '';

  /// 是否已配置有效的独立版更新渠道。
  static bool get isUpdateConfigured => effectiveUpdateUrls.isNotEmpty;

  /// 当前是否启用了多个更新源（如 Gitee + GitHub 双源）。
  static bool get hasMultipleUpdateSources => effectiveUpdateUrls.length > 1;

  /// 更新日志 / 发布页面地址；优先从独立更新地址推导，避免跳转到原版发布页。
  static String get releasePageUrl {
    final derived = deriveReleasePageUrl(effectiveLatestApp);
    if (derived.isNotEmpty) {
      return derived;
    }
    return '$sourceUrl/releases';
  }

  /// Bangumi 镜像测试后端
  static const String bangumiMirrorDomain = 'https://api.kazumi.fyi';

  /// Kazumi 镜像后端应用更新
  static String get latestAppMirror => effectiveLatestApp;

  /// 判断更新地址是否指向原版 Predidit/Kazumi 渠道。
  static bool isUpstreamKazumiUpdateUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();
    if (host == 'api.github.com' &&
        RegExp(r'^/repos/predidit/kazumi(/|$)').hasMatch(path)) {
      return true;
    }
    if ((host == 'github.com' || host == 'www.github.com') &&
        RegExp(r'^/predidit/kazumi(/|$)').hasMatch(path)) {
      return true;
    }
    return false;
  }

  /// 校验并归一化更新检测地址，拒绝非 http(s) 地址及上游原版渠道。
  static String resolveUpdateUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority) return '';
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return '';
    if (isUpstreamKazumiUpdateUrl(trimmed)) return '';
    return trimmed;
  }

  static List<String> _splitAndResolveUpdateUrls(String raw) {
    final result = <String>[];
    final seen = <String>{};
    for (final part in raw.split(RegExp(r'[\r\n,]+'))) {
      final resolved = resolveUpdateUrl(part);
      if (resolved.isEmpty) continue;
      final dedupeKey = resolved.toLowerCase();
      if (seen.add(dedupeKey)) {
        result.add(resolved);
      }
    }
    return result;
  }

  /// 组合并去重多源更新接口列表，严格拦截非法地址及上游原版渠道。
  static List<String> resolveUpdateUrls({
    String primaryRaw = latestApp,
    bool hasPrimaryOverride = _hasCustomPrimaryUpdateUrl,
    String githubRaw = latestAppGithub,
    bool hasGithubOverride = _hasCustomGithubUpdateUrl,
  }) {
    if (hasPrimaryOverride &&
        primaryRaw.trim().isEmpty &&
        !hasGithubOverride) {
      return const [];
    }

    final primaryUrls = _splitAndResolveUpdateUrls(primaryRaw);
    final githubUrls = _splitAndResolveUpdateUrls(githubRaw);

    // 仅显式覆盖了自定义主地址（非默认 Gitee 源）且未显式提供 GitHub 覆盖时，
    // 尊重单源自定义渠道（或上游拦截结果），不自动混入默认仓库。
    final primaryFirstLower =
        primaryUrls.length == 1 ? primaryUrls.first.toLowerCase() : '';
    final primaryMatchesDefaultGitee = primaryFirstLower ==
            defaultGiteeUpdateUrl.toLowerCase() ||
        primaryFirstLower == legacyDefaultGiteeApiUpdateUrl.toLowerCase();
    if (hasPrimaryOverride &&
        !hasGithubOverride &&
        !primaryMatchesDefaultGitee) {
      return List.unmodifiable(primaryUrls);
    }

    final merged = <String>[];
    final seen = <String>{};
    for (final url in [...primaryUrls, ...githubUrls]) {
      final key = url.toLowerCase();
      if (seen.add(key)) {
        merged.add(url);
      }
    }
    return List.unmodifiable(merged);
  }

  /// 提取 Gitee Releases 地址中的 `owner/repo`；非 Gitee Releases 地址返回 null。
  static (String owner, String repo)? extractGiteeReleaseRepo(
    String updateUrl,
  ) {
    final normalized = resolveUpdateUrl(updateUrl);
    if (normalized.isEmpty) return null;
    final uri = Uri.parse(normalized);
    final host = uri.host.toLowerCase();
    if (host != 'gitee.com' && host != 'www.gitee.com') return null;

    final apiMatch = RegExp(
      r'^/api/v5/repos/([^/]+)/([^/]+)/releases(?:/.*)?$',
      caseSensitive: false,
    ).firstMatch(uri.path);
    if (apiMatch != null) {
      return (apiMatch.group(1)!, apiMatch.group(2)!);
    }

    final webMatch = RegExp(
      r'^/([^/]+)/([^/]+)/releases(?:/.*)?$',
      caseSensitive: false,
    ).firstMatch(uri.path);
    if (webMatch != null && webMatch.group(1)!.toLowerCase() != 'api') {
      return (webMatch.group(1)!, webMatch.group(2)!);
    }
    return null;
  }

  /// 提取 GitHub Releases 地址中的 `owner/repo`；非 GitHub Releases 地址返回 null。
  static (String owner, String repo)? extractGithubReleaseRepo(
    String updateUrl,
  ) {
    final normalized = resolveUpdateUrl(updateUrl);
    if (normalized.isEmpty) return null;
    final uri = Uri.parse(normalized);
    final host = uri.host.toLowerCase();

    if (host == 'api.github.com') {
      final apiMatch = RegExp(
        r'^/repos/([^/]+)/([^/]+)/releases(?:/.*)?$',
        caseSensitive: false,
      ).firstMatch(uri.path);
      if (apiMatch != null) {
        return (apiMatch.group(1)!, apiMatch.group(2)!);
      }
      return null;
    }

    if (host == 'github.com' || host == 'www.github.com') {
      final webMatch = RegExp(
        r'^/([^/]+)/([^/]+)/releases(?:/.*)?$',
        caseSensitive: false,
      ).firstMatch(uri.path);
      if (webMatch != null) {
        return (webMatch.group(1)!, webMatch.group(2)!);
      }
    }
    return null;
  }

  /// 推导 Gitee 网页版最新发行版地址（支持 `Accept: application/json` 与 HTML 回退）。
  static String deriveGiteeWebLatestReleaseUrl(String updateUrl) {
    final repo = extractGiteeReleaseRepo(updateUrl);
    if (repo == null) return '';
    return 'https://gitee.com/${repo.$1}/${repo.$2}/releases/latest';
  }

  /// 推导 Gitee OpenAPI v5 最新发行版地址。
  static String deriveGiteeApiLatestReleaseUrl(String updateUrl) {
    final repo = extractGiteeReleaseRepo(updateUrl);
    if (repo == null) return '';
    return 'https://gitee.com/api/v5/repos/${repo.$1}/${repo.$2}/releases/latest';
  }

  /// 推导 GitHub 网页版最新发行版地址（用于 GitHub API 匿名限流时回退）。
  static String deriveGithubWebLatestReleaseUrl(String updateUrl) {
    final repo = extractGithubReleaseRepo(updateUrl);
    if (repo == null) return '';
    return 'https://github.com/${repo.$1}/${repo.$2}/releases/latest';
  }

  /// 推导 GitHub Releases OpenAPI 地址。
  static String deriveGithubApiLatestReleaseUrl(String updateUrl) {
    final repo = extractGithubReleaseRepo(updateUrl);
    if (repo == null) return '';
    return 'https://api.github.com/repos/${repo.$1}/${repo.$2}/releases/latest';
  }

  /// 将 Gitee / GitHub Releases API 或网页版地址转换为对应的网页发布页地址。
  static String deriveReleasePageUrl(String updateUrl, {String? tagName}) {
    final normalized = resolveUpdateUrl(updateUrl);
    if (normalized.isEmpty) return '';
    final trimmedTag = tagName?.trim() ?? '';
    final tagSuffix =
        trimmedTag.isNotEmpty ? '/tag/${Uri.encodeComponent(trimmedTag)}' : '';

    final giteeRepo = extractGiteeReleaseRepo(normalized);
    if (giteeRepo != null) {
      return 'https://gitee.com/${giteeRepo.$1}/${giteeRepo.$2}/releases$tagSuffix';
    }
    final githubRepo = extractGithubReleaseRepo(normalized);
    if (githubRepo != null) {
      return 'https://github.com/${githubRepo.$1}/${githubRepo.$2}/releases$tagSuffix';
    }
    return normalized;
  }

  /// 弹弹官网
  static const String dandanIndex = 'https://www.dandanplay.com/';

  /// Bangumi 官网
  static const String bangumiIndex = 'https://bangumi.tv/';

  /// bangumi API
  static const String bangumiAPIDomain = 'https://api.bgm.tv';

  /// Bangumi 鉴权 API
  static const String bangumiAuthAPIMirrorDomain = 'https://api.bgmapi.com';

  /// 番剧信息
  static const String bangumiInfoByID = '/v0/subjects/{0}';

  /// 条目关联信息
  static const String bangumiRelationsByID = '/v0/subjects/{0}/subjects';

  /// 条目搜索
  static const String bangumiRankSearch =
      '/v0/search/subjects?limit={0}&offset={1}';

  /// 从条目ID获取角色信息
  static const String bangumiCharacterByID = '/v0/subjects/{0}/characters';

  /// 从条目ID获取工作人员信息
  static const String bangumiStaffByID = '/v0/subjects/{0}/persons';

  /// 从条目ID获取剧集ID
  static const String bangumiEpisodeByID = '/v0/episodes';

  /// 返回当前 Access Token 对应的用户信息
  static const String bangumiUsernameByToken = '/v0/me';

  /// 新增或修改用户单个条目收藏
  static const String bangumiSetCollection = '/v0/users/-/collections/{0}';

  /// 获取用户全部收藏（不限类型）。用户名，分页参数1(limit)，分页参数2(offset)
  static const String bangumiGetAllCollections =
      '/v0/users/{0}/collections?subject_type=2&limit={1}&offset={2}';

  /// Bangumi Next API Domain
  static const String bangumiAPINextDomain = 'https://next.bgm.tv';

  static const bangumiPublicApiHosts = {'api.bgm.tv', 'next.bgm.tv'};

  /// 每日放送
  static const String bangumiCalendar = '/p1/calendar';

  /// 番剧趋势
  static const String bangumiTrendsNext = '/p1/trending/subjects';

  /// Kazumi Bangumi 镜像缓存榜单
  static const String bangumiMirrorPopularSubjects =
      '/kazumi/v1/popular/subjects';

  /// Kazumi Bangumi 镜像季节时间表
  static const String bangumiMirrorSeasonCalendar =
      '/kazumi/v1/calendar/season';

  /// 番剧信息
  static const String bangumiInfoByIDNext = '/p1/subjects/{0}';

  /// 番剧评论
  static const String bangumiCommentsByIDNext =
      '/p1/subjects/{0}/comments?limit={1}&offset={2}';

  /// 番剧剧集评论
  static const String bangumiEpisodeCommentsByIDNext =
      '/p1/episodes/{0}/comments';

  /// 番剧角色信息
  static const String bangumiCharacterInfoByCharacterIDNext =
      '/p1/characters/{0}';

  /// 番剧角色评论
  static const String bangumiCharacterCommentsByIDNext =
      '/p1/characters/{0}/comments';

  /// DanDanPlay API Domain
  static const String dandanAPIDomain = 'https://api.dandanplay.net';

  /// 获取弹幕
  static const String dandanAPIComment = "/api/v2/comment/";

  /// 检索弹弹番剧元数据
  static const String dandanAPISearchEpisodes = "/api/v2/search/episodes";

  /// 获取弹弹番剧元数据
  static const String dandanAPIInfo = "/api/v2/bangumi/";

  /// 获取弹弹番剧元数据（通过BGM番剧ID）
  static const String dandanAPIInfoByBgmBangumiId = "/api/v2/bangumi/bgmtv/{0}";

  /// 图片识别番剧
  static const String traceApi = 'https://api.trace.moe/search';

  static String formatUrl(String url, List<dynamic> params) {
    for (int i = 0; i < params.length; i++) {
      url = url.replaceAll('{$i}', params[i].toString());
    }
    return url;
  }
}
