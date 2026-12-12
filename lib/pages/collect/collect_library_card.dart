part of 'collect_library_view.dart';

Color _collectStatusColor(CollectType type, KazumiThemeTokens tokens) =>
    switch (type) {
      CollectType.watching => tokens.accent,
      CollectType.planToWatch => const Color(0xFF38BDF8),
      CollectType.watched => tokens.healthy,
      CollectType.onHold => tokens.warning,
      CollectType.abandoned => tokens.danger,
      CollectType.none => tokens.textMuted,
    };

class _CollectPosterCard extends StatelessWidget {
  const _CollectPosterCard({
    super.key,
    required this.entry,
    required this.showRating,
    required this.showStatus,
    required this.onOpen,
    required this.onChangeType,
  });

  final CollectedBangumi entry;
  final bool showRating;
  final bool showStatus;
  final VoidCallback onOpen;
  final ValueChanged<CollectType>? onChangeType;

  static const _coverRatio = 0.68;
  static bool _isCompact(double width) => width < 156;
  static double _titleHeight(TextScaler scaler, {bool compact = false}) =>
      (scaler.scale(compact ? 12.5 : 13.5) * 2.75).ceilToDouble();
  static double _detailsHeight(TextScaler scaler) =>
      (scaler.scale(11.5) * 1.45).ceilToDouble();

  static double extent(
    double width,
    TextScaler scaler, {
    required bool showRating,
    required bool showStatus,
  }) {
    final compact = _isCompact(width);
    final footerHeight = compact
        ? 14 + _titleHeight(scaler, compact: true) + 38
        : 16 +
              (_titleHeight(scaler) + 4 + _detailsHeight(scaler)).clamp(
                46.0,
                double.infinity,
              );
    return width / _coverRatio + footerHeight;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final item = entry.bangumiItem;
    final title = CollectLibraryQuery.titleOf(entry);
    final year = DateTime.tryParse(item.airDate)?.year;
    final type = CollectType.fromValue(entry.type);
    final statusColor = _collectStatusColor(type, tokens);
    final hasRating = showRating && item.ratingScore > 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = _isCompact(constraints.maxWidth);
        final menu = _CollectEntryMenu(entry: entry, onChanged: onChangeType);

        final card = Container(
          decoration: BoxDecoration(
            color: tokens.surface1,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: tokens.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: Semantics(
              button: true,
              label: [
                title,
                type.label,
                if (year != null) '$year 年',
                if (hasRating) '${item.ratingScore.toStringAsFixed(1)} 分',
              ].join('，'),
              child: InkWell(
                onTap: onOpen,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: AspectRatio(
                        aspectRatio: _coverRatio,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _CollectCover(item: item),
                            const Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 48,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Color(0xD90B0C0E),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (showStatus)
                              Positioned(
                                top: 6,
                                left: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xD90B0C0E),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: statusColor.withValues(
                                        alpha: 0.55,
                                      ),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    type.label,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: statusColor,
                                    ),
                                  ),
                                ),
                              ),
                            if (hasRating)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xD90B0C0E),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: KazumiThemeTokens.tungstenGold
                                          .withValues(alpha: 0.45),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    '★ ${item.ratingScore.toStringAsFixed(1)}',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: KazumiThemeTokens.tungstenGold,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsetsDirectional.fromSTEB(
                          compact ? 8 : 10,
                          6,
                          2,
                          4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            ExcludeSemantics(
                              child: SizedBox(
                                height: _titleHeight(scaler, compact: compact),
                                child: Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontSize: compact ? 12.5 : 13.5,
                                    height: 1.32,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: ExcludeSemantics(
                                    child: Text(
                                      [
                                        if (year != null) '$year',
                                        if (!showStatus) type.label,
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontSize: 11,
                                            color: tokens.textMuted,
                                          ),
                                    ),
                                  ),
                                ),
                                menu,
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        return TvFocusFrame(radius: 14, child: card);
      },
    );
  }
}

