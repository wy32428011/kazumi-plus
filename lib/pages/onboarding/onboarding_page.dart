import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/pages/my/my_controller.dart';
import 'package:kazumi/pages/onboarding/steps/disclaimer_step.dart';
import 'package:kazumi/pages/onboarding/steps/mirror_settings_step.dart';
import 'package:kazumi/pages/onboarding/steps/plugin_shop_step.dart';
import 'package:kazumi/pages/onboarding/steps/update_source_step.dart';
import 'package:kazumi/plugins/plugins.dart' show pluginNameKey;
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/update/startup_update_check.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    super.key,
    required this.pluginsController,
    required this.myController,
  });

  final PluginsController pluginsController;
  final MyController myController;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

enum _OnboardingStep {
  welcome('使用约定'),
  updates('更新来源'),
  mirrors('访问加速'),
  rules('添加规则');

  const _OnboardingStep(this.label);

  final String label;
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _pageController = PageController();
  final _continueFocus = FocusNode(debugLabel: '引导继续');
  final _steps = [
    _OnboardingStep.welcome,
    if (Platform.isAndroid && ApiEndpoints.isUpdateConfigured)
      _OnboardingStep.updates,
    _OnboardingStep.mirrors,
    _OnboardingStep.rules,
  ];
  int _currentIndex = 0;
  bool _agreed = false;
  bool _installingBundled = false;
  bool _busy = false;
  late bool _useGithubUpdate;
  late Set<String> _initialPluginNames;

  PluginsController get _pluginsController => widget.pluginsController;
  bool get _isLastStep => _currentIndex == _steps.length - 1;

  @override
  void initState() {
    super.initState();
    _useGithubUpdate = GStorage.getSetting(SettingsKeys.autoUpdate);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _continueFocus.dispose();
    super.dispose();
  }

  Widget _buildStep(_OnboardingStep step) => switch (step) {
    _OnboardingStep.welcome => const DisclaimerStep(),
    _OnboardingStep.updates => UpdateSourceStep(
      useGithubUpdate: _useGithubUpdate,
      onChanged: (value) {
        setState(() => _useGithubUpdate = value);
        unawaited(GStorage.putSetting(SettingsKeys.autoUpdate, value));
      },
    ),
    _OnboardingStep.mirrors => const MirrorSettingsStep(),
    _OnboardingStep.rules => PluginShopStep(controller: _pluginsController),
  };

  String get _primaryLabel => !_agreed
      ? '同意并继续'
      : _isLastStep
      ? '开始使用'
      : '继续';

