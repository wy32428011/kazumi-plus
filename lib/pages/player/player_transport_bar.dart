import 'package:audio_video_progress_bar/audio_video_progress_bar.dart';
import 'package:flutter/material.dart';

enum PlayerTimeLabelPlacement {
  aboveProgress,
  besideProgress,
  afterPlaybackButtons;

  static PlayerTimeLabelPlacement forViewport(
    Size viewport, {
    required bool desktop,
  }) {
    if (desktop) return afterPlaybackButtons;
    final hasRoomForSideLabels =
        viewport.shortestSide >= 600 &&
        viewport.shortestSide / viewport.longestSide >= 9 / 16;
    return hasRoomForSideLabels ? besideProgress : aboveProgress;
  }
}

class PlayerTransportBar extends StatelessWidget {
  const PlayerTransportBar({
    super.key,
    required this.compact,
    required this.playPause,
    required this.nextEpisode,
    required this.progressBuilder,
    required this.timeLabel,
    required this.timePlacement,
    required this.controls,
    required this.fullscreen,
    this.isLive = false,
    this.liveIndicator,
    this.reloadButton,
  });

  final bool compact;
  final Widget playPause;
  final Widget nextEpisode;
  final Widget Function(TimeLabelLocation location) progressBuilder;
  final Widget timeLabel;
  final PlayerTimeLabelPlacement timePlacement;
  final Widget controls;
  final Widget fullscreen;
  final bool isLive;
  final Widget? liveIndicator;
  final Widget? reloadButton;

  @override
  Widget build(BuildContext context) {
    if (isLive) {
      final status = liveIndicator ?? timeLabel;
      return compact
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  playPause,
                  ?reloadButton,
                  const SizedBox(width: 4),
                  Expanded(child: status),
                  fullscreen,
                ],
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Row(
                    children: [
                      playPause,
                      nextEpisode,
                      ?reloadButton,
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: status,
                      ),
                      Expanded(child: controls),
                      fullscreen,
                    ],
                  ),
                ),
              ],
            );
    }

    return compact
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                playPause,
                Expanded(child: progressBuilder(TimeLabelLocation.none)),
                const SizedBox(width: 8),
                timeLabel,
                fullscreen,
              ],
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (timePlacement == PlayerTimeLabelPlacement.aboveProgress)
                Padding(
                  padding: const EdgeInsets.only(left: 14, bottom: 8),
                  child: timeLabel,
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: progressBuilder(
                  timePlacement == PlayerTimeLabelPlacement.besideProgress
                      ? TimeLabelLocation.sides
                      : TimeLabelLocation.none,
                ),
              ),
              const SizedBox(height: 2),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: Row(
                  children: [
                    playPause,
                    nextEpisode,
                    if (timePlacement ==
                        PlayerTimeLabelPlacement.afterPlaybackButtons)
                      Padding(
                        padding: const EdgeInsets.only(left: 8, right: 4),
                        child: timeLabel,
                      ),
                    Expanded(child: controls),
                    fullscreen,
                  ],
                ),
              ),
            ],
          );
  }
}