class _CollectListTile extends StatelessWidget {
  const _CollectListTile({
    super.key,
    required this.entry,
    required this.showRating,
    required this.onOpen,
    required this.onChangeType,
  });

  final CollectedBangumi entry;
  final bool showRating;
  final VoidCallback onOpen;
  final ValueChanged<CollectType>? onChangeType;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final item = entry.bangumiItem;
    final title = CollectLibraryQuery.titleOf(entry);
    final airDate = DateTime.tryParse(item.airDate);
    final metadata = [
      if (airDate != null) '${airDate.year} 年',
      if (showRating && item.ratingScore > 0)
        '★ ${item.ratingScore.toStringAsFixed(1)} 分',
    ];

    return TvFocusFrame(
      radius: 16,
      child: Container(
        decoration: BoxDecoration(
          color: tokens.surface1,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: tokens.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              Positioned.fill(
                child: Semantics(
                  button: true,
                  label: [title, ...metadata].join('，'),
                  child: InkWell(onTap: onOpen),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: IgnorePointer(
                        child: SizedBox(
                          width: 74,
                          height: 108,
                          child: _CollectCover(
                            item: item,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExcludeSemantics(
                            child: IgnorePointer(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 68,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    top: 2,
                                    bottom: 8,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              color: tokens.textPrimary,
                                              fontWeight: FontWeight.w700,
                                              height: 1.35,
                                            ),
                                      ),
                                      if (metadata.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          child: Text(
                                            metadata.join('  ·  '),
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: tokens.textSecondary,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          _CollectEntryMenu(
                            entry: entry,
                            onChanged: onChangeType,
                            showStatusLabel: true,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollectCover extends StatelessWidget {
  const _CollectCover({
    required this.item,
    this.borderRadius,
  });
  final BangumiItem item;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Hero(
      tag: item.id,
      transitionOnUserGestures: true,
      flightShuttleBuilder: NetworkImgLayer.heroFlightShuttleBuilder,
      child: NetworkImgLayer(
        src: item.images['large'] ?? item.images['common'] ?? '',
        width: constraints.maxWidth,
        height: constraints.maxHeight,
        borderRadius: borderRadius,
      ),
    ),
  );
}

class _CollectEntryMenu extends StatelessWidget {
  const _CollectEntryMenu({
    required this.entry,
    required this.onChanged,
    this.showStatusLabel = false,
  });
  final CollectedBangumi entry;
  final ValueChanged<CollectType>? onChanged;
  final bool showStatusLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final type = CollectType.fromValue(entry.type);
    final statusColor = _collectStatusColor(type, tokens);
    final title = CollectLibraryQuery.titleOf(entry);

    return KazumiMenuButton(
      enabled: onChanged != null,
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      menuChildren: [
        for (final status in CollectType.values.where(
          (type) => type.isCollected,
        ))
          KazumiMenuItem(
            selected: status == type,
            onPressed: onChanged == null || status == type
                ? null
                : () => onChanged!(status),
            label: status.label,
          ),
        const Divider(indent: 16, endIndent: 16),
        KazumiMenuItem(
          onPressed: onChanged == null
              ? null
              : () => onChanged!(CollectType.none),
          label: '取消收藏',
          destructive: true,
        ),
      ],
      builder: (context, toggle) {
        if (showStatusLabel) {
          return Tooltip(
            message: '调整《$title》的观看状态',
            child: Material(
              color: statusColor.withValues(alpha: 0.14),
              shape: StadiumBorder(
                side: BorderSide(color: statusColor.withValues(alpha: 0.40)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onChanged == null ? null : toggle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        type.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.expand_more_rounded,
                        size: 16,
                        color: statusColor,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        return SizedBox(
          width: 34,
          height: 34,
          child: IconButton(
            padding: EdgeInsets.zero,
            tooltip: '管理《$title》 · ${type.label}',
            onPressed: onChanged == null ? null : toggle,
            icon: Icon(
              Icons.more_horiz_rounded,
              size: 18,
              color: tokens.textSecondary,
            ),
          ),
        );
      },
    );
  }
}
