import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:media_kit/media_kit.dart';

/// 音频轨道语种分类（用于同流多音轨与跨源双语切换归类）。
enum AudioTrackLanguage {
  chinese('中文'),
  english('英文'),
  japanese('日语'),
  korean('韩语'),
  other('其他');

  const AudioTrackLanguage(this.label);
  final String label;
}

/// 播放器默认首选音轨语言偏好。
enum AudioTrackLanguagePreference {
  auto('片源默认', 'auto'),
  chinese('优先中文', 'zh'),
  english('优先英文', 'en');

  const AudioTrackLanguagePreference(this.label, this.storageValue);
  final String label;
  final String storageValue;

  static AudioTrackLanguagePreference parse(Object? value) {
    final raw = value?.toString().trim().toLowerCase() ?? '';
    return values.firstWhere(
      (item) =>
          item.storageValue == raw || item.name.toLowerCase() == raw,
      orElse: () => AudioTrackLanguagePreference.auto,
    );
  }

  /// 映射为 libmpv `alang` 选项值；`auto` 返回 `null` 以保留片源默认轨道顺序。
  String? get mpvAlang => switch (this) {
    AudioTrackLanguagePreference.auto => null,
    AudioTrackLanguagePreference.chinese =>
      'zh,zho,chi,chs,zh-Hans,zh-CN,cmn,cht,zh-Hant,zh-TW,zh-HK,yue',
    AudioTrackLanguagePreference.english => 'en,eng,en-US,en-GB',
  };

  AudioTrackLanguage? get targetLanguage => switch (this) {
    AudioTrackLanguagePreference.auto => null,
    AudioTrackLanguagePreference.chinese => AudioTrackLanguage.chinese,
    AudioTrackLanguagePreference.english => AudioTrackLanguage.english,
  };
}

final RegExp _unknownLangCodeRegex = RegExp(r'^(?:und|unk|zxx|none)$');
final RegExp _chineseExactCodeRegex = RegExp(
  r'^(?:zh|zho|chi|cmn|yue|chs|cht|sc|tc|zh[-_][a-z0-9-]+)$',
);
final RegExp _englishExactCodeRegex = RegExp(
  r'^(?:en|eng|en[-_][a-z0-9-]+)$',
);
final RegExp _japaneseExactCodeRegex = RegExp(
  r'^(?:ja|jpn|jp|ja[-_][a-z0-9-]+)$',
);
final RegExp _koreanExactCodeRegex = RegExp(
  r'^(?:ko|kor|kr|ko[-_][a-z0-9-]+)$',
);

final RegExp _subtitleNoiseRegex = RegExp(
  r'(?:(?:chinese|mandarin|english|japanese|korean|simplified|traditional)\s+)*(?:\bsubtitles?\b|\bsubs?\b)|(?:中英|双语|雙語|简体|簡體|繁体|繁體|简繁|簡繁|中文|英文|日文|韩文|韓文|特效)?字幕|中英双字|中英雙字|中字|雙字|双字|英字|日字|韩字|韓字',
  caseSensitive: false,
);

final RegExp _chineseKeywordRegex = RegExp(
  r'中文|汉语|漢語|国语|國語|普通话|普通話|粤语|粵語|台语|臺語|闽南语|閩南語|国配|國配|中配|粤配|粵配|台配|华语|華語|\b(?:chinese|mandarin|cantonese|taiwanese|putonghua)\b',
  caseSensitive: false,
);
final RegExp _englishKeywordRegex = RegExp(
  r'英语|英語|英文|美语|美語|英音|英配|\b(?:english)\b',
  caseSensitive: false,
);
final RegExp _japaneseKeywordRegex = RegExp(
  r'日语|日語|日文|日配|\b(?:japanese)\b',
  caseSensitive: false,
);
final RegExp _koreanKeywordRegex = RegExp(
  r'韩语|韓語|韩文|韓文|韩配|\b(?:korean)\b',
  caseSensitive: false,
);

