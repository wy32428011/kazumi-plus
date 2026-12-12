import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/pages/onboarding/onboarding_step_layout.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class DisclaimerStep extends StatefulWidget {
  const DisclaimerStep({super.key});

  @override
  State<DisclaimerStep> createState() => _DisclaimerStepState();
}

class _DisclaimerStepState extends State<DisclaimerStep> {
  String? _statementsText;

  @override
  void initState() {
    super.initState();
    _loadStatements();
  }

  Future<void> _loadStatements() async {
    String text;
    try {
      text = await rootBundle.loadString('assets/statements/statements.txt');
    } catch (error, stackTrace) {
      KazumiLogger().e(
        'Onboarding: failed to load statements',
        error: error,
        stackTrace: stackTrace,
      );
      text = '免责声明加载失败，请退出后重试。';
    }
    if (!mounted) return;
    setState(() => _statementsText = text);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = KazumiThemeTokens.of(context);

    return OnboardingStepLayout(
      leading: const OnboardingStepIcon(icon: Icons.local_movies_rounded),
      title: '欢迎来到 Kazumi Plus',
      subtitle: '多平台八大频道聚合观影放映室 · 在开始前请阅读以下使用约定。',
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: tokens.hairline),
        ),
        child: _statementsText == null
            ? const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: LoadingIndicator()),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          Icons.verified_user_outlined,
                          size: 18,
                          color: tokens.accent,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '免责声明',
                          style: textTheme.titleMedium?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Divider(height: 1, color: tokens.hairline),
                  ),
                  for (final paragraph in _statementsText!.trim().split('\n'))
                    if (paragraph.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          paragraph.trim(),
                          style: textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                            height: 1.65,
                          ),
                        ),
                      ),
                ],
              ),
      ),
    );
  }
}
