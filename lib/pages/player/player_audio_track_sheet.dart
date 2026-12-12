import 'dart:async';

import 'package:flutter/material.dart';
import 'package:kazumi/pages/player/player_controls_controller.dart';
import 'package:kazumi/pages/player/player_presentation_context.dart';
import 'package:kazumi/services/platform/platform_environment_service.dart';
import 'package:kazumi/services/player/playback_audio_track.dart';
import 'package:kazumi/television/tv_focus.dart';

/// 曜石流光（Obsidian Cinema v2）音轨面板调色板（严禁使用 BackdropFilter/ImageFilter.blur）。
class _AudioDarkroomPalette {
  static const bg = Color(0xFF0C0E14);
  static const surface = Color(0xFF131720);
  static const surfaceElevated = Color(0xFF1A202D);
  static const hairline = Color(0xFF283040);
  static const tungsten = Color(0xFFE5B45B);
  static const tungstenTint = Color(0x28E5B45B);
  static const tungstenBorder = Color(0x88E5B45B);
  static const onTungsten = Color(0xFF110E08);
  static const textPrimary = Color(0xFFF4F6FA);
  static const textSecondary = Color(0xFFA2ABB8);
  static const textMuted = Color(0xFF6C7585);
  static const healthy = Color(0xFF4ADE80);
  static const danger = Color(0xFFEF4444);
}

/// 统一「音轨」暗房抽屉入口。
///
/// - 桌面 / 平板宽屏 / TV：右侧滑出抽屉（388dp / TV 428dp，含独立 FocusScope）。
/// - 手机窄屏：底部抽屉（76% 屏高）。
Future<void> showPlayerAudioTrackSheet(
  BuildContext context,
  PlayerControlsController controlsController, {
  PlayerAudioSwitchingFeatures? audioFeatures,
}) {
  final size = MediaQuery.sizeOf(context);
  final isTv = PlatformEnvironmentService.isTelevision;
  final useSideDrawer = isTv || size.width >= 720;

  if (useSideDrawer) {
    final drawerWidth = isTv ? 428.0 : 388.0;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭音轨抽屉',
      barrierColor: Colors.black.withValues(alpha: 0.58),
      transitionDuration: const Duration(milliseconds: 210),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final content = Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: drawerWidth,
            height: double.infinity,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Color(0x88000000),
                    blurRadius: 28,
                    offset: Offset(-8, 0),
                  ),
                ],
              ),
              child: Material(
                color: _AudioDarkroomPalette.bg,
                shape: const Border(
                  left: BorderSide(
                    color: _AudioDarkroomPalette.hairline,
                    width: 1,
                  ),
                ),
                child: SafeArea(
                  child: PlayerAudioTrackPanel(
                    controlsController: controlsController,
                    audioFeatures: audioFeatures,
                    onClose: () => Navigator.of(dialogContext).pop(),
                  ),
                ),
              ),
            ),
          ),
        );
        return isTv ? FocusScope(autofocus: true, child: content) : content;
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: _AudioDarkroomPalette.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      side: BorderSide(color: _AudioDarkroomPalette.hairline, width: 1),
    ),
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 0.76,
      child: PlayerAudioTrackPanel(
        controlsController: controlsController,
        audioFeatures: audioFeatures,
        showDragHandle: true,
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    ),
  );
}

/// 一体化「音轨与中英文语言」暗房面板。
class PlayerAudioTrackPanel extends StatelessWidget {
  const PlayerAudioTrackPanel({
    super.key,
    required this.controlsController,
    this.audioFeatures,
    this.showDragHandle = false,
    this.onClose,
  });

  final PlayerControlsController controlsController;
  final PlayerAudioSwitchingFeatures? audioFeatures;
  final bool showDragHandle;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final audioTrack = controlsController.audioTrack;
    final listenables = <Listenable>[
      audioTrack,
      if (audioFeatures != null) audioFeatures!.audioChanges,
    ];