  Future<void> _navigate({required bool forward}) async {
    if (_busy || (!forward && _currentIndex == 0)) return;
    _busy = true;
    try {
      if (forward && !_agreed && !await _installBundledRules()) return;
      if (!mounted) return;
      if (forward && _isLastStep) {
        await _finish();
      } else {
        await _goToPage(_currentIndex + (forward ? 1 : -1));
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _goToPage(int index) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (PlatformEnvironmentService.isTelevision) {
      setState(() => _currentIndex = index);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _continueFocus.requestFocus();
      });
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _pageController.jumpToPage(index);
    } else {
      await _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<bool> _installBundledRules() async {
    setState(() => _installingBundled = true);
    try {
      await _pluginsController.copyPluginsToExternalDirectory();
    } catch (error, stackTrace) {
      KazumiLogger().e(
        'Plugin: failed to install bundled rules',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return false;
      setState(() => _installingBundled = false);
      KazumiDialog.showToast(context: context, message: '初始化规则失败');
      return false;
    }
    if (!mounted) return false;
    _initialPluginNames = _pluginsController.pluginList
        .map((plugin) => pluginNameKey(plugin.name))
        .toSet();
    setState(() {
      _agreed = true;
      _installingBundled = false;
    });
    return true;
  }

  Future<void> _finish() async {
    final hasExtraRules = _pluginsController.pluginList.any(
      (plugin) => !_initialPluginNames.contains(pluginNameKey(plugin.name)),
    );
    if (!hasExtraRules) {
      final confirmed = await KazumiDialog.show<bool>(
        context: context,
        builder: (_) => const _SkipRulesDialog(),
      );
      if (confirmed != true) return;
    }
    if (!mounted) return;
    await SourceMediaLibrary.instance.setPreference(
      'onboarding.complete',
      'true',
    );
    if (!mounted) return;
    final myController = widget.myController;
    unawaited(
      runStartupUpdateCheck(
        isEnabled: () => GStorage.getSetting(SettingsKeys.autoUpdate),
        checkForUpdate: () => myController.checkUpdate(type: 'auto'),
      ),
    );
    context.navigate(GStorage.getSetting(SettingsKeys.defaultStartupPage));
  }

  Widget _buildBottomBar(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 320 ||
            MediaQuery.textScalerOf(context).scale(16) > 24;
        final secondary = OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(96, 50),
            foregroundColor: tokens.textSecondary,
            side: BorderSide(color: tokens.hairline),
          ),
          onPressed: _installingBundled
              ? null
              : _currentIndex == 0
              ? () => exit(0)
              : () => _navigate(forward: false),
          child: Text(_currentIndex == 0 ? '退出' : '上一步'),
        );
        final primary = FilledButton.icon(
          focusNode: _continueFocus,
          autofocus: PlatformEnvironmentService.isTelevision,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.accent,
            foregroundColor: tokens.onAccent,
            minimumSize: const Size(176, 50),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            textStyle: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          onPressed: _installingBundled
              ? null
              : () => _navigate(forward: true),
          iconAlignment: IconAlignment.end,
          icon: _installingBundled
              ? const LoadingIndicator(size: 20, semanticsLabel: '正在准备内置规则')
              : Icon(
                  _isLastStep
                      ? Icons.check_rounded
                      : Icons.arrow_forward_rounded,
                  size: 19,
                ),
          label: Text(_installingBundled ? '正在准备' : _primaryLabel),
        );
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: tokens.hairline)),
          ),
          child: stacked
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [primary, const SizedBox(height: 8), secondary],
                )
              : Row(
                  children: [
                    secondary,
                    const SizedBox(width: 16),
                    const Spacer(),
                    primary,
                  ],
                ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) unawaited(_navigate(forward: false));
      },
      child: Scaffold(
        backgroundColor: tokens.canvas,
        appBar: const SysAppBar(),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: MediaQuery.sizeOf(context).width < 600 ? 18 : 32,
                ),
                child: Column(
                  children: [
                    _OnboardingProgress(
                      labels: _steps.map((step) => step.label).toList(),
                      currentIndex: _currentIndex,
                    ),
                    Expanded(
                      child: PlatformEnvironmentService.isTelevision
                          ? _buildStep(_steps[_currentIndex])
                          : PageView(
                              controller: _pageController,
                              physics: _agreed
                                  ? null
                                  : const NeverScrollableScrollPhysics(),
                              onPageChanged: (index) {
                                setState(() => _currentIndex = index);
                              },
                              children: _steps.map(_buildStep).toList(),
                            ),
                    ),
                    _buildBottomBar(context),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkipRulesDialog extends StatelessWidget {
  const _SkipRulesDialog();

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return AlertDialog(
      backgroundColor: tokens.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: tokens.hairline),
      ),
      scrollable: true,
      constraints: const BoxConstraints(maxWidth: 520),
      icon: Icon(Icons.warning_amber_rounded, color: tokens.warning, size: 30),
      title: const Text('暂不添加规则？'),
      content: const Text(
        '你还没有安装额外规则。仅使用内置规则可能导致部分番剧无法搜索或播放，影响观看体验。\n\n确定仍要继续吗？',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('仍然继续'),
        ),
        FilledButton(
          autofocus: true,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.accent,
            foregroundColor: tokens.onAccent,
          ),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('返回安装'),
        ),
      ],
    );
  }
}

class _OnboardingProgress extends StatelessWidget {
  const _OnboardingProgress({required this.labels, required this.currentIndex});

  final List<String> labels;
  final int currentIndex;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Semantics(
      label:
          '第 ${currentIndex + 1} 步，共 ${labels.length} 步，${labels[currentIndex]}',
      liveRegion: true,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 14),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      'STEP ${currentIndex + 1} / ${labels.length}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.accent,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      labels[currentIndex],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    'Kazumi Plus',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(
                      child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        height: 4,
                        decoration: BoxDecoration(
                          color: i == currentIndex
                              ? tokens.accent
                              : (i < currentIndex
                                    ? tokens.accent.withValues(alpha: 0.45)
                                    : tokens.surface3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
