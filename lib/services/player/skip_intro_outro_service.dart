import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:kazumi/services/media/source_media_library.dart';
import 'package:kazumi/services/storage/storage.dart';

/// 格式化跳过片头/片尾时长：0 显示「关闭」，其余显示 `m:ss`。
String formatSkipSeconds(int seconds) {
  final clamped = seconds.clamp(0, SkipIntroOutroConfig.maxSeconds);
  if (clamped <= 0) return '关闭';
  final minutes = clamped ~/ 60;
  final rem = clamped % 60;
  return '$minutes:${rem.toString().padLeft(2, '0')}';
}

/// 解析用户输入（纯秒数如 `90` 或 `m:ss` 如 `1:30`）；非法输入返回 `null`。
int? parseSkipDurationInput(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  if (text.contains(':')) {
    final parts = text.split(':');
    if (parts.length != 2) return null;
    final mins = int.tryParse(parts[0].trim());
    final secs = int.tryParse(parts[1].trim());
    if (mins == null || secs == null || mins < 0 || secs < 0 || secs >= 60) {
      return null;
    }
    return (mins * 60 + secs).clamp(0, SkipIntroOutroConfig.maxSeconds);
  }
  final total = int.tryParse(text);
  if (total == null || total < 0) return null;
  return total.clamp(0, SkipIntroOutroConfig.maxSeconds);
}

/// 单作品或全局默认跳过片头/片尾配置。
@immutable
class SkipIntroOutroConfig {
  const SkipIntroOutroConfig({
    this.introSeconds = 0,
    this.outroSeconds = 0,
  });

  factory SkipIntroOutroConfig.clamped({
    required int introSeconds,
    required int outroSeconds,
  }) => SkipIntroOutroConfig(
    introSeconds: introSeconds.clamp(0, maxSeconds),
    outroSeconds: outroSeconds.clamp(0, maxSeconds),
  );

  static const int maxSeconds = 600;
  static const disabled = SkipIntroOutroConfig(
    introSeconds: 0,
    outroSeconds: 0,
  );

  final int introSeconds;
  final int outroSeconds;

  bool get hasIntro => introSeconds > 0;
  bool get hasOutro => outroSeconds > 0;
  bool get isEnabled => hasIntro || hasOutro;

  SkipIntroOutroConfig copyWith({int? introSeconds, int? outroSeconds}) {
    return SkipIntroOutroConfig.clamped(
      introSeconds: introSeconds ?? this.introSeconds,
      outroSeconds: outroSeconds ?? this.outroSeconds,
    );
  }

  /// 电影场景禁止自动跳过片尾，防止正片结尾误切版本或片源。
  SkipIntroOutroConfig effectiveFor({required bool isMovie}) {
    return SkipIntroOutroConfig.clamped(
      introSeconds: introSeconds,
      outroSeconds: isMovie ? 0 : outroSeconds,
    );
  }

  Map<String, dynamic> toJson() => {
    'introSeconds': introSeconds,
    'outroSeconds': outroSeconds,
  };

