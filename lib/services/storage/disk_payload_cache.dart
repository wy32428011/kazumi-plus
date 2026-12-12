import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/utils/async_serial_queue.dart';
import 'package:path/path.dart' as p;

/// 按需磁盘大载荷缓存层（零常驻堆内存）。
///
/// 解决普通 `Hive.openBox<String>` 将数 MB ~ 数十 MB 的 M3U 播放列表、XMLTV EPG、
/// 赛程与榜单 JSON 全量常驻在 Dart 堆内存（RAM）并拖慢冷启动的问题：
/// - 具备物理路径的 Box：大文本原子落盘至同级 `payload_cache/<namespace>/` 目录，
///   Hive Box 内仅保留 1 字节轻量引用标记（`'1'`），常驻内存缩减 99.9%+，同时保持与
///   `box.clear()` 的生命周期一致性；
/// - 纯内存测试 Box（`box.path == null`）：自动透明回退至 Box 内存读写；
/// - 老版本升级：在 `evacuateLegacyPayloads` 中无损将旧 Box 大字符串迁出、清理崩溃残留
///   `.tmp` 文件并执行 `box.compact()` 收缩磁盘文件体积；
/// - 并发安全：内部通过 [AsyncSerialQueue] 串行化全部写入/删除/迁移操作，配合单调递增唯一
///   `.tmp` 文件名，彻底消除同键并发写盘抢占与读写删除交错竞态。
class DiskPayloadCache {
  DiskPayloadCache._({
    required Box<String> indexBox,
    required Directory? cacheDir,
  }) : _indexBox = indexBox,
       _cacheDir = cacheDir;

  factory DiskPayloadCache.forBox(
    Box<String> box, {
    required String namespace,
  }) {
    final boxPath = box.path;
    Directory? dir;
    if (boxPath != null && boxPath.isNotEmpty) {
      final parent = File(boxPath).parent;
      final safeNamespace = sanitizeNamespace(namespace);
      dir = Directory(p.join(parent.path, 'payload_cache', safeNamespace));
    }
    return DiskPayloadCache._(indexBox: box, cacheDir: dir);
  }

  static const String _refPrefix = '__disk_ref__:';

  final Box<String> _indexBox;
  final Directory? _cacheDir;
  final AsyncSerialQueue _serialQueue = AsyncSerialQueue();
  int _tempSeq = 0;
  bool _initialTempSweepDone = false;

  bool get isDiskBacked => _cacheDir != null;

  Directory? get cacheDirectory => _cacheDir;

  /// 将命名空间清洗为 Windows / iOS / Android TV / macOS / Linux 均合法的跨平台目录名。
  static String sanitizeNamespace(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'default';
    final cleaned = trimmed
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')
        .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
    if (cleaned.isEmpty) return 'default';
    // 进一步防御 Windows 保留设备名（CON, PRN, AUX, NUL, COM1..9, LPT1..9）
    final upper = cleaned.toUpperCase();
    if (const {
      'CON',
      'PRN',
      'AUX',
      'NUL',
      'COM1',
      'COM2',
      'COM3',
      'COM4',
      'COM5',
      'COM6',
      'COM7',
      'COM8',
      'COM9',
      'LPT1',
      'LPT2',
      'LPT3',
      'LPT4',
      'LPT5',
      'LPT6',
      'LPT7',
      'LPT8',
      'LPT9',
    }.contains(upper)) {
      return 'ns_$cleaned';
    }
    return cleaned.length > 64 ? cleaned.substring(0, 64) : cleaned;
  }

  static String _refKey(String key) => '$_refPrefix$key';

  File _fileForKey(String key) {
    final digest = sha256.convert(utf8.encode(key)).toString();
    return File(p.join(_cacheDir!.path, '$digest.cache'));
  }

  /// 清理目录内因断电、强杀或异常中断残留的 `*.tmp` 临时文件（串行队列保护下绝不误删在途写入）。
  Future<int> sweepTempFiles() => _serialQueue.run(_sweepTempFilesUnlocked);

