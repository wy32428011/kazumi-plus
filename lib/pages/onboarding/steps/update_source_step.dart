import 'package:flutter/material.dart';
import 'package:kazumi/pages/onboarding/onboarding_step_layout.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class UpdateSourceStep extends StatelessWidget {
  const UpdateSourceStep({
    super.key,
    required this.useGithubUpdate,
    required this.onChanged,
  });

  final bool useGithubUpdate;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => OnboardingStepLayout(
    leading: const OnboardingStepIcon(
      icon: Icons.system_update_rounded,
      shape: OnboardingIconShape.cookie,
    ),
    title: '以你的方式更新',
    subtitle: '选择适合你的更新方式，让 Kazumi Plus 保持最新。',
    child: RadioGroup<bool>(
      groupValue: useGithubUpdate,
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _OptionCard(
            icon: Icons.rocket_launch_rounded,
            title: '自动检查更新',
            description: '启动时自动从 Gitee 与 GitHub 双源检查并获取新版本，下载时可自由选择下载源。',
            value: true,
            selected: useGithubUpdate,
            recommended: true,
          ),
          const SizedBox(height: 12),
          _OptionCard(
            icon: Icons.install_mobile_rounded,
            title: '仅手动更新',
            description: '不在启动时自动检查，可随时在设置或关于页手动检查并安装新版本。',
            value: false,
            selected: !useGithubUpdate,
          ),
          const OnboardingHint(text: '之后也可以在「设置 → 更新设置」中随时修改。'),
        ],
      ),
    ),
  );
}

class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.selected,
    this.recommended = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool value;
  final bool selected;
  final bool recommended;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);

    return TvFocusFrame(
      radius: 18,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surface1,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? tokens.accent : tokens.hairline,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: RadioListTile<bool>(
            value: value,
            controlAffinity: ListTileControlAffinity.trailing,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            secondary: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: selected
                    ? tokens.accent.withValues(alpha: 0.20)
                    : tokens.surface2,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                size: 22,
                color: selected ? tokens.accent : tokens.textSecondary,
              ),
            ),
            title: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (recommended)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      '推荐',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.45,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
