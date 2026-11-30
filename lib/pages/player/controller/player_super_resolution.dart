import 'dart:math' as math;

import 'package:kazumi/modules/media/media_models.dart';

enum SuperResolutionMode {
  off(storageValue: 1, label: '关闭', description: '使用片源原始分辨率渲染'),
  efficiency(
    storageValue: 2,
    label: '4K 效率档',
    description: '流畅推荐：影视使用 FSR + 细节锐化 + 去色带，动漫使用 Anime4K 提升至 4K',
  ),
  quality(
    storageValue: 3,
    label: '4K 质量档',
    description: '极致清晰：影视使用 FSRCNNX + 细节锐化 + 色度增强，动漫使用高精度 Anime4K 提升至 4K',
  );

  const SuperResolutionMode({
    required this.storageValue,
    required this.label,
    required this.description,
  });

  final int storageValue;
  final String label;
  final String description;

  String displayLabel(bool isTelevision) =>
      isTelevision && this == efficiency ? '效率档' : label;

  String displayDescription(bool isTelevision) {
    if (!isTelevision) return description;
    return switch (this) {
      off => description,
      efficiency => '使用 FSR 按播放区域放大，最高 1440p',
      quality => '按播放区域放大，最高 4K。动漫 2 倍放大使用轻量 Anime4K，其余使用 FSR',
    };
  }

  static SuperResolutionMode fromStorageValue(int value) {
    return SuperResolutionMode.values.firstWhere(
      (mode) => mode.storageValue == value,
      orElse: () => SuperResolutionMode.off,
    );
  }
}

enum SuperResolutionContentProfile {
  auto(
    storageValue: 0,
    label: '自动（按频道）',
    description: '动漫频道使用动漫模型，其余频道使用影视真人模型',
  ),
  anime(storageValue: 1, label: '动漫优先', description: '始终使用动漫线条增强模型（Anime4K）'),
  liveAction(
    storageValue: 2,
    label: '影视真人优先',
    description: '始终使用真人实拍超分模型（FSR / FSRCNNX）',
  );

  const SuperResolutionContentProfile({
    required this.storageValue,
    required this.label,
    required this.description,
  });

  final int storageValue;
  final String label;
  final String description;

  static SuperResolutionContentProfile fromStorageValue(int value) {
    return SuperResolutionContentProfile.values.firstWhere(
      (profile) => profile.storageValue == value,
      orElse: () => SuperResolutionContentProfile.auto,
    );
  }
}

enum ResolvedEnhancementContent { anime, liveAction }

ResolvedEnhancementContent resolveEnhancementContent(
  SuperResolutionContentProfile profile,
  MediaKind mediaKind,
) {
  switch (profile) {
    case SuperResolutionContentProfile.auto:
      return mediaKind == MediaKind.anime
          ? ResolvedEnhancementContent.anime
          : ResolvedEnhancementContent.liveAction;
    case SuperResolutionContentProfile.anime:
      return ResolvedEnhancementContent.anime;
    case SuperResolutionContentProfile.liveAction:
      return ResolvedEnhancementContent.liveAction;
  }
}

/// 根据源视频尺寸与设备档位计算超分目标输出尺寸（上限 3840、最多 2×，保持宽高比与偶数对齐）。
///
/// TV 只放大到可见的物理视口，效率档和质量档分别受 1440p 和 2160p 的预算限制。
/// 其他平台继续支持小视口超采样。
({int width, int height})? computeTargetOutputSize({
  required SuperResolutionMode mode,
  required bool upscaleOutputEnabled,
  required int sourceWidth,
  required int sourceHeight,
  required int viewportPhysicalWidth,
  required int viewportPhysicalHeight,
  bool isDesktop = true,
  bool isTelevision = false,
  String? videoRenderer,
}) {
  if (mode == SuperResolutionMode.off ||
      !upscaleOutputEnabled ||
      videoRenderer == 'mediacodec_embed' ||
      sourceWidth <= 0 ||
      sourceHeight <= 0) {
    return null;
  }

  final sourceLong = math.max(sourceWidth, sourceHeight);
  if (sourceLong >= 3200) {
    return null;
  }

  final double maxScale;
  if (isTelevision) {
    final quality = mode == SuperResolutionMode.quality;
    final longLimit = quality ? 3840 : 2560;
    final shortLimit = quality ? 2160 : 1440;
    final landscape = sourceWidth >= sourceHeight;
    final width = math.min(
      viewportPhysicalWidth,
      landscape ? longLimit : shortLimit,
    );
    final height = math.min(
      viewportPhysicalHeight,
      landscape ? shortLimit : longLimit,
    );
    maxScale = math.min(width / sourceWidth, height / sourceHeight);
  } else {
    final viewportLong = math.max(
      viewportPhysicalWidth,
      viewportPhysicalHeight,
    );
    final maxTargetLong = isDesktop || mode == SuperResolutionMode.quality
        ? 3840
        : math.min(3840, math.max(2560, viewportLong));
    maxScale = maxTargetLong / sourceLong;
  }

  final scale = math.min(2.0, maxScale);
  if (scale <= 1.05) {
    return null;
  }

  final rawWidth = (sourceWidth * scale).round();
  final rawHeight = (sourceHeight * scale).round();
  final targetWidth = math.max(2, (rawWidth ~/ 2) * 2);
  final targetHeight = math.max(2, (rawHeight ~/ 2) * 2);
  return (width: targetWidth, height: targetHeight);
}

