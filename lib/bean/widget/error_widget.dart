import 'package:flutter/material.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// Shrink-wraps in slivers and scrolls within bounded page or media surfaces.
class GeneralErrorWidget extends StatelessWidget {
  const GeneralErrorWidget({
    required this.errMsg,
    this.title = '出了点问题',
    this.icon = Icons.error_outline_rounded,
    this.onRetry,
    this.retryText = '重试',
    this.actions = const [],
    this.compact = false,
    super.key,
  });

  final String title;
  final String errMsg;
  final IconData icon;
  final VoidCallback? onRetry;
  final String retryText;
  final List<Widget> actions;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final errorBg = tokens.danger.withValues(
      alpha: tokens.isDark ? 0.18 : 0.12,
    );
    final errorActions = [
      if (onRetry != null)
        StateActionButton(
          onPressed: onRetry,
          text: retryText,
          icon: Icons.refresh_rounded,
        ),
      ...actions,
    ];

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StateIconBadge(
          icon: icon,
          size: compact ? 48 : 72,
          iconSize: compact ? 24 : 34,
          backgroundColor: errorBg,
          foregroundColor: tokens.danger,
        ),
        SizedBox(height: compact ? 14 : 20),
        Semantics(
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style:
                      (compact
                              ? theme.textTheme.titleMedium
                              : theme.textTheme.headlineSmall)
                          ?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                ),
              ),
              if (errMsg.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  errMsg,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (errorActions.isNotEmpty) ...[
          SizedBox(height: compact ? 14 : 22),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: errorActions,
          ),
        ],
      ],
    );

    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.all(compact ? 16 : 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: compact
              ? content
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 28,
                  ),
                  decoration: BoxDecoration(
                    gradient: tokens.cardSheenGradient,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: tokens.hairline, width: 1),
                  ),
                  child: content,
                ),
        ),
      ),
    );
  }
}
