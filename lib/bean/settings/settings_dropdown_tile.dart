import 'package:flutter/material.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class SettingsDropdownTile<T> extends StatefulWidget {
  const SettingsDropdownTile({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.leading,
    this.description,
    this.icons = const {},
    this.fallbackLabel = '',
    this.enabled = true,
  });

  final Widget title;
  final IconData? leading;
  final Widget? description;
  final T value;
  final Map<T, String> options;
  final Map<T, IconData> icons;
  final ValueChanged<T> onChanged;
  final String fallbackLabel;
  final bool enabled;

  @override
  State<SettingsDropdownTile<T>> createState() =>
      _SettingsDropdownTileState<T>();
}

class _SettingsDropdownTileState<T> extends State<SettingsDropdownTile<T>> {
  final _controller = MenuController();

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final enabled = widget.enabled && widget.options.isNotEmpty;
    return SettingsTile(
      leading: widget.leading,
      title: widget.title,
      description: widget.description,
      enabled: enabled,
      onPressed: (_) =>
          _controller.isOpen ? _controller.close() : _controller.open(),
      value: KazumiMenuButton(
        controller: _controller,
        enabled: enabled,
        builder: (_, _) => Container(
          padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
          decoration: BoxDecoration(
            color: tokens.surface2,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: tokens.hairlineStrong, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.options[widget.value] ?? widget.fallbackLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: enabled ? tokens.textPrimary : tokens.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.arrow_drop_down_rounded,
                size: 20,
                color: enabled ? tokens.accent : tokens.textMuted,
              ),
            ],
          ),
        ),
        menuChildren: [
          for (final entry in widget.options.entries)
            KazumiMenuItem(
              label: entry.value,
              selected: entry.key == widget.value,
              leadingIcon: widget.icons[entry.key] == null
                  ? null
                  : Icon(widget.icons[entry.key]),
              requestFocusOnHover: false,
              onPressed: enabled ? () => widget.onChanged(entry.key) : null,
            ),
        ],
      ),
    );
  }
}
