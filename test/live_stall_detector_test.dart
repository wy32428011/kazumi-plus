import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/services/live/live_stall_detector.dart';

void main() {
  group('LiveStallDetector', () {
    testWidgets('连续缓冲达到 6 秒触发超时换线，用户暂停不触发', (tester) async {
      var now = DateTime(2026, 12, 1, 21, 0, 0);
      final triggers = <String>[];
      final detector = LiveStallDetector(clock: () => now);
      addTearDown(detector.stop);

      detector.startReady(
        hasBackupLine: true,
        onStallTriggered: triggers.add,
      );

      // 先越过 3 秒起播宽限期
      now = now.add(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 4));

      // 用户手动暂停期间即使缓冲也不应触发换线
      detector.onPlayingChanged(false);
      detector.onBufferingChanged(true, isPlaying: false);
      now = now.add(const Duration(seconds: 8));
      await tester.pump(const Duration(seconds: 8));
      expect(triggers, isEmpty);

      // 恢复播放后连续缓冲满 6 秒应触发换线
      detector.onPlayingChanged(true);
      detector.onBufferingChanged(true, isPlaying: true);
      now = now.add(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 6));
      expect(triggers, ['播放持续卡顿（缓冲超时）']);
    });

    testWidgets('30 秒内出现 3 次 >=500ms 卡顿触发换线，宽限期内及单线路不误触', (tester) async {
      var now = DateTime(2026, 12, 1, 21, 10, 0);
      final triggers = <String>[];
      final detector = LiveStallDetector(clock: () => now);
      addTearDown(detector.stop);

      detector.startReady(
        hasBackupLine: false,
        onStallTriggered: triggers.add,
      );
      // 单线路时绝不触发
      now = now.add(const Duration(seconds: 5));
      detector.onBufferingChanged(true, isPlaying: true);
      now = now.add(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 7));
      expect(triggers, isEmpty);

      // 切为存在备用线路，并在 3 秒宽限期内产生一次 1 秒缓冲（应被忽略）
      detector.startReady(
        hasBackupLine: true,
        onStallTriggered: triggers.add,
      );
      now = now.add(const Duration(seconds: 1));
      detector.onBufferingChanged(true, isPlaying: true);
      now = now.add(const Duration(seconds: 1));
      detector.onBufferingChanged(false, isPlaying: true);
      expect(detector.recentStallCount, 0);

      // 越过宽限期后，3 次 >=500ms 卡顿后触发频繁缓冲换线
      now = now.add(const Duration(seconds: 3));
      for (var i = 0; i < 3; i++) {
        detector.onBufferingChanged(true, isPlaying: true);
        now = now.add(const Duration(milliseconds: 800));
        await tester.pump(const Duration(milliseconds: 800));
        detector.onBufferingChanged(false, isPlaying: true);
        now = now.add(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 2));
      }

      expect(triggers, ['当前线路频繁缓冲卡顿']);
    });
  });
}