class VideoEnhancementPlan {
  const VideoEnhancementPlan({
    required this.mode,
    required this.resolvedContent,
    required this.shaderFiles,
    required this.mpvProperties,
    required this.targetOutputSize,
    required this.activeSummary,
    this.skippedForHighResSource = false,
  });

  final SuperResolutionMode mode;
  final ResolvedEnhancementContent resolvedContent;
  final List<String> shaderFiles;
  final Map<String, String> mpvProperties;
  final ({int width, int height})? targetOutputSize;
  final String activeSummary;
  final bool skippedForHighResSource;
}

const _nativeScaling = <String, String>{
  'deband': 'no',
  'scale': 'bilinear',
  'cscale': 'bilinear',
  'dscale': 'bilinear',
  'correct-downscaling': 'no',
  'sigmoid-upscaling': 'no',
};

VideoEnhancementPlan buildVideoEnhancementPlan({
  required SuperResolutionMode mode,
  required SuperResolutionContentProfile profile,
  required MediaKind mediaKind,
  required bool debandEnabled,
  required bool upscaleOutputEnabled,
  bool sharpenEnabled = true,
  required bool isDesktop,
  required bool isTelevision,
  required int sourceWidth,
  required int sourceHeight,
  required int viewportPhysicalWidth,
  required int viewportPhysicalHeight,
  String? videoRenderer,
}) {
  final resolvedContent = resolveEnhancementContent(profile, mediaKind);

  if (videoRenderer == 'mediacodec_embed') {
    return VideoEnhancementPlan(
      mode: mode,
      resolvedContent: resolvedContent,
      shaderFiles: const [],
      mpvProperties: const {},
      targetOutputSize: null,
      activeSummary: '关闭',
    );
  }

  final hasSourceSize = sourceWidth > 0 && sourceHeight > 0;
  final skipHighRes =
      mode != SuperResolutionMode.off &&
      hasSourceSize &&
      math.max(sourceWidth, sourceHeight) >= 3200;
  if (mode == SuperResolutionMode.off || skipHighRes) {
    return VideoEnhancementPlan(
      mode: mode,
      resolvedContent: resolvedContent,
      shaderFiles: const [],
      mpvProperties: _nativeScaling,
      targetOutputSize: null,
      activeSummary: skipHighRes ? '已为4K片源（免超分）' : '关闭',
      skippedForHighResSource: skipHighRes,
    );
  }

  final targetOutputSize = computeTargetOutputSize(
    mode: mode,
    upscaleOutputEnabled: upscaleOutputEnabled,
    sourceWidth: sourceWidth,
    sourceHeight: sourceHeight,
    viewportPhysicalWidth: viewportPhysicalWidth,
    viewportPhysicalHeight: viewportPhysicalHeight,
    isDesktop: isDesktop,
    isTelevision: isTelevision,
    videoRenderer: videoRenderer,
  );
  if (isTelevision) {
    final quality = mode == SuperResolutionMode.quality;
    // Anime4K always allocates a 2× intermediate. Use FSR for fractional
    // scaling so the intermediate stays within the same budget as the output.
    final useAnime4K =
        quality &&
        resolvedContent == ResolvedEnhancementContent.anime &&
        targetOutputSize?.width == sourceWidth * 2 &&
        targetOutputSize?.height == sourceHeight * 2;
    final shaders = <String>[
      if (targetOutputSize != null)
        useAnime4K ? 'Anime4K_Upscale_CNN_x2_S.glsl' : 'FSR.glsl',
    ];
    final enableDeband = quality && debandEnabled && hasSourceSize;
    return VideoEnhancementPlan(
      mode: mode,
      resolvedContent: resolvedContent,
      shaderFiles: shaders,
      mpvProperties: {
        ..._nativeScaling,
        if (enableDeband) ...{
          'deband': 'yes',
          'deband-iterations': '1',
          'deband-threshold': '45',
          'deband-range': '16',
          'deband-grain': '8',
        },
      },
      targetOutputSize: targetOutputSize,
      activeSummary: targetOutputSize == null
          ? '${mode.displayLabel(true)} · 原始尺寸'
          : '${mode.displayLabel(true)} · ${useAnime4K ? 'Anime4K' : 'FSR'}',
    );
  }

  final List<String> shaderFiles;
  final String activeSummary;
  switch ((resolvedContent, mode)) {
    case (ResolvedEnhancementContent.anime, SuperResolutionMode.efficiency):
      shaderFiles = const [
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_M.glsl',
        'Anime4K_Upscale_CNN_x2_M.glsl',
      ];
      activeSummary = '4K 动漫·效率';
    case (ResolvedEnhancementContent.anime, SuperResolutionMode.quality):
      shaderFiles = isDesktop
          ? const [
              'Anime4K_Clamp_Highlights.glsl',
              'Anime4K_Restore_CNN_VL.glsl',
              'Anime4K_Upscale_CNN_x2_VL.glsl',
              'KrigBilateral.glsl',
            ]
          : const [
              'Anime4K_Clamp_Highlights.glsl',
              'Anime4K_Restore_CNN_M.glsl',
              'Anime4K_Upscale_CNN_x2_M.glsl',
              'KrigBilateral.glsl',
            ];
      activeSummary = '4K 动漫·质量';
    case (
      ResolvedEnhancementContent.liveAction,
      SuperResolutionMode.efficiency,
    ):
      shaderFiles = ['FSR.glsl', if (sharpenEnabled) 'adaptive-sharpen.glsl'];
      activeSummary = '4K 影视·效率';
    case (ResolvedEnhancementContent.liveAction, SuperResolutionMode.quality):
      shaderFiles = [
        isDesktop ? 'FSRCNNX_x2_16-0-4-1.glsl' : 'FSRCNNX_x2_8-0-4-1.glsl',
        'KrigBilateral.glsl',
        if (sharpenEnabled) 'adaptive-sharpen.glsl',
      ];
      activeSummary = '4K 影视·质量';
    case (_, SuperResolutionMode.off):
      shaderFiles = const [];
      activeSummary = '关闭';
  }

  final Map<String, String> mpvProperties;
  if (mode == SuperResolutionMode.efficiency) {
    mpvProperties = {
      'deband': debandEnabled ? 'yes' : 'no',
      if (debandEnabled) ...{
        'deband-iterations': '1',
        'deband-threshold': '35',
        'deband-range': '16',
        'deband-grain': '6',
      },
      'scale': 'spline36',
      'cscale': 'bilinear',
      'dscale': 'mitchell',
      'correct-downscaling': 'yes',
      'sigmoid-upscaling': 'no',
    };
  } else {
    mpvProperties = {
      'deband': debandEnabled ? 'yes' : 'no',
      if (debandEnabled) ...{
        'deband-iterations': isDesktop ? '2' : '1',
        'deband-threshold': '45',
        'deband-range': '16',
        'deband-grain': '8',
      },
      'scale': isDesktop ? 'ewa_lanczos' : 'spline36',
      'cscale': 'mitchell',
      'dscale': 'mitchell',
      'correct-downscaling': 'yes',
      'sigmoid-upscaling': isDesktop ? 'yes' : 'no',
    };
  }

  return VideoEnhancementPlan(
    mode: mode,
    resolvedContent: resolvedContent,
    shaderFiles: shaderFiles,
    mpvProperties: mpvProperties,
    targetOutputSize: targetOutputSize,
    activeSummary: activeSummary,
  );
}

SuperResolutionMode? evaluateAutoDowngradeMode({
  required SuperResolutionMode currentMode,
  required int droppedDeltaInWindow,
  required int consecutiveHighDropWindows,
  required bool autoDowngradeEnabled,
  int dropThresholdPerWindow = 18,
  int requiredConsecutiveWindows = 2,
}) {
  if (!autoDowngradeEnabled || currentMode == SuperResolutionMode.off) {
    return null;
  }
  if (droppedDeltaInWindow < dropThresholdPerWindow ||
      consecutiveHighDropWindows < requiredConsecutiveWindows) {
    return null;
  }
  return currentMode == SuperResolutionMode.quality
      ? SuperResolutionMode.efficiency
      : SuperResolutionMode.off;
}
