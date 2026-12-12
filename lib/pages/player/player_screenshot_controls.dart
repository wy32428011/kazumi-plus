import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:kazumi/pages/player/controller/player_screenshot_controller.dart';

class PlayerScreenshotControls extends StatelessWidget {
  const PlayerScreenshotControls({
    super.key,
    required this.controller,
    required this.onCapture,
    required this.onReview,
  });
  final PlayerScreenshotController controller;
  final VoidCallback onCapture;
  final VoidCallback onReview;

  static const Color _amber = Color(0xFFE5B45B);
  static const Color _onAmber = Color(0xFF110E08);

  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '截取当前画面',
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            minimumSize: const Size(44, 44),
          ),
          onPressed: controller.busy ? null : onCapture,
          icon: controller.capturing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: _amber,
                  ),
                )
              : const Icon(Icons.photo_camera_outlined, size: 21),
        ),
        if (controller.candidates.isNotEmpty)
          IconButton(
            tooltip: '挑选截图 · ${controller.candidates.length} 张',
            style: IconButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size(44, 44),
            ),
            onPressed: controller.saving ? null : onReview,
            icon: Badge.count(
              count: controller.candidates.length,
              backgroundColor: _amber,
              textColor: _onAmber,
              textStyle: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
              child: const Icon(Icons.photo_library_outlined, size: 21),
            ),
          ),
      ],
    ),
  );
}
