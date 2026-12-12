import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/dialog.dart';
import 'package:kazumi/bean/settings/settings_dropdown_tile.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/bean/widget/tonal_card.dart';
import 'package:kazumi/services/update/auto_updater.dart';
import 'package:kazumi/services/update/update_download_source.dart';
import 'package:kazumi/services/update/update_downloader.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/date_time.dart';
import 'package:url_launcher/url_launcher.dart';

typedef UpdateDialogChoice = ({
  InstallationType type,
  UpdateDownloadSource source,
});

/// Pops with an [UpdateDialogChoice] when the user starts the update.
class UpdateAvailableDialog extends StatefulWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.updateInfo,
    this.initialSource,
    this.onDisableAutoUpdateChanged,
  });

  final UpdateInfo updateInfo;

  /// Preferred initial download source when available.
  final UpdateDownloadSource? initialSource;

  /// Shows the auto-update opt-out when non-null.
  final ValueChanged<bool>? onDisableAutoUpdateChanged;

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog> {
  final _notesController = ScrollController();
  late UpdateDownloadSource _source;
  late var _type = widget.updateInfo.recommendedInstallationType;
  var _disableAutoUpdate = false;

  @override
  void initState() {
    super.initState();
    final sources = _availableSourcesFor(_type);
    _source = _selectInitialSource(sources);
  }

  UpdateDownloadSource _selectInitialSource(
    List<UpdateDownloadSource> availableSources,
  ) {
    final preferred = widget.initialSource;
    if (preferred != null) {
      return resolvePreferredUpdateDownloadSource(availableSources, preferred);
    }
    return availableSources.isNotEmpty
        ? availableSources.first
        : UpdateDownloadSource.gitee;
  }

  List<UpdateDownloadSource> _availableSourcesFor(InstallationType type) {
    if (type.downloadsInApp) {
      final asset = getUpdateAssetForType(widget.updateInfo.assets, type);
      final assetSources = getAvailableUpdateDownloadSources(asset);
      if (assetSources.isNotEmpty) {
        return assetSources;
      }
    }
    if (widget.updateInfo.releasePageUrls.isNotEmpty) {
      return orderUpdateDownloadSources(widget.updateInfo.releasePageUrls.keys);
    }
    if (widget.updateInfo.detectedSources.isNotEmpty) {
      return orderUpdateDownloadSources(widget.updateInfo.detectedSources);
    }
    return const [UpdateDownloadSource.github];
  }

  bool _canDownloadInApp(InstallationType type) {
    if (!type.downloadsInApp) return false;
    final asset = getUpdateAssetForType(widget.updateInfo.assets, type);
    return getUpdateDownloadUrlFromAsset(asset, _source).isNotEmpty;
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final availableSources = _availableSourcesFor(_type);
    if (availableSources.isNotEmpty && !availableSources.contains(_source)) {
      _source = _selectInitialSource(availableSources);
    }
    final downloadInApp = _canDownloadInApp(_type);
    final showDownloadOptions =
        availableSources.isNotEmpty ||
        (downloadInApp &&
            widget.updateInfo.availableInstallationTypes.length > 1);

    return AlertDialog(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 440),
      insetPadding: const EdgeInsets.all(24),
      backgroundColor: tokens.surface1,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: tokens.hairlineStrong, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      scrollable: true,
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
      title: _buildHeader(context, tokens, downloadInApp),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      content: SizedBox(
        width: 392,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildReleaseNotes(context, tokens),
            if (showDownloadOptions) ...[
              const SizedBox(height: 16),
              _buildDownloadOptions(availableSources, downloadInApp),
            ],
            if (widget.onDisableAutoUpdateChanged != null) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                value: _disableAutoUpdate,
                onChanged: (value) {
                  setState(() => _disableAutoUpdate = value ?? false);
                  widget.onDisableAutoUpdateChanged!(_disableAutoUpdate);
                },
                dense: true,
                visualDensity: VisualDensity.compact,
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                title: Text(
                  '不再自动检查',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
      actionsOverflowButtonSpacing: 8,
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(64, 46)),
          onPressed: () => KazumiDialog.dismiss(context: context),
          child: const Text('稍后'),
        ),
        StateActionButton(
          onPressed: () => KazumiDialog.dismiss(
            context: context,
            popWith: (type: _type, source: _source),
          ),
          icon: downloadInApp
              ? Icons.download_rounded
              : Icons.open_in_new_rounded,
          text: downloadInApp ? '更新' : '前往下载',
        ),
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context,
    KazumiThemeTokens tokens,
    bool downloadInApp,
  ) {
    final theme = Theme.of(context);
    final info = widget.updateInfo;
    final releasePageUrl = info.releasePageUrlFor(_source);
    // The fallback action already opens the release page.
    final showReleasePage = downloadInApp && releasePageUrl.isNotEmpty;

    return Row(
      children: [
        StateIconBadge(
          icon: Icons.system_update_alt_rounded,
          size: 46,
          iconSize: 22,
          backgroundColor: tokens.accentSoft,
          foregroundColor: tokens.accent,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '发现新版本',
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.accentBorder, width: 1),
                    ),
                    child: Text(
                      info.version,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: tokens.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (info.publishedAt.isNotEmpty)
                    Text(
                      formatDate(info.publishedAt),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  if (showReleasePage)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => launchUrl(
                        Uri.parse(releasePageUrl),
                        mode: LaunchMode.externalApplication,
                      ),
                      iconAlignment: IconAlignment.end,
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('更新日志'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReleaseNotes(BuildContext context, KazumiThemeTokens tokens) {
    final theme = Theme.of(context);
    final maxHeight = (MediaQuery.sizeOf(context).height * 0.22).clamp(
      96.0,
      180.0,
    );

    return TonalCard(
      backgroundColor: tokens.surface2,
      padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Scrollbar(
          controller: _notesController,
          child: SingleChildScrollView(
            controller: _notesController,
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              widget.updateInfo.description.trim(),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDownloadOptions(
    List<UpdateDownloadSource> availableSources,
    bool downloadInApp,
  ) {
    final types = widget.updateInfo.availableInstallationTypes;
    final currentAsset = getUpdateAssetForType(widget.updateInfo.assets, _type);
    return SettingsSection(
      margin: EdgeInsets.zero,
      tiles: [
        if (availableSources.length > 1)
          SettingsDropdownTile<UpdateDownloadSource>(
            leading: Icons.cloud_download_rounded,
            title: const Text('下载源'),
            value: _source,
            options: {
              for (final source in availableSources)
                source: getUpdateDownloadSourceLabel(source, currentAsset),
            },
            onChanged: (source) => setState(() => _source = source),
          )
        else if (availableSources.length == 1)
          SettingsTile(
            leading: Icons.cloud_download_rounded,
            title: const Text('下载源'),
            description: const Text('当前仅此源提供此版本'),
            value: Text(
              getUpdateDownloadSourceLabel(
                availableSources.first,
                currentAsset,
              ),
            ),
          ),
        if (downloadInApp && types.length > 1)
          SettingsDropdownTile<InstallationType>(
            leading: Icons.inventory_2_rounded,
            title: const Text('安装类型'),
            value: _type,
            options: {for (final type in types) type: type.label},
            onChanged: (type) => setState(() {
              _type = type;
              final nextSources = _availableSourcesFor(type);
              if (nextSources.isNotEmpty && !nextSources.contains(_source)) {
                _source = _selectInitialSource(nextSources);
              }
            }),
          ),
      ],
    );
  }
}