  static SkipIntroOutroConfig? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final intro = raw['introSeconds'];
    final outro = raw['outroSeconds'];
    if (intro is! num || outro is! num) return null;
    return SkipIntroOutroConfig.clamped(
      introSeconds: intro.toInt(),
      outroSeconds: outro.toInt(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SkipIntroOutroConfig &&
      other.introSeconds == introSeconds &&
      other.outroSeconds == outroSeconds;

  @override
  int get hashCode => Object.hash(introSeconds, outroSeconds);
}

@immutable
class SkipEffectiveResolution {
  const SkipEffectiveResolution({
    required this.config,
    required this.isWorkOverride,
    required this.masterEnabled,
  });

  final SkipIntroOutroConfig config;
  final bool isWorkOverride;
  final bool masterEnabled;
}

typedef SkipGlobalReader = (bool, SkipIntroOutroConfig) Function();
typedef SkipGlobalWriter = Future<void> Function(
  bool enabled,
  SkipIntroOutroConfig config,
);
typedef SkipWorkOverrideReader = SkipIntroOutroConfig? Function(String workKey);
typedef SkipWorkOverrideWriter = Future<void> Function(
  String workKey,
  SkipIntroOutroConfig? config,
);

/// 跳过片头/片尾存储协调层：全局开关与默认值走 `GStorage`，
/// 动漫单作品覆盖走 `GStorage`（不进 WebDAV），影视单作品覆盖走 `SourceMediaLibrary`。
class SkipIntroOutroStore extends ChangeNotifier {
  SkipIntroOutroStore._()
    : _readGlobal = _defaultReadGlobal,
      _writeGlobal = _defaultWriteGlobal,
      _readOverride = _defaultReadWorkOverride,
      _writeOverride = _defaultWriteWorkOverride;

  @visibleForTesting
  SkipIntroOutroStore.custom({
    required SkipGlobalReader readGlobal,
    required SkipGlobalWriter writeGlobal,
    required SkipWorkOverrideReader readOverride,
    required SkipWorkOverrideWriter writeOverride,
  }) : _readGlobal = readGlobal,
       _writeGlobal = writeGlobal,
       _readOverride = readOverride,
       _writeOverride = writeOverride;

  static final SkipIntroOutroStore instance = SkipIntroOutroStore._();

  final SkipGlobalReader _readGlobal;
  final SkipGlobalWriter _writeGlobal;
  final SkipWorkOverrideReader _readOverride;
  final SkipWorkOverrideWriter _writeOverride;

  static (bool, SkipIntroOutroConfig) _defaultReadGlobal() {
    try {
      final enabled = GStorage.getSetting(SettingsKeys.autoSkipIntroOutro);
      final intro = GStorage.getSetting(SettingsKeys.defaultSkipIntroSeconds);
      final outro = GStorage.getSetting(SettingsKeys.defaultSkipOutroSeconds);
      return (
        enabled,
        SkipIntroOutroConfig.clamped(introSeconds: intro, outroSeconds: outro),
      );
    } catch (_) {
      return (true, SkipIntroOutroConfig.disabled);
    }
  }

  static Future<void> _defaultWriteGlobal(
    bool enabled,
    SkipIntroOutroConfig config,
  ) async {
    final clamped = SkipIntroOutroConfig.clamped(
      introSeconds: config.introSeconds,
      outroSeconds: config.outroSeconds,
    );
    await GStorage.putSetting<bool>(SettingsKeys.autoSkipIntroOutro, enabled);
    await GStorage.putSetting<int>(
      SettingsKeys.defaultSkipIntroSeconds,
      clamped.introSeconds,
    );
    await GStorage.putSetting<int>(
      SettingsKeys.defaultSkipOutroSeconds,
      clamped.outroSeconds,
    );
  }

  static SkipIntroOutroConfig? _defaultReadWorkOverride(String workKey) {
    if (workKey.isEmpty) return null;
    try {
      if (workKey.startsWith('anime:')) {
        final list = GStorage.getStringListSettingByName(
          'skip_intro_outro_$workKey',
        );
        if (list.length < 2) return null;
        final intro = int.tryParse(list[0]);
        final outro = int.tryParse(list[1]);
        if (intro == null || outro == null) return null;
        return SkipIntroOutroConfig.clamped(
          introSeconds: intro,
          outroSeconds: outro,
        );
      }
      final raw = SourceMediaLibrary.instance.preference('skip:$workKey');
      if (raw == null || raw.isEmpty) return null;
      return SkipIntroOutroConfig.tryFromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _defaultWriteWorkOverride(
    String workKey,
    SkipIntroOutroConfig? config,
  ) async {
    if (workKey.isEmpty) return;
    final clamped = config == null
        ? null
        : SkipIntroOutroConfig.clamped(
            introSeconds: config.introSeconds,
            outroSeconds: config.outroSeconds,
          );
    if (workKey.startsWith('anime:')) {
      await GStorage.putStringListSettingByName(
        'skip_intro_outro_$workKey',
        clamped == null
            ? const []
            : ['${clamped.introSeconds}', '${clamped.outroSeconds}'],
      );
      return;
    }
    await SourceMediaLibrary.instance.setPreference(
      'skip:$workKey',
      clamped == null ? '' : jsonEncode(clamped.toJson()),
    );
  }

  bool get autoSkipEnabled => _readGlobal().$1;

  SkipIntroOutroConfig get globalDefault => _readGlobal().$2;

  Future<void> setAutoSkipEnabled(bool enabled) async {
    final (_, currentDefault) = _readGlobal();
    await _writeGlobal(enabled, currentDefault);
    notifyListeners();
  }

  Future<void> setGlobalDefault(SkipIntroOutroConfig config) async {
    final (enabled, _) = _readGlobal();
    await _writeGlobal(enabled, config);
    notifyListeners();
  }

  SkipIntroOutroConfig? getWorkOverride(String workKey) =>
      _readOverride(workKey);

  Future<void> setWorkOverride(
    String workKey,
    SkipIntroOutroConfig? config,
  ) async {
    await _writeOverride(workKey, config);
    notifyListeners();
  }

  /// 解析最终生效配置：
  /// 1. 主开关关闭时返回禁用；
  /// 2. 存在本作品覆盖时优先使用本作品覆盖（电影强制压制片尾为 0）；
  /// 3. 跟随全局默认时，仅对多集非电影作品生效（防止电影/单集纪录片误跳过）。
  SkipEffectiveResolution resolve({
    required String workKey,
    required bool isMovie,
    required bool hasMultipleEpisodes,
  }) {
    final (masterEnabled, globalConfig) = _readGlobal();
    final override = _readOverride(workKey);
    if (!masterEnabled) {
      return SkipEffectiveResolution(
        config: SkipIntroOutroConfig.disabled,
        isWorkOverride: override != null,
        masterEnabled: false,
      );
    }
    if (override != null) {
      return SkipEffectiveResolution(
        config: override.effectiveFor(isMovie: isMovie),
        isWorkOverride: true,
        masterEnabled: true,
      );
    }
    if (isMovie || !hasMultipleEpisodes) {
      return const SkipEffectiveResolution(
        config: SkipIntroOutroConfig.disabled,
        isWorkOverride: false,
        masterEnabled: true,
      );
    }
    return SkipEffectiveResolution(
      config: globalConfig.effectiveFor(isMovie: false),
      isWorkOverride: false,
      masterEnabled: true,
    );
  }
}

enum SkipBannerKind { introSkipped, outroCountdown }

@immutable
class SkipBannerState {
  const SkipBannerState({
    required this.kind,
    required this.headline,
    this.countdownSeconds,
    this.undoTarget = Duration.zero,
  });

  final SkipBannerKind kind;
  final String headline;
  final int? countdownSeconds;
  final Duration undoTarget;

  @override
  bool operator ==(Object other) =>
      other is SkipBannerState &&
      other.kind == kind &&
      other.headline == headline &&
      other.countdownSeconds == countdownSeconds &&
      other.undoTarget == undoTarget;

  @override
  int get hashCode =>
      Object.hash(kind, headline, countdownSeconds, undoTarget);
}

@immutable
class SkipEvaluationResult {
  const SkipEvaluationResult._({
    this.seekTarget,
    this.shouldPlayNextEpisode = false,
  });

  const SkipEvaluationResult.none() : this._();
  const SkipEvaluationResult.seekTo(Duration target)
    : this._(seekTarget: target);
  const SkipEvaluationResult.playNextEpisode()
    : this._(shouldPlayNextEpisode: true);

  final Duration? seekTarget;
  final bool shouldPlayNextEpisode;
}

/// 跳过片头/片尾纯逻辑状态机（与 mpv 解耦，按 1 秒播放器时钟推进）。
class SkipIntroOutroEvaluator extends ChangeNotifier {
  static const int introMinGuardTailSeconds = 15;
  static const int outroMinGapSeconds = 20;
  static const int resumeThresholdSeconds = 5;
  static const int introBannerAutoHideTicks = 4;
  static const int outroCountdownStartSeconds = 3;

  String _activeEpisodeKey = '';
  bool _seenInitialPlayback = false;
  bool _introHandled = false;
  bool _outroHandled = false;
  int? _outroCountdown;
  int _introBannerTicksRemaining = 0;
  SkipBannerState? _banner;

  SkipBannerState? get banner => _banner;
  bool get introHandled => _introHandled;
  bool get outroHandled => _outroHandled;

  void resetForEpisode(String episodeKey) {
    _activeEpisodeKey = episodeKey;
    _seenInitialPlayback = false;
    _introHandled = false;
    _outroHandled = false;
    _outroCountdown = null;
    _introBannerTicksRemaining = 0;
    _setBanner(null);
  }

  SkipEvaluationResult onTick({
    required String episodeKey,
    required Duration position,
    required Duration duration,
    required bool canInteract,
    required bool isPlaying,
    required bool isBuffering,
    required bool isLoading,
    required bool resumePending,
    required bool hasActiveInteractiveSeek,
    required bool isSyncPlayActive,
    required bool isMovie,
    required bool hasNextEpisode,
    required int initialStartOffsetSeconds,
    required SkipIntroOutroConfig config,
    required bool masterEnabled,
  }) {
    if (episodeKey != _activeEpisodeKey) {
      resetForEpisode(episodeKey);
    }

    if (_banner?.kind == SkipBannerKind.introSkipped &&
        _introBannerTicksRemaining > 0) {
      _introBannerTicksRemaining--;
      if (_introBannerTicksRemaining == 0) {
        _setBanner(null);
      }
    }

    if (!canInteract ||
        isLoading ||
        resumePending ||
        hasActiveInteractiveSeek ||
        duration <= Duration.zero) {
      return const SkipEvaluationResult.none();
    }

    if (!_seenInitialPlayback) {
      _seenInitialPlayback = true;
      if (initialStartOffsetSeconds > resumeThresholdSeconds ||
          position.inSeconds > resumeThresholdSeconds) {
        _introHandled = true;
      }
    }

    if (!masterEnabled || isSyncPlayActive || !isPlaying || isBuffering) {
      if (_outroCountdown != null && (!masterEnabled || isSyncPlayActive)) {
        _outroCountdown = null;
        if (_banner?.kind == SkipBannerKind.outroCountdown) {
          _setBanner(null);
        }
      }
      return const SkipEvaluationResult.none();
    }

    if (!_introHandled && config.hasIntro) {
      if (position.inSeconds >= config.introSeconds) {
        _introHandled = true;
      } else if (duration.inSeconds >
          config.introSeconds + introMinGuardTailSeconds) {
        _introHandled = true;
        _introBannerTicksRemaining = introBannerAutoHideTicks;
        _setBanner(
          SkipBannerState(
            kind: SkipBannerKind.introSkipped,
            headline: '已自动跳过片头至 ${formatSkipSeconds(config.introSeconds)}',
          ),
        );
        return SkipEvaluationResult.seekTo(
          Duration(seconds: config.introSeconds),
        );
      } else {
        _introHandled = true;
      }
    }

    final canCheckOutro =
        !_outroHandled &&
        !isMovie &&
        hasNextEpisode &&
        config.hasOutro &&
        duration.inSeconds >
            config.introSeconds + config.outroSeconds + outroMinGapSeconds;

    if (canCheckOutro) {
      final outroTriggerSeconds = duration.inSeconds - config.outroSeconds;
      if (position.inSeconds >= outroTriggerSeconds) {
        if (_outroCountdown == null) {
          _outroCountdown = outroCountdownStartSeconds;
        } else {
          _outroCountdown = _outroCountdown! - 1;
        }
        final remaining = _outroCountdown!;
        if (remaining <= 0) {
          _outroCountdown = null;
          _outroHandled = true;
          _setBanner(null);
          return const SkipEvaluationResult.playNextEpisode();
        }
        _setBanner(
          SkipBannerState(
            kind: SkipBannerKind.outroCountdown,
            headline: '片尾剩余 $remaining 秒，即将播放下一集',
            countdownSeconds: remaining,
          ),
        );
      } else if (_outroCountdown != null) {
        _outroCountdown = null;
        if (_banner?.kind == SkipBannerKind.outroCountdown) {
          _setBanner(null);
        }
      }
    } else if (_outroCountdown != null) {
      _outroCountdown = null;
      if (_banner?.kind == SkipBannerKind.outroCountdown) {
        _setBanner(null);
      }
    }

    return const SkipEvaluationResult.none();
  }

  /// 用户手动拖动进度条或键盘快进退后，禁止自动回跳片头或重触片尾倒计时。
  void markUserSeek(
    Duration target, {
    Duration? duration,
    SkipIntroOutroConfig? config,
  }) {
    _introHandled = true;
    if (_banner?.kind == SkipBannerKind.introSkipped) {
      _introBannerTicksRemaining = 0;
      _setBanner(null);
    }
    if (_outroCountdown != null) {
      _outroCountdown = null;
      if (_banner?.kind == SkipBannerKind.outroCountdown) {
        _setBanner(null);
      }
    }
    if (duration != null &&
        duration > Duration.zero &&
        config != null &&
        config.hasOutro &&
        target.inSeconds >= duration.inSeconds - config.outroSeconds) {
      _outroHandled = true;
    }
  }

  /// 点击「撤销」返回应定位的起始时间（`Duration.zero`）。
  Duration? undoIntroSkip() {
    if (_banner?.kind != SkipBannerKind.introSkipped) return null;
    final target = _banner!.undoTarget;
    _introHandled = true;
    _introBannerTicksRemaining = 0;
    _setBanner(null);
    return target;
  }

  /// 点击「留在本集」后本集不再触发自动跳片尾。
  void cancelOutroCountdown() {
    _outroCountdown = null;
    _outroHandled = true;
    if (_banner?.kind == SkipBannerKind.outroCountdown) {
      _setBanner(null);
    }
  }

  /// 在设置面板手动点击立即跳片头时标记已处理。
  void triggerManualSkipIntro(int introSeconds) {
    _introHandled = true;
    _introBannerTicksRemaining = 0;
    if (_banner?.kind == SkipBannerKind.introSkipped) {
      _setBanner(null);
    }
  }

  void dismissBanner() {
    if (_banner == null) return;
    if (_banner!.kind == SkipBannerKind.outroCountdown) {
      cancelOutroCountdown();
      return;
    }
    _introBannerTicksRemaining = 0;
    _setBanner(null);
  }

  void _setBanner(SkipBannerState? next) {
    if (_banner == next) return;
    _banner = next;
    notifyListeners();
  }
}
