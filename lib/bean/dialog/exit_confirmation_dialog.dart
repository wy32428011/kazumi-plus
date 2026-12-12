import 'package:flutter/material.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

enum ExitDialogAction { exit, minimizeToTray }

class ExitDialogResult {
  const ExitDialogResult({
    required this.action,
    required this.rememberChoice,
  });

  final ExitDialogAction action;
  final bool rememberChoice;
}

class ExitConfirmationDialog extends StatefulWidget {
  const ExitConfirmationDialog({super.key});

  @override
  State<ExitConfirmationDialog> createState() => _ExitConfirmationDialogState();
}

class _ExitConfirmationDialogState extends State<ExitConfirmationDialog> {
  ExitDialogAction _action = ExitDialogAction.minimizeToTray;
  bool _rememberChoice = false;

  Duration get _animationDuration => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 22, vertical: 11),
      ),
      animationDuration: _animationDuration,
      shape: WidgetStateProperty.resolveWith((states) {
        return RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            states.contains(WidgetState.pressed) ? 10 : 12,
          ),
        );
      }),
    );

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
      iconPadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      icon: Center(
        child: Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: tokens.accentSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.accentBorder, width: 1),
          ),
          child: Icon(
            Icons.exit_to_app_rounded,
            color: tokens.accent,
            size: 26,
          ),
        ),
      ),
      titlePadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      title: const Text('关闭 Kazumi？', textAlign: TextAlign.center),
      titleTextStyle: theme.textTheme.headlineSmall?.copyWith(
        color: tokens.textPrimary,
        fontWeight: FontWeight.w700,
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
      content: SizedBox(
        width: 392,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '选择关闭窗口后的操作',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            RadioGroup<ExitDialogAction>(
              groupValue: _action,
              onChanged: (value) {
                if (value != null) setState(() => _action = value);
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildOption(ExitDialogAction.minimizeToTray, tokens: tokens),
                  const SizedBox(height: 8),
                  _buildOption(ExitDialogAction.exit, tokens: tokens),
                ],
              ),
            ),
            const SizedBox(height: 12),
            CheckboxListTile(
              value: _rememberChoice,
              onChanged: (value) {
                setState(() => _rememberChoice = value ?? false);
              },
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              title: Text(
                '记住我的选择',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
              subtitle: Text(
                '下次关闭窗口时不再询问',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
      actionsOverflowButtonSpacing: 8,
      actions: [
        TextButton(
          style: buttonStyle,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: buttonStyle,
          onPressed: () => Navigator.of(context).pop(
            ExitDialogResult(action: _action, rememberChoice: _rememberChoice),
          ),
          child: Text(switch (_action) {
            ExitDialogAction.minimizeToTray => '最小化至托盘',
            ExitDialogAction.exit => '退出',
          }),
        ),
      ],
    );
  }

  Widget _buildOption(
    ExitDialogAction action, {
    required KazumiThemeTokens tokens,
  }) {
    final theme = Theme.of(context);
    final (icon, title, description) = switch (action) {
      ExitDialogAction.minimizeToTray => (
        Icons.minimize_rounded,
        '最小化至托盘',
        '隐藏窗口，继续在后台运行',
      ),
      ExitDialogAction.exit => (
        Icons.power_settings_new_rounded,
        '退出 Kazumi',
        '结束运行并关闭应用',
      ),
    };
    final selected = _action == action;
    const radius = BorderRadius.all(Radius.circular(14));

    return AnimatedContainer(
      duration: _animationDuration,
      decoration: BoxDecoration(
        color: selected ? tokens.accentSoft : tokens.surface2,
        borderRadius: radius,
        border: Border.all(
          color: selected ? tokens.accentBorder : tokens.hairline,
          width: 1,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: RadioListTile<ExitDialogAction>(
          value: action,
          selected: selected,
          activeColor: tokens.accent,
          controlAffinity: ListTileControlAffinity.trailing,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 6,
          ),
          shape: const RoundedRectangleBorder(borderRadius: radius),
          secondary: Icon(
            icon,
            color: selected ? tokens.accent : tokens.textSecondary,
          ),
          title: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: selected ? tokens.accent : tokens.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(
            description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
