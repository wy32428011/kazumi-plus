import 'package:flutter/material.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';
import 'package:kazumi/utils/constants.dart';

class AnimeFilterResult {
  const AnimeFilterResult({
    required this.tag,
    required this.year,
    required this.sort,
  });

  final String tag;
  final String year;
  final String sort;
}

const List<String> animeYearOptions = [
  '2026',
  '2025',
  '2024',
  '2023',
  '2022',
  '2021',
  '2020',
  '2019',
  '2018',
  '2017',
  '2016',
  '2015',
  '2010年代',
  '2000年代',
  '更早',
];

const Map<String, String> animeSortOptions = {
  'heat': '热门推荐',
  'score': '评分最高',
  'rank': '排名优选',
  'date': '上映时间',
};

class AnimeFilterSheet extends StatefulWidget {
  const AnimeFilterSheet({
    super.key,
    required this.initialTag,
    required this.initialYear,
    required this.initialSort,
  });

  final String initialTag;
  final String initialYear;
  final String initialSort;

  @override
  State<AnimeFilterSheet> createState() => _AnimeFilterSheetState();
}

class _AnimeFilterSheetState extends State<AnimeFilterSheet> {
  late String _draftTag = widget.initialTag;
  late String _draftYear = widget.initialYear;
  late String _draftSort = widget.initialSort;

  void _reset() {
    setState(() {
      _draftTag = '';
      _draftYear = '';
      _draftSort = 'heat';
    });
  }

  void _apply() {
    Navigator.pop(
      context,
      AnimeFilterResult(
        tag: _draftTag,
        year: _draftYear,
        sort: _draftSort,
      ),
    );
  }

  Widget _buildSectionTitle(
    KazumiThemeTokens tokens,
    String title, {
    String? subtitle,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 10),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (subtitle != null && subtitle.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: ShapeDecoration(
                color: tokens.accentSoft,
                shape: const StadiumBorder(),
              ),
              child: Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.accent,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _pillChip(
    KazumiThemeTokens tokens, {
    required String label,
    required bool selected,
    required ValueChanged<bool> onSelected,
  }) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      shape: const StadiumBorder(),
      backgroundColor: tokens.surface2,
      selectedColor: tokens.accentSoft,
      side: BorderSide(
        color: selected
            ? tokens.accent.withValues(alpha: 0.68)
            : tokens.hairline,
      ),
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? tokens.accent : tokens.textSecondary,
      ),
      onSelected: onSelected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MaterialBottomSheetHeader(
            title: '筛选动漫',
            onClose: () => Navigator.pop(context),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              children: [
                _buildSectionTitle(
                  tokens,
                  '排序方式',
                  subtitle: animeSortOptions[_draftSort],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in animeSortOptions.entries)
                      _pillChip(
                        tokens,
                        label: entry.value,
                        selected: _draftSort == entry.key,
                        onSelected: (selected) {
                          if (selected) {
                            setState(() => _draftSort = entry.key);
                          }
                        },
                      ),
                  ],
                ),
                _buildSectionTitle(
                  tokens,
                  '年份时间',
                  subtitle: _draftYear.isEmpty ? '全部年份' : _draftYear,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _pillChip(
                      tokens,
                      label: '全部年份',
                      selected: _draftYear.isEmpty,
                      onSelected: (selected) {
                        if (selected) {
                          setState(() => _draftYear = '');
                        }
                      },
                    ),
                    for (final year in animeYearOptions)
                      _pillChip(
                        tokens,
                        label: year,
                        selected: _draftYear == year,
                        onSelected: (selected) {
                          setState(() => _draftYear = selected ? year : '');
                        },
                      ),
                  ],
                ),
                _buildSectionTitle(
                  tokens,
                  '题材标签',
                  subtitle: _draftTag.isEmpty ? '全部题材' : _draftTag,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _pillChip(
                      tokens,
                      label: '全部题材',
                      selected: _draftTag.isEmpty,
                      onSelected: (selected) {
                        if (selected) {
                          setState(() => _draftTag = '');
                        }
                      },
                    ),
                    for (final tag in defaultAnimeTags)
                      _pillChip(
                        tokens,
                        label: tag,
                        selected: _draftTag == tag,
                        onSelected: (selected) {
                          setState(() => _draftTag = selected ? tag : '');
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: _reset,
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('重置'),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _apply,
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: const Text('完成筛选'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