  Future<int> _sweepTempFilesUnlocked() async {
    _initialTempSweepDone = true;
    final dir = _cacheDir;
    if (dir == null) return 0;
    try {
      if (!await dir.exists()) return 0;
      var removed = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          try {
            await entity.delete();
            removed++;
          } catch (_) {}
        }
      }
      return removed;
    } catch (_) {
      return 0;
    }
  }

  /// 将旧版本直接存放在 Hive Box 内的大文本载荷迁移至按需磁盘文件并压缩 Box。
  Future<int> evacuateLegacyPayloads({
    List<String> prefixes = const [],
    List<String> exactKeys = const [],
  }) => _serialQueue.run(() async {
    if (_cacheDir == null) return 0;
    if (!_initialTempSweepDone) {
      await _sweepTempFilesUnlocked();
    }

    final candidates = <String>[];
    for (final rawKey in _indexBox.keys) {
      if (rawKey is! String || rawKey.startsWith(_refPrefix)) continue;
      final matchedExact = exactKeys.contains(rawKey);
      final matchedPrefix =
          matchedExact ||
          prefixes.any(
            (prefix) => prefix.isNotEmpty && rawKey.startsWith(prefix),
          );
      if (matchedPrefix) {
        candidates.add(rawKey);
      }
    }
    if (candidates.isEmpty) return 0;

    var migrated = 0;
    for (final key in candidates) {
      final legacyValue = _indexBox.get(key);
      if (legacyValue == null) continue;
      final ok = await _writeDiskFileUnlocked(key, legacyValue);
      if (ok) {
        await _indexBox.put(_refKey(key), '1');
        await _indexBox.delete(key);
        migrated++;
      }
    }

    if (migrated > 0) {
      try {
        await _indexBox.compact();
      } catch (_) {}
    }
    return migrated;
  });

  /// 按需同步读取载荷（平时不驻留内存，仅调用时读取对应磁盘文件）。
  String? readSync(String key) {
    if (_cacheDir == null) {
      return _indexBox.get(key);
    }

    // 优先检查磁盘引用标记；若 Box 被 clear()，标记消失则视为已清理。
    if (_indexBox.get(_refKey(key)) == '1') {
      final file = _fileForKey(key);
      try {
        if (file.existsSync()) {
          return file.readAsStringSync();
        }
      } catch (_) {}
      // 磁盘缓存被外部清理或损坏时，若存在回退内联值仍可兜底读取。
      return _indexBox.get(key);
    }

    // 兼容尚未迁移的遗留内联键值或降级回退值。
    return _indexBox.get(key);
  }

  /// 原子写入载荷至磁盘，并在 Box 中仅记录 1 字节存在标记。
  Future<void> write(String key, String payload) => _serialQueue.run(() async {
    if (_cacheDir == null) {
      await _indexBox.put(key, payload);
      return;
    }
    if (!_initialTempSweepDone) {
      await _sweepTempFilesUnlocked();
    }

    final ok = await _writeDiskFileUnlocked(key, payload);
    if (ok) {
      await _indexBox.put(_refKey(key), '1');
      if (_indexBox.containsKey(key)) {
        await _indexBox.delete(key);
      }
    } else {
      // 极端文件系统只读/异常时优雅降级回 Box，并必须清理旧的磁盘引用标记，
      // 防止 readSync 继续命中陈旧或损坏的磁盘文件而忽略最新降级数据。
      await _indexBox.put(key, payload);
      if (_indexBox.containsKey(_refKey(key))) {
        await _indexBox.delete(_refKey(key));
      }
    }
  });

  /// 删除指定键值及其底层磁盘载荷文件。
  Future<void> delete(String key) =>
      _serialQueue.run(() => _deleteUnlocked(key));

  Future<void> _deleteUnlocked(String key) async {
    if (_indexBox.containsKey(key)) {
      await _indexBox.delete(key);
    }
    if (_indexBox.containsKey(_refKey(key))) {
      await _indexBox.delete(_refKey(key));
    }
    if (_cacheDir != null) {
      final file = _fileForKey(key);
      try {
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }

  /// 按逻辑 Key 前缀清理过期缓存（可指定保留的完整 Key 集合）。
  ///
  /// 空前缀直接忽略，且严格排除内部 `_refPrefix` 命名空间，防止 `prefix` 为 `'_'` 等字符时
  /// 误删其他前缀的磁盘引用标记或同一 Box 中的业务元数据键。
  Future<void> deleteByPrefix(
    String prefix, {
    Set<String> keepKeys = const {},
  }) => _serialQueue.run(() async {
    if (prefix.isEmpty) return;
    final toDelete = <String>{};
    final expectedRefPrefix = '$_refPrefix$prefix';

    for (final rawKey in _indexBox.keys) {
      if (rawKey is! String) continue;
      if (rawKey.startsWith(_refPrefix)) {
        if (rawKey.startsWith(expectedRefPrefix)) {
          final logicalKey = rawKey.substring(_refPrefix.length);
          if (!keepKeys.contains(logicalKey)) {
            toDelete.add(logicalKey);
          }
        }
      } else if (rawKey.startsWith(prefix) && !keepKeys.contains(rawKey)) {
        toDelete.add(rawKey);
      }
    }

    for (final key in toDelete) {
      await _deleteUnlocked(key);
    }
  });

  Future<bool> _writeDiskFileUnlocked(String key, String payload) async {
    final dir = _cacheDir;
    if (dir == null) return false;
    File? temp;
    var renamed = false;
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final target = _fileForKey(key);
      final seq = ++_tempSeq;
      temp = File('${target.path}.$seq.tmp');
      await temp.writeAsString(payload, flush: true);
      try {
        await temp.rename(target.path);
        renamed = true;
      } on FileSystemException {
        if (await target.exists()) {
          await target.delete();
        }
        await temp.rename(target.path);
        renamed = true;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      if (!renamed && temp != null) {
        try {
          if (await temp.exists()) {
            await temp.delete();
          }
        } catch (_) {}
      }
    }
  }
}