final RegExp _bareLanguageTitleRegex = RegExp(
  r'^(?:中文|英文|英语|英語|日语|日語|韩语|韓語|chinese|english|japanese|korean|zh|zho|chi|cmn|yue|chs|cht|en|eng|ja|jpn|ko|kor|(?:zh|en|ja|ko)[-_][a-z0-9-]+)$',
  caseSensitive: false,
);

/// 只保留解复用器实际提供的音频轨道，过滤 `auto`/`no` 占位项并按 `id` 去重。
List<AudioTrack> playableAudioTracks(Iterable<AudioTrack> tracks) {
  final ids = <String>{};
  return tracks
      .where(
        (track) =>
            track.id != 'auto' && track.id != 'no' && ids.add(track.id),
      )
      .toList(growable: false);
}

/// 根据语言代码或轨道标题文本识别语种；字幕修饰词不视作音轨语种，无法确定返回 `null`。
AudioTrackLanguage? classifyAudioLanguageText(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) return null;
  final normalized = trimmed.toLowerCase().replaceAll('_', '-');
  if (_unknownLangCodeRegex.hasMatch(normalized)) return null;

  if (_chineseExactCodeRegex.hasMatch(normalized)) {
    return AudioTrackLanguage.chinese;
  }
  if (_englishExactCodeRegex.hasMatch(normalized)) {
    return AudioTrackLanguage.english;
  }
  if (_japaneseExactCodeRegex.hasMatch(normalized)) {
    return AudioTrackLanguage.japanese;
  }
  if (_koreanExactCodeRegex.hasMatch(normalized)) {
    return AudioTrackLanguage.korean;
  }

  final cleaned = trimmed.replaceAll(_subtitleNoiseRegex, ' ').trim();
  if (cleaned.isEmpty) return null;

  final matches = <AudioTrackLanguage>{
    if (_chineseKeywordRegex.hasMatch(cleaned)) AudioTrackLanguage.chinese,
    if (_englishKeywordRegex.hasMatch(cleaned)) AudioTrackLanguage.english,
    if (_japaneseKeywordRegex.hasMatch(cleaned)) AudioTrackLanguage.japanese,
    if (_koreanKeywordRegex.hasMatch(cleaned)) AudioTrackLanguage.korean,
  };
  return matches.length == 1 ? matches.single : null;
}

/// 综合音轨 `language` 与 `title` 推断音轨语种；缺失有效信息时返回 `null`。
AudioTrackLanguage? classifyAudioTrackLanguage(AudioTrack track) {
  return classifyAudioLanguageText(track.language) ??
      classifyAudioLanguageText(track.title);
}

/// 生成面向用户的可读音轨主标题。
String audioTrackLabel(AudioTrack track) {
  final lang = classifyAudioTrackLanguage(track);
  final title = (track.title ?? '').trim();
  final rawLang = (track.language ?? '').trim();

  if (lang != null) {
    if (title.isNotEmpty && !_bareLanguageTitleRegex.hasMatch(title)) {
      return '${lang.label} · $title';
    }
    return lang.label;
  }
  if (title.isNotEmpty) return title;
  if (rawLang.isNotEmpty &&
      !_unknownLangCodeRegex.hasMatch(rawLang.toLowerCase())) {
    return rawLang;
  }
  return '音轨 ${track.id}';
}