    return ListenableBuilder(
      listenable: Listenable.merge(listenables),
      builder: (context, _) {
        final features = audioFeatures;
        final isBusy =
            audioTrack.switching ||
            (features?.isSwitchingAudioSource ?? false) ||
            (features?.isDiscoveringAudioSources ?? false);
        final errorMessage = _nonEmptyError(
          audioTrack.error,
          features?.audioSwitchError,
        );

        return DefaultTextStyle.merge(
          style: const TextStyle(color: _AudioDarkroomPalette.textPrimary),
          child: Material(
            color: _AudioDarkroomPalette.bg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showDragHandle)
                  Center(
                    child: Container(
                      margin: const EdgeInsets.only(top: 10, bottom: 4),
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _AudioDarkroomPalette.hairline,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                _buildHeader(features),
                if (isBusy)
                  const LinearProgressIndicator(
                    minHeight: 2,
                    color: _AudioDarkroomPalette.tungsten,
                    backgroundColor: _AudioDarkroomPalette.surface,
                  ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    children: [
                      _buildTelemetryCard(audioTrack, features),
                      const SizedBox(height: 12),
                      _buildPreferenceCard(audioTrack, features),
                      const SizedBox(height: 16),
                      _buildInStreamTracksSection(audioTrack, features),
                      if (features != null) ...[
                        const SizedBox(height: 16),
                        _buildExternalAudioSection(features),
                      ],
                      if (errorMessage != null) ...[
                        const SizedBox(height: 12),
                        Semantics(
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _AudioDarkroomPalette.danger.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: _AudioDarkroomPalette.danger.withValues(
                                  alpha: 0.4,
                                ),
                              ),
                            ),
                            child: Text(
                              errorMessage,
                              style: const TextStyle(
                                color: _AudioDarkroomPalette.danger,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String? _nonEmptyError(String? primary, String? secondary) {
    if (primary != null && primary.trim().isNotEmpty) return primary.trim();
    if (secondary != null && secondary.trim().isNotEmpty) {
      return secondary.trim();
    }
    return null;
  }

  Widget _buildHeader(PlayerAudioSwitchingFeatures? features) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: _AudioDarkroomPalette.hairline, width: 1),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _AudioDarkroomPalette.tungstenTint,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _AudioDarkroomPalette.tungstenBorder),
            ),
            child: const Icon(
              Icons.audiotrack_rounded,
              size: 16,
              color: _AudioDarkroomPalette.tungsten,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              '音轨',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _AudioDarkroomPalette.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (features != null)
            IconButton(
              tooltip: '重新检索中英文片源',
              onPressed: features.isDiscoveringAudioSources
                  ? null
                  : () => unawaited(features.refreshAudioSources()),
              icon: const Icon(
                Icons.refresh_rounded,
                size: 20,
                color: _AudioDarkroomPalette.textSecondary,
              ),
            ),
          if (onClose != null)
            IconButton(
              tooltip: '关闭',
              onPressed: onClose,
              icon: const Icon(
                Icons.close_rounded,
                size: 20,
                color: _AudioDarkroomPalette.textSecondary,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTelemetryCard(
    PlaybackAudioTrackController audioTrack,
    PlayerAudioSwitchingFeatures? features,
  ) {
    final selected = audioTrack.selectedTrack;
    final selectedLang = audioTrack.selectedLanguage;
    final String headline;
    if (selected != null) {
      headline = '当前音轨：${audioTrackLabel(selected)}';
    } else if (features != null) {
      headline = '当前片源音轨：${features.currentSourceAudioLabel}';
    } else {
      headline = '当前音轨：${audioTrack.currentShortLabel}';
    }

    final String hint;
    if (audioTrack.hasMultipleTracks) {
      hint = '支持同流无感切轨，保持当前进度与倍速';
    } else if (features != null && features.externalAudioOptions.isNotEmpty) {
      hint = '当前流仅含单条音轨，可在下方按当前进度切换中/英文片源';
    } else {
      hint = '仅展示播放器或片源实际提供的音轨信息';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF171C28), _AudioDarkroomPalette.surface],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _AudioDarkroomPalette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(
                Icons.graphic_eq_rounded,
                size: 16,
                color: _AudioDarkroomPalette.tungsten,
              ),
              Text(
                headline,
                style: const TextStyle(
                  color: _AudioDarkroomPalette.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (selectedLang != null)
                _AudioTagPill(
                  text: selectedLang.label,
                  foreground: _AudioDarkroomPalette.tungsten,
                  background: _AudioDarkroomPalette.tungstenTint,
                  borderColor: _AudioDarkroomPalette.tungstenBorder,
                ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 5),
            Text(
              audioTrackSubtitle(selected),
              style: const TextStyle(
                color: _AudioDarkroomPalette.textSecondary,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
          const SizedBox(height: 5),
          Text(
            hint,
            style: const TextStyle(
              color: _AudioDarkroomPalette.textMuted,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreferenceCard(
    PlaybackAudioTrackController audioTrack,
    PlayerAudioSwitchingFeatures? features,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _AudioDarkroomPalette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _AudioDarkroomPalette.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '默认首选音轨语言',
            style: TextStyle(
              color: _AudioDarkroomPalette.textPrimary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '起播多音轨片源时自动优先选中；点击优先语言会尝试即时切换',
            style: TextStyle(
              color: _AudioDarkroomPalette.textMuted,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final (i, pref)
                  in AudioTrackLanguagePreference.values.indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _PreferenceSegmentButton(
                    label: pref.label,
                    selected: audioTrack.preference == pref,
                    onTap: () => unawaited(
                      _applyPreference(audioTrack, features, pref),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _applyPreference(
    PlaybackAudioTrackController audioTrack,
    PlayerAudioSwitchingFeatures? features,
    AudioTrackLanguagePreference pref,
  ) async {
    final switchedInStream = await audioTrack.setPreference(pref);
    final targetLang = pref.targetLanguage;
    if (!switchedInStream &&
        targetLang != null &&
        features != null &&
        !audioTrack.hasLanguageTrack(targetLang)) {
      await features.switchToPreferredLanguage(targetLang);
    }
  }

  Widget _buildInStreamTracksSection(
    PlaybackAudioTrackController audioTrack,
    PlayerAudioSwitchingFeatures? features,
  ) {
    final tracks = audioTrack.tracks;
    final canSwitchInStream =
        !audioTrack.switching && audioTrack.canInteract() && tracks.length > 1;
    final String hintText;
    if (tracks.isEmpty) {
      hintText = '正在等待音频轨道信息。若无法识别，可尝试切换其他片源。';
    } else if (tracks.length == 1) {
      hintText = features != null
          ? '当前流仅包含 1 条音轨。如需中文或英文其他配音，可选择下方片源或线路。'
          : '当前流仅包含 1 条音轨。';
    } else {
      hintText = '点击下方音轨可在当前流内直接切换，不重新缓冲或重置进度。';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tracks.isEmpty ? '当前流音轨' : '当前流内嵌音轨（${tracks.length}）',
          style: const TextStyle(
            color: _AudioDarkroomPalette.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          hintText,
          style: const TextStyle(
            color: _AudioDarkroomPalette.textSecondary,
            fontSize: 12,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        for (final track in tracks) ...[
          _InStreamTrackTile(
            label: audioTrackLabel(track),
            subtitle: audioTrackSubtitle(track),
            language: classifyAudioTrackLanguage(track),
            selected: audioTrack.selectedTrack?.id == track.id,
            enabled: canSwitchInStream,
            onTap: () => unawaited(audioTrack.select(track)),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildExternalAudioSection(PlayerAudioSwitchingFeatures features) {
    final options = features.externalAudioOptions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '同作品中英文片源与线路',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _AudioDarkroomPalette.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (features.isDiscoveringAudioSources)
              const Text(
                '正在检索…',
                style: TextStyle(
                  color: _AudioDarkroomPalette.tungsten,
                  fontSize: 11,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (options.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: _AudioDarkroomPalette.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _AudioDarkroomPalette.hairline),
            ),
            child: const Text(
              '暂未发现其他语种（中文 / 英文）片源或线路，可点击右上角刷新重新检索。',
              style: TextStyle(
                color: _AudioDarkroomPalette.textSecondary,
                fontSize: 12,
              ),
            ),
          )
        else
          for (final option in options) ...[
            _ExternalAudioOptionTile(
              option: option,
              disabled:
                  features.isSwitchingAudioSource ||
                  (option.sourceKind ==
                          PlayerAudioSwitchSourceKind.crossSourceVariant &&
                      option.sourceCount <= 0),
              onTap: () => unawaited(features.switchToAudioOption(option)),
            ),
            const SizedBox(height: 8),
          ],
      ],
    );
  }
}

class _PreferenceSegmentButton extends StatelessWidget {
  const _PreferenceSegmentButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusFrame(
      radius: 999,
      child: Material(
        color: selected
            ? _AudioDarkroomPalette.tungstenTint
            : _AudioDarkroomPalette.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? _AudioDarkroomPalette.tungsten
                    : _AudioDarkroomPalette.hairline,
              ),
            ),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: selected
                      ? _AudioDarkroomPalette.tungsten
                      : _AudioDarkroomPalette.textPrimary,
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InStreamTrackTile extends StatelessWidget {
  const _InStreamTrackTile({
    required this.label,
    required this.subtitle,
    required this.language,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String subtitle;
  final AudioTrackLanguage? language;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusFrame(
      radius: 14,
      child: Material(
        color: selected
            ? _AudioDarkroomPalette.tungstenTint
            : _AudioDarkroomPalette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected
                ? _AudioDarkroomPalette.tungsten
                : _AudioDarkroomPalette.hairline,
            width: selected ? 1.3 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: enabled && !selected ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            label,
                            style: TextStyle(
                              color: _AudioDarkroomPalette.textPrimary,
                              fontSize: 13.5,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          if (language != null)
                            _AudioTagPill(
                              text: language!.label,
                              foreground: selected
                                  ? _AudioDarkroomPalette.onTungsten
                                  : _AudioDarkroomPalette.healthy,
                              background: selected
                                  ? _AudioDarkroomPalette.tungsten
                                  : _AudioDarkroomPalette.healthy.withValues(
                                      alpha: 0.14,
                                    ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: _AudioDarkroomPalette.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.check_circle_rounded,
                    color: _AudioDarkroomPalette.tungsten,
                    semanticLabel: '已选择',
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ExternalAudioOptionTile extends StatelessWidget {
  const _ExternalAudioOptionTile({
    required this.option,
    required this.disabled,
    required this.onTap,
  });

  final PlayerAudioSwitchOption option;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusFrame(
      radius: 14,
      child: Material(
        color: option.isCurrent
            ? _AudioDarkroomPalette.tungstenTint
            : _AudioDarkroomPalette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: option.isCurrent
                ? _AudioDarkroomPalette.tungsten
                : _AudioDarkroomPalette.hairline,
            width: option.isCurrent ? 1.3 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: disabled || option.isCurrent ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            option.label,
                            style: TextStyle(
                              color: _AudioDarkroomPalette.textPrimary,
                              fontSize: 13.5,
                              fontWeight: option.isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          if (option.isCurrent)
                            const _AudioTagPill(
                              text: '当前',
                              foreground: _AudioDarkroomPalette.onTungsten,
                              background: _AudioDarkroomPalette.tungsten,
                            )
                          else if (option.language != null)
                            _AudioTagPill(
                              text: option.language!.label,
                              foreground: _AudioDarkroomPalette.healthy,
                              background: _AudioDarkroomPalette.healthy
                                  .withValues(alpha: 0.14),
                            ),
                        ],
                      ),
                      if (option.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          option.subtitle,
                          style: const TextStyle(
                            color: _AudioDarkroomPalette.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (option.isCurrent) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.check_circle_rounded,
                    color: _AudioDarkroomPalette.tungsten,
                    semanticLabel: '当前使用',
                  ),
                ] else if (!disabled) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.swap_horiz_rounded,
                    size: 18,
                    color: _AudioDarkroomPalette.tungsten,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AudioTagPill extends StatelessWidget {
  const _AudioTagPill({
    required this.text,
    required this.foreground,
    required this.background,
    this.borderColor,
  });

  final String text;
  final Color foreground;
  final Color background;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: foreground,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
