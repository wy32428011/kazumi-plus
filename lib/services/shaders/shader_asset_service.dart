import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle, AssetManifest;
import 'package:kazumi/services/logging/logger.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

class ShaderAssetService {
  late Directory shadersDirectory;
  bool _ready = false;
  Future<void>? _initFuture;

  static const String _stampFileName = '.kazumi_plus_shader_stamp_v1';

  /// 幂等按需准备着色器目录：若清单指纹印章与目标文件均存在，直接 0 I/O 跳过逐文件哈希校验。
  Future<void> ensureReady() {
    if (_ready) return Future.value();
    return _initFuture ??= _prepareShaders().whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> copyShadersToExternalDirectory() => ensureReady();

  Future<void> _prepareShaders() async {
    final assetManifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets = assetManifest.listAssets();
    final directory = await getApplicationSupportDirectory();
    shadersDirectory = Directory(path.join(directory.path, 'anime_shaders'));

    if (!await shadersDirectory.exists()) {
      await shadersDirectory.create(recursive: true);
      KazumiLogger().i(
        'ShaderManager: Create GLSL Shader: ${shadersDirectory.path}',
      );
    }

    final shaderFiles =
        assets
            .where(
              (String asset) =>
                  asset.startsWith('assets/shaders/') &&
                  asset.endsWith('.glsl'),
            )
            .toList()
          ..sort();

    final stampSignature = sha256
        .convert(utf8.encode(shaderFiles.join('\n')))
        .toString();
    final stampFile = File(path.join(shadersDirectory.path, _stampFileName));
    if (await stampFile.exists()) {
      try {
        final existingStamp = (await stampFile.readAsString()).trim();
        if (existingStamp == stampSignature) {
          final allPresent = shaderFiles.every((assetPath) {
            final fileName = assetPath.split('/').last;
            return File(
              path.join(shadersDirectory.path, fileName),
            ).existsSync();
          });
          if (allPresent) {
            _ready = true;
            return;
          }
        }
      } catch (_) {}
    }

    int copiedFilesCount = 0;
    int updatedFilesCount = 0;
    var allSucceeded = true;

    for (var filePath in shaderFiles) {
      final fileName = filePath.split('/').last;
      final targetFile = File(path.join(shadersDirectory.path, fileName));

      try {
        final data = await rootBundle.load(filePath);
        final List<int> bytes = data.buffer.asUint8List();

        if (await targetFile.exists()) {
          final existingBytes = await targetFile.readAsBytes();
          if (existingBytes.length == bytes.length &&
              sha256.convert(existingBytes) == sha256.convert(bytes)) {
            continue;
          }
          await targetFile.writeAsBytes(bytes, flush: true);
          updatedFilesCount++;
          KazumiLogger().i('ShaderManager: Update: ${targetFile.path}');
          continue;
        }

        await targetFile.writeAsBytes(bytes, flush: true);
        copiedFilesCount++;
        KazumiLogger().i('ShaderManager: Copy: ${targetFile.path}');
      } catch (e) {
        allSucceeded = false;
        KazumiLogger().e('ShaderManager: Copy: ($filePath)', error: e);
      }
    }

    if (allSucceeded) {
      try {
        await stampFile.writeAsString(stampSignature, flush: true);
      } catch (_) {}
      _ready = true;
    }
    KazumiLogger().i(
      'ShaderManager: $copiedFilesCount copied, $updatedFilesCount updated in ${shadersDirectory.path}',
    );
  }
}