/// 生成音轨技术参数副标题（编码 / 声道 / 采样率 / 码率）。
String audioTrackSubtitle(AudioTrack track) {
  final parts = <String>[];
  final codec = (track.codec ?? '').trim();
  if (codec.isNotEmpty) {
    parts.add(codec.toUpperCase());
  }
  final channels = (track.channels ?? '').trim();
  if (channels.isNotEmpty) {
    parts.add(channels);
  } else {
    final count = track.channelscount ?? track.audiochannels;
    if (count != null && count > 0) {
      parts.add(switch (count) {
        1 => '单声道',
        2 => '2.0',
        6 => '5.1',
        8 => '7.1',
        _ => '$count声道',
      });
    }
  }
  final samplerate = track.samplerate;
  if (samplerate != null && samplerate > 0) {
    final khz = samplerate / 1000.0;
    final formatted = khz == khz.roundToDouble()
        ? '${khz.toInt()} kHz'
        : '${khz.toStringAsFixed(1)} kHz';
    parts.add(formatted);
  }
  final bitrate = track.bitrate;
  if (bitrate != null && bitrate > 0) {
    parts.add('${(bitrate / 1000).round()} kbps');
  }
  return parts.isEmpty ? '音频轨道 ${track.id}' : parts.join(' · ');
}

/// 提取用于播放器按钮的紧凑音轨语言短标签。
String audioTrackShortLabel(AudioTrack? track) {
  if (track == null) return '音轨';
  return classifyAudioTrackLanguage(track)?.label ?? '音轨';
}

/// 全播放器共用的同流音轨识别、偏好应用与切换控制器。
class PlaybackAudioTrackController extends ChangeNotifier {
  PlaybackAudioTrackController({required this.canInteract});

  final bool Function() canInteract;
  Player? _player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  List<AudioTrack> tracks = const [];
  String? selectedId;
  bool switching = false;
  String? error;
  AudioTrackLanguagePreference preference = AudioTrackLanguagePreference.auto;
  bool _userManuallySelected = false;
  bool _autoApplyAttempted = false;
  bool _resolvingNativeTrack = false;
  bool _disposed = false;
  int _generation = 0;

  AudioTrack? get selectedTrack {
    final id = selectedId;
    if (id != null && id != 'auto' && id != 'no') {
      for (final track in tracks) {
        if (track.id == id) return track;
      }
    }
    if (tracks.length == 1 && id != 'no') {
      return tracks.single;
    }
    return null;
  }

  AudioTrackLanguage? get selectedLanguage {
    final track = selectedTrack;
    return track == null ? null : classifyAudioTrackLanguage(track);
  }

  bool get hasMultipleTracks => tracks.length > 1;

  String get currentShortLabel => audioTrackShortLabel(selectedTrack);

  bool hasLanguageTrack(AudioTrackLanguage language) {
    return tracks.any(
      (track) => classifyAudioTrackLanguage(track) == language,
    );
  }

  void attach(
    Player player, {
    AudioTrackLanguagePreference preference = AudioTrackLanguagePreference.auto,
  }) {
    detach();
    _player = player;
    this.preference = preference;

    void refresh() {
      if (_disposed || !identical(_player, player)) return;
      final generation = _generation;
      tracks = playableAudioTracks(player.state.tracks.audio);
      final currentId = player.state.track.audio.id;
      if (currentId != 'auto' && currentId != 'no') {
        selectedId = currentId;
      } else if (tracks.length == 1 && player.platform is! NativePlayer) {
        selectedId = tracks.single.id;
      } else {
        selectedId = currentId;
      }
      notifyListeners();

      if (currentId == 'auto' &&
          tracks.isNotEmpty &&
          player.platform is NativePlayer) {
        unawaited(_resolveSelectedFromNative(player, generation));
      } else {
        _maybeApplyPreferredTrack(player, generation);
      }
    }

    _subscriptions.addAll([
      player.stream.tracks.listen((_) => refresh()),
      player.stream.track.listen((_) => refresh()),
    ]);
    refresh();
  }

