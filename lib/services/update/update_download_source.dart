enum UpdateDownloadSource {
  gitee,
  github,
  mirror;

  String get label => switch (this) {
        gitee => 'Gitee',
        github => 'GitHub',
        mirror => '镜像',
      };

  String get storageKey => name;

  /// 是否可在设置中保存为默认首选下载源。
  bool get isUserSelectablePreference =>
      this == UpdateDownloadSource.gitee || this == UpdateDownloadSource.github;

  static const List<UpdateDownloadSource> preferenceOptions = [
    UpdateDownloadSource.gitee,
    UpdateDownloadSource.github,
  ];

  static UpdateDownloadSource fromStorageKey(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'gitee' => UpdateDownloadSource.gitee,
      'github' => UpdateDownloadSource.github,
      'mirror' => UpdateDownloadSource.mirror,
      _ => UpdateDownloadSource.gitee,
    };
  }
}
