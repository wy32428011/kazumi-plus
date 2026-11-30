import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/bean/settings/settings_list.dart';

class SuperResolutionSettings extends StatefulWidget {
  const SuperResolutionSettings({super.key});

  @override
  State<SuperResolutionSettings> createState() =>
      _SuperResolutionSettingsState();
}

class _SuperResolutionSettingsState extends State<SuperResolutionSettings> {
  late bool disableWarning;
  late bool sharpenEnabled;
  late bool debandEnabled;
  late bool upscaleOutputEnabled;
  late bool autoDowngradeEnabled;
  late SuperResolutionMode superResolutionMode;
  late SuperResolutionContentProfile contentProfile;

  @override
  void initState() {
    super.initState();
    disableWarning = GStorage.getSetting<bool>(
      SettingsKeys.disableSuperResolutionWarning,
    );
    sharpenEnabled = GStorage.getSetting<bool>(
      SettingsKeys.superResolutionSharpenEnabled,
    );
    debandEnabled = GStorage.getSetting<bool>(
      SettingsKeys.superResolutionDebandEnabled,
    );
    upscaleOutputEnabled = GStorage.getSetting<bool>(
      SettingsKeys.superResolutionUpscaleOutput,
    );
    autoDowngradeEnabled = GStorage.getSetting<bool>(
      SettingsKeys.superResolutionAutoDowngrade,
    );
    superResolutionMode = SuperResolutionMode.fromStorageValue(
      GStorage.getSetting<int>(SettingsKeys.defaultSuperResolutionMode),
    );
    contentProfile = SuperResolutionContentProfile.fromStorageValue(
      GStorage.getSetting<int>(SettingsKeys.superResolutionContentProfile),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = PlatformEnvironmentService.isTelevision;
    final canDeband = !isTv || superResolutionMode == SuperResolutionMode.quality;
    return SettingsDetailScaffold(
      title: Text(isTv ? '超分辨率与画质增强' : '4K 超分辨率与画质增强'),
      body: SettingsList(
        sections: [
          SettingsRadioSection<SuperResolutionMode>(
            title: Text(
              isTv
                  ? '播放时可用遥控器在「超分」菜单切换档位。超分需要 gpu 或 gpu-next 视频渲染器。'
                  : '在播放界面点击「4K超分」按钮可实时切换并查看前后对比；Android 如不生效请在播放设置中将视频渲染器切换为 gpu 或 gpu-next',
            ),
            groupValue: superResolutionMode,
            onChanged: (SuperResolutionMode? value) {
              if (value == null) return;
              GStorage.putSetting<int>(
                SettingsKeys.defaultSuperResolutionMode,
                value.storageValue,
              );
              setState(() {
                superResolutionMode = value;
              });
            },
            tiles: [
              for (final mode in SuperResolutionMode.values)
                SettingsTile<SuperResolutionMode>.radioTile(
                  title: Text(mode.displayLabel(isTv)),
                  description: Text(mode.displayDescription(isTv)),
                  radioValue: mode,
                ),
            ],
          ),
          SettingsRadioSection<SuperResolutionContentProfile>(
            title: Text('内容增强策略'),
            groupValue: contentProfile,
            onChanged: (SuperResolutionContentProfile? value) {
              if (value == null) return;
              GStorage.putSetting<int>(
                SettingsKeys.superResolutionContentProfile,
                value.storageValue,
              );
              setState(() {
                contentProfile = value;
              });
            },
            tiles: [
              for (final profile in SuperResolutionContentProfile.values)
                SettingsTile<SuperResolutionContentProfile>.radioTile(
                  title: Text(profile.label),
                  description: Text(
                    isTv
                        ? switch (profile) {
                            SuperResolutionContentProfile.auto =>
                              '按当前频道选择动漫或影视',
                            SuperResolutionContentProfile.anime =>
                              '4K 质量档放大 2 倍时使用 Anime4K S，其余放大使用 FSR',
                            SuperResolutionContentProfile.liveAction =>
                              '效率档与 4K 质量档均使用 FSR 放大画面',
                          }
                        : profile.description,
                  ),
                  radioValue: profile,
                ),
            ],
          ),
          SettingsSection(
            title: Text('画质与性能保护'),
            tiles: [
              if (!isTv)
                SettingsTile.switchTile(
                  leading: Icons.auto_fix_high_rounded,
                  title: Text('细节锐化增强（Adaptive Sharpen）'),
                  description: Text('超分放大后强化边缘与纹理清晰度，对电视剧与电影观感提升最明显'),
                  initialValue: sharpenEnabled,
                  onToggle: (value) async {
                    sharpenEnabled = value ?? !sharpenEnabled;
                    await GStorage.putSetting<bool>(
                      SettingsKeys.superResolutionSharpenEnabled,
                      sharpenEnabled,
                    );
                    if (mounted) setState(() {});
                  },
                ),
              SettingsTile.switchTile(
                leading: Icons.gradient_rounded,
                title: Text('自动去色带（Deband）'),
                description: Text(
                  isTv ? '仅在 4K 质量档生效，可减轻暗场色带' : '启用超分时同步减轻低码率片源暗场色块与断层',
                ),
                enabled: canDeband,
                initialValue: canDeband && debandEnabled,
                onToggle: (value) async {
                  debandEnabled = value ?? !debandEnabled;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.superResolutionDebandEnabled,
                    debandEnabled,
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: Icons.hd_rounded,
                title: Text(isTv ? '按播放区域放大输出' : '强制 4K 渲染输出（最高 3840×2160）'),
                description: Text(
                  isTv
                      ? '需要放大时才启用超分滤镜。效率档最高 2560×1440，质量档最高 3840×2160。'
                      : '窗口模式及 1080P/2K/4K 屏幕均以 4K 超采样输出（片源已达 4K 时自动跳过）',
                ),
                initialValue: upscaleOutputEnabled,
                onToggle: (value) async {
                  upscaleOutputEnabled = value ?? !upscaleOutputEnabled;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.superResolutionUpscaleOutput,
                    upscaleOutputEnabled,
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: Icons.speed_rounded,
                title: Text('持续丢帧自动降档'),
                description: Text('性能不足导致持续丢帧时自动从质量档降至效率档或关闭'),
                initialValue: autoDowngradeEnabled,
                onToggle: (value) async {
                  autoDowngradeEnabled = value ?? !autoDowngradeEnabled;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.superResolutionAutoDowngrade,
                    autoDowngradeEnabled,
                  );
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile.switchTile(
                leading: Icons.notifications_off_rounded,
                title: Text('关闭性能提示'),
                description: Text('关闭每次启用质量档超分辨率时的提示'),
                initialValue: disableWarning,
                onToggle: (value) async {
                  disableWarning = value ?? !disableWarning;
                  await GStorage.putSetting<bool>(
                    SettingsKeys.disableSuperResolutionWarning,
                    disableWarning,
                  );
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