  Future<void> _resolveSelectedFromNative(
    Player player,
    int generation,
  ) async {
    if (_resolvingNativeTrack ||
        _disposed ||
        generation != _generation ||
        !identical(_player, player)) {
      return;
    }
    final native = player.platform;
    if (native is! NativePlayer) return;
    _resolvingNativeTrack = true;
    try {
      final raw = jsonDecode(await native.getProperty('track-list'));
      if (_disposed ||
          generation != _generation ||
          !identical(_player, player)) {
        return;
      }
      if (raw is List && player.state.track.audio.id == 'auto') {
        for (final item in raw) {
          if (item is Map &&
              item['type'] == 'audio' &&
              item['selected'] == true &&
              item['id'] != null) {
            selectedId = '${item['id']}';
            notifyListeners();
            break;
          }
        }
      }
      _maybeApplyPreferredTrack(player, generation);
    } catch (_) {
      // 忽略暂未就绪时的 track-list 读取失败，等待后续流事件刷新。
    } finally {
      _resolvingNativeTrack = false;
    }
  }

  void _maybeApplyPreferredTrack(Player player, int generation) {
    if (_disposed ||
        generation != _generation ||
        !identical(_player, player) ||
        switching ||
        _userManuallySelected ||
        _autoApplyAttempted) {
      return;
    }
    final targetLang = preference.targetLanguage;
    if (targetLang == null || tracks.length < 2) return;

    final current = selectedTrack;
    if (current != null && classifyAudioTrackLanguage(current) == targetLang) {
      _autoApplyAttempted = true;
      return;
    }

    final match = _firstTrackForLanguage(targetLang);
    if (match == null || !canInteract()) return;
    _autoApplyAttempted = true;
    unawaited(select(match, markManual: false));
  }

  AudioTrack? _firstTrackForLanguage(AudioTrackLanguage target) {
    for (final track in tracks) {
      if (classifyAudioTrackLanguage(track) == target) {
        return track;
      }
    }
    return null;
  }

  /// 在同一媒体流内切换音轨：不重开 URL，不 seek，也不修改播放/倍速状态。
  Future<bool> select(AudioTrack track, {bool markManual = true}) async {
    final player = _player;
    if (_disposed ||
        player == null ||
        !canInteract() ||
        switching ||
        !tracks.any((candidate) => candidate.id == track.id)) {
      return false;
    }
    final generation = _generation;
    switching = true;
    error = null;
    notifyListeners();
    try {
      await player.setAudioTrack(track);
      if (generation != _generation || _disposed) return false;
      selectedId = track.id;
      if (markManual) {
        _userManuallySelected = true;
      }
      return true;
    } catch (_) {
      if (generation != _generation || _disposed) return false;
      error = '音轨切换失败，请重试或切换其他片源。';
      return false;
    } finally {
      if (generation == _generation && !_disposed) {
        switching = false;
        notifyListeners();
      }
    }
  }

  /// 尝试在当前流中切换到指定语种的首条音轨。
  Future<bool> selectLanguage(AudioTrackLanguage target) async {
    final match = _firstTrackForLanguage(target);
    if (match == null) return false;
    if (selectedId == match.id) {
      _userManuallySelected = true;
      return true;
    }
    return select(match, markManual: true);
  }

  /// 更新默认音轨语言偏好；当当前流可交互且存在对应语言轨时就地生效。
  Future<bool> setPreference(
    AudioTrackLanguagePreference next, {
    bool persist = true,
    bool applyToCurrentStream = true,
  }) async {
    preference = next;
    if (persist) {
      try {
        await GStorage.putSetting<String>(
          SettingsKeys.preferredAudioLanguage,
          next.storageValue,
        );
      } catch (_) {}
    }
    if (!_disposed) notifyListeners();

    final targetLang = next.targetLanguage;
    if (!applyToCurrentStream ||
        targetLang == null ||
        _player == null ||
        !canInteract()) {
      return false;
    }
    return selectLanguage(targetLang);
  }

  void detach() {
    _generation++;
    _player = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    tracks = const [];
    selectedId = null;
    switching = false;
    error = null;
    _userManuallySelected = false;
    _autoApplyAttempted = false;
    _resolvingNativeTrack = false;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    detach();
    super.dispose();
  }
}
