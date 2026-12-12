import 'package:flutter/material.dart';
import 'package:kazumi/pages/plugin_editor/rule_management_widgets.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class EditorTextField extends StatelessWidget {
  const EditorTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.helper,
    this.maxLines = 1,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? helper;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: theme.textTheme.labelLarge?.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            maxLines: maxLines,
            autocorrect: false,
            enableSuggestions: false,
            style: (maxLines > 1
                    ? theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.45,
                      )
                    : theme.textTheme.bodyMedium)
                ?.copyWith(color: tokens.textPrimary),
            decoration: ruleInputDecoration(context, hint: hint),
          ),
        ),
        if (helper != null) ...[
          const SizedBox(height: 5),
          Text(
            helper!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}

class EditorChoiceGroup<T> extends StatelessWidget {
  const EditorChoiceGroup({
    super.key,
    required this.value,
    required this.segments,
    required this.onChanged,
  });

  final T value;
  final List<ButtonSegment<T>> segments;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final tokens = KazumiThemeTokens.of(context);
      final wrap =
          constraints.maxWidth <
          segments.length * MediaQuery.textScalerOf(context).scale(68);

      Widget button(int index) {
        final segment = segments[index];
        final selected = segment.value == value;
        return Semantics(
          selected: selected,
          inMutuallyExclusiveGroup: true,
          child: Material(
            color: selected ? tokens.accentSoft : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: selected
                  ? BorderSide(color: tokens.accent.withValues(alpha: 0.55))
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: segment.enabled ? () => onChanged(segment.value) : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 56, minHeight: 40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: DefaultTextStyle.merge(
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected ? tokens.accent : tokens.textSecondary,
                      ),
                      child:
                          segment.label ??
                          segment.icon ??
                          const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      if (wrap) {
        return Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: tokens.hairline),
          ),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: List.generate(segments.length, button),
          ),
        );
      }
      return Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: tokens.hairline),
        ),
        child: Row(
          children: [
            for (var index = 0; index < segments.length; index++) ...[
              if (index > 0) const SizedBox(width: 4),
              Expanded(child: button(index)),
            ],
          ],
        ),
      );
    },
  );
}

class EditorSegmentedField<T> extends StatelessWidget {
  const EditorSegmentedField({
    super.key,
    required this.label,
    required this.value,
    required this.segments,
    required this.onChanged,
    this.description,
  });

  final String label;
  final T value;
  final List<ButtonSegment<T>> segments;
  final ValueChanged<T> onChanged;
  final String Function(T value)? description;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: tokens.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        EditorChoiceGroup<T>(
          value: value,
          segments: segments,
          onChanged: onChanged,
        ),
        if (description != null) ...[
          const SizedBox(height: 6),
          Text(
            description!(value),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

class EditorAnimatedSection extends StatelessWidget {
  const EditorAnimatedSection({
    super.key,
    required this.activeKey,
    required this.child,
  });
  final Object activeKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    curve: Curves.easeOutCubic,
    alignment: Alignment.topCenter,
    child: KeyedSubtree(key: ValueKey<Object>(activeKey), child: child),
  );
}

class EditorSubheader extends StatelessWidget {
  const EditorSubheader({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 14,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Text(
            label,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: tokens.accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
