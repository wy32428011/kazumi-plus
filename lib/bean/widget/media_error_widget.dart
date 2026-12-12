import 'package:flutter/material.dart';
import 'package:kazumi/bean/widget/error_widget.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class MediaErrorWidget extends StatelessWidget {
  const MediaErrorWidget({
    super.key,
    required this.title,
    required this.errMsg,
    required this.icon,
  });

  final String title;
  final String errMsg;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    // 播放画布始终锁定深邃曜石暗房主题，避免浅色模式下错误叠层刺眼。
    return Theme(
      data: buildCinemaDarkTheme(context),
      child: GeneralErrorWidget(
        title: title,
        errMsg: errMsg,
        icon: icon,
        compact: true,
      ),
    );
  }
}
