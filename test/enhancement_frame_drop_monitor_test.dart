import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/pages/player/controller/enhancement_frame_drop_monitor.dart';
import 'package:kazumi/pages/player/controller/player_super_resolution.dart';

class _Playback {
  _Playback(
    this.tester, {
    bool isTelevision = true,
    SuperResolutionMode mode = SuperResolutionMode.quality,
    Future<int?> Function()? readDelayed,
  }) {
    monitor = EnhancementFrameDropMonitor(
      isTelevision: isTelevision,
      mode: mode,
      readDroppedFrames: () => dropped,
      readDelayedFrames: () {
        delayedReads++;
        return readDelayed?.call() ?? Future.value(delayed);
      },
      onDowngrade: changes.add,
    );
  }

  final WidgetTester tester;
  final changes = <SuperResolutionMode>[];
  late final EnhancementFrameDropMonitor monitor;
  int dropped = 0;
  int? delayed = 0;
  int delayedReads = 0;

  Future<void> update({
    bool playing = true,
    bool buffering = false,
    bool enabled = true,
  }) async {
    monitor.update(playing: playing, buffering: buffering, enabled: enabled);
    await tester.pump();
  }

  Future<void> advance(int dropped, {int? delayed, int seconds = 2}) async {
    this.dropped = dropped;
    this.delayed = delayed;
    await tester.pump(Duration(seconds: seconds));
  }
}

void main() {
  group('TV enhancement frame drops', () {
    testWidgets(
      'compares per-counter deltas without adding overlapping frames',
      (tester) async {
        final playback = _Playback(tester)..dropped = 1000;
        await playback.update();
        await playback.advance(1004, delayed: 0); // First high window.
        await playback.advance(1006, delayed: 3); // 2 dropped and 3 delayed.
        await playback.advance(1006, delayed: 7);
        expect(playback.changes, isEmpty);
        await playback.advance(1010, delayed: 7);
        expect(playback.changes, [SuperResolutionMode.efficiency]);
      },
    );

    for (final (reason, playing, buffering, enabled) in [
      ('pause', false, false, true),
      ('buffering', true, true, true),
      ('disabled protection', true, false, false),
    ]) {
      testWidgets('$reason between ticks starts two fresh full windows', (
        tester,
      ) async {
        final playback = _Playback(tester);
        await playback.update();
        await playback.advance(4);
        await playback.update(
          playing: playing,
          buffering: buffering,
          enabled: enabled,
        );
        playback.dropped = 100;
        await tester.pump(const Duration(milliseconds: 250));
        await playback.update();
        await playback.advance(104);
        expect(playback.changes, isEmpty);
        playback.dropped = 108;
        await tester.pump(const Duration(milliseconds: 1999));
        expect(playback.changes, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(playback.changes, [SuperResolutionMode.efficiency]);
      });
    }

    for (final resetDelayed in [false, true]) {
      testWidgets(
        '${resetDelayed ? 'delayed' : 'drop'} counter reset breaks the streak',
        (tester) async {
          final playback = _Playback(tester);
          await playback.update();
          await playback.advance(20, delayed: 20);
          final dropped = resetDelayed ? 40 : 0;
          final delayed = resetDelayed ? 0 : 40;
          await playback.advance(dropped, delayed: delayed);
          await playback.advance(dropped + 4, delayed: delayed);
          expect(playback.changes, isEmpty);
          await playback.advance(dropped + 8, delayed: delayed);
          expect(playback.changes, [SuperResolutionMode.efficiency]);
        },
      );
    }

    testWidgets('an unavailable VO counter falls back to drop counts', (
      tester,
    ) async {
      final playback = _Playback(
        tester,
        mode: SuperResolutionMode.efficiency,
        readDelayed: () => throw UnsupportedError('vo-delayed-frame-count'),
      );
      await playback.update();
      await playback.advance(4);
      expect(playback.changes, isEmpty);
      await playback.advance(8);
      expect(playback.changes, [SuperResolutionMode.off]);
    });

    testWidgets('a newly available VO counter starts with a baseline', (
      tester,
    ) async {
      final playback = _Playback(tester)..delayed = -1;
      await playback.update();
      await playback.advance(0, delayed: 100);
      await playback.advance(0, delayed: 104);
      expect(playback.changes, isEmpty);
      await playback.advance(0, delayed: 108);
      expect(playback.changes, [SuperResolutionMode.efficiency]);
    });

    testWidgets('a late sample from a stopped monitor cannot downgrade', (
      tester,
    ) async {
      final pending = Completer<int?>();
      var holdRead = false;
      final playback = _Playback(
        tester,
        readDelayed: () => holdRead ? pending.future : Future.value(0),
      );
      await playback.update();
      await playback.advance(4);
      holdRead = true;
      await playback.advance(8);
      playback.monitor.stop();
      holdRead = false;
      await playback.update();
      pending.complete(100);
      await tester.pump();
      await playback.advance(12);
      expect(playback.changes, isEmpty);
      await playback.advance(16);
      expect(playback.changes, [SuperResolutionMode.efficiency]);
    });

    testWidgets('a missing sample cannot combine two disjoint windows', (
      tester,
    ) async {
      final pending = Completer<int?>();
      var holdRead = false;
      final playback = _Playback(
        tester,
        readDelayed: () => holdRead ? pending.future : Future.value(0),
      );
      await playback.update();
      await playback.advance(4);
      holdRead = true;
      await playback.advance(8);
      holdRead = false;
      await playback.advance(12);
      pending.complete(100);
      await playback.advance(16);
      expect(playback.changes, isEmpty);
      await playback.advance(20);
      expect(playback.changes, [SuperResolutionMode.efficiency]);
    });
  });

  testWidgets('other devices keep 18 dropped frames per three-second window', (
    tester,
  ) async {
    final playback = _Playback(tester, isTelevision: false);
    await playback.update();
    await playback.advance(17, seconds: 3);
    await playback.advance(34, seconds: 3);
    await playback.advance(52, seconds: 3);
    expect(playback.changes, isEmpty);
    await playback.advance(70, seconds: 2);
    expect(playback.changes, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(playback.changes, [SuperResolutionMode.efficiency]);
    expect(playback.delayedReads, 0);
  });
}
