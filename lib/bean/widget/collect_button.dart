import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/collect/collect_type.dart';
import 'package:kazumi/pages/collect/collect_controller.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class CollectButton extends StatefulWidget {
  const CollectButton({
    super.key,
    required this.bangumiItem,
    this.color = Colors.white,
    this.onOpen,
    this.onClose,
  }) : _isExtended = false;

  const CollectButton.extend({
    super.key,
    required this.bangumiItem,
    this.color = Colors.white,
    this.onOpen,
    this.onClose,
  }) : _isExtended = true;

  final BangumiItem bangumiItem;
  final Color color;
  final bool _isExtended;
  final VoidCallback? onOpen;
  final VoidCallback? onClose;

  @override
  State<CollectButton> createState() => _CollectButtonState();
}

class _CollectButtonState extends State<CollectButton> {
  final _collectController = inject<CollectController>();

  String _labelFor(CollectType type) =>
      type == CollectType.none ? '未追' : type.label;

  IconData _iconFor(CollectType type) => switch (type) {
    CollectType.none => Icons.favorite_border_rounded,
    CollectType.watching => Icons.favorite_rounded,
    CollectType.planToWatch => Icons.star_rounded,
    CollectType.onHold => Icons.pending_actions_rounded,
    CollectType.watched => Icons.done_rounded,
    CollectType.abandoned => Icons.heart_broken_rounded,
  };

  Future<void> _selectType(CollectType type) async {
    if (!mounted ||
        type.value == _collectController.getCollectType(widget.bangumiItem)) {
      return;
    }
    await _collectController.addCollect(widget.bangumiItem, type: type.value);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final collectType = CollectType.fromValue(
      _collectController.getCollectType(widget.bangumiItem),
    );
    final isCollected = collectType != CollectType.none;

    return KazumiMenuButton(
      onClose: widget.onClose,
      onOpen: widget.onOpen,
      crossAxisUnconstrained: false,
      builder: (context, toggle) => widget._isExtended
          ? FilledButton.icon(
              onPressed: toggle,
              style: FilledButton.styleFrom(
                backgroundColor: isCollected ? tokens.accent : tokens.surface2,
                foregroundColor: isCollected
                    ? tokens.onAccent
                    : tokens.textPrimary,
                side: isCollected
                    ? null
                    : BorderSide(color: tokens.hairlineStrong),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: Icon(
                _iconFor(collectType),
                size: 18,
                color: isCollected ? tokens.onAccent : tokens.accent,
              ),
              label: Text(
                _labelFor(collectType),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            )
          : IconButton(
              onPressed: toggle,
              tooltip: _labelFor(collectType),
              icon: Icon(
                _iconFor(collectType),
                color: isCollected ? tokens.accent : widget.color,
              ),
            ),
      menuChildren: [
        for (final type in CollectType.values)
          KazumiMenuItem(
            label: _labelFor(type),
            selected: type == collectType,
            leadingIcon: Icon(_iconFor(type), size: 18),
            onPressed: () => _selectType(type),
          ),
      ],
    );
  }
}
