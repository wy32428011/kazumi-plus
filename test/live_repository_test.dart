import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/services/live/live_repository.dart';

void main() {
  late Directory tempDir;
  late Box<String> sourcesBox;
  late Box<String> stateBox;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('kazumi_live_repo_test_');
    Hive.init(tempDir.path);
    sourcesBox = await Hive.openBox<String>('plus_live_sources_test');
    stateBox = await Hive.openBox<String>('plus_live_state_test');
  });

  setUp(() async {
    await sourcesBox.clear();
    await stateBox.clear();
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('增量安装预置订阅并保留用户删除与停用决定', () async {
    final repo = LiveRepository(sourcesBox: sourcesBox, stateBox: stateBox);
    await repo.init(forceReinit: true);

    expect(repo.subscriptions, hasLength(3));
    final vbskycn = repo.subscriptions.firstWhere(
      (s) => s.id == 'kazumi-plus.live.vbskycn',
    );
    final fanmingming = repo.subscriptions.firstWhere(
      (s) => s.id == 'kazumi-plus.live.fanmingming-v6',
    );
    expect(vbskycn.enabled, isTrue);
    expect(fanmingming.enabled, isFalse);
    expect(fanmingming.requiresIpv6, isTrue);

    await repo.setSubscriptionEnabled('kazumi-plus.live.vbskycn', false);
    await repo.removeSubscription('kazumi-plus.live.bestfan');

    // 重新初始化：不应强行恢复已停用或已删除的预置源
    final repoReloaded = LiveRepository(
      sourcesBox: sourcesBox,
      stateBox: stateBox,
    );
    await repoReloaded.init(forceReinit: true);
    expect(
      repoReloaded.subscriptions.any((s) => s.id == 'kazumi-plus.live.bestfan'),
      isFalse,
    );
    expect(
      repoReloaded.subscriptions
          .firstWhere((s) => s.id == 'kazumi-plus.live.vbskycn')
          .enabled,
      isFalse,
    );
  });

  test('收藏、最近观看上限（30条）、固定线路与冷却期隔离持久', () async {
    final repo = LiveRepository(sourcesBox: sourcesBox, stateBox: stateBox);
    await repo.init(forceReinit: true);

    await repo.toggleFavorite('cctv-1');
    expect(repo.isFavorite('cctv-1'), isTrue);
    await repo.toggleFavorite('cctv-1');
    expect(repo.isFavorite('cctv-1'), isFalse);
    await repo.toggleFavorite('weishi:湖南卫视');

    for (var i = 0; i < 35; i++) {
      await repo.recordRecentChannel('ch-$i');
    }
    expect(repo.recentChannelIds, hasLength(LiveRepository.maxRecentChannels));
    expect(repo.recentChannelIds.first, 'ch-34');

    await repo.setPinnedLineUrl('cctv-1', 'https://cdn.example.com/1.m3u8');
    expect(
      repo.pinnedLineUrl('cctv-1'),
      'https://cdn.example.com/1.m3u8',
    );

    final t0 = DateTime(2026, 12, 1, 15, 0);
    repo.markLineFailed('https://dead.example.com/live.m3u8', now: t0);
    expect(
      repo.isLineCoolingDown(
        'https://dead.example.com/live.m3u8',
        now: t0.add(const Duration(minutes: 5)),
      ),
      isTrue,
    );
    expect(
      repo.isLineCoolingDown(
        'https://dead.example.com/live.m3u8',
        now: t0.add(const Duration(minutes: 11)),
      ),
      isFalse,
    );

    await repo.upsertSubscription(
      const LiveSubscription(
        id: 'custom.1',
        name: '自定义',
        url: 'https://example.com/custom.m3u',
      ),
    );
    final repo2 = LiveRepository(sourcesBox: sourcesBox, stateBox: stateBox);
    await repo2.init(forceReinit: true);
    expect(repo2.isFavorite('weishi:湖南卫视'), isTrue);
    expect(repo2.pinnedLineUrl('cctv-1'), 'https://cdn.example.com/1.m3u8');
    expect(repo2.subscriptions.any((s) => s.id == 'custom.1'), isTrue);
  });
}
