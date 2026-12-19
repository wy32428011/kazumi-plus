import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';

/// 短剧播完结束态与详情页「你可能还想看」推荐池。
///
/// 一次会话只建一次池子，「换一批」按游标往后轮换 [batchSize] 部，
/// 避免每次点「换一批」都重复返回同一批固定榜单剧目。
class ShortDramaEndPool {
  ShortDramaEndPool({
    required this.forDramaId,
    required List<ShortDramaItem> items,
    this.batchSize = defaultBatchSize,
  }) : items = List.unmodifiable(items);

  static const int defaultBatchSize = 3;
  static const int defaultTargetSize = 15;

  final String forDramaId;
  final List<ShortDramaItem> items;
  final int batchSize;

  int _cursor = 0;
  final Set<String> _shownKeys = {};

  int get cursor => _cursor;

  /// 构建推荐池：排除本剧自身、无封面项，并按核心剧名去重；优先同标签相关剧目。
  factory ShortDramaEndPool.build({
    required ShortDramaItem current,
    Iterable<ShortDramaItem> candidates = const [],
    int targetSize = defaultTargetSize,
    int batchSize = defaultBatchSize,
    bool Function(ShortDramaItem item)? isBlocked,
  }) {
    final currentKey = _dedupKey(current);
    final currentTags = {
      for (final tag in current.tags) normalizeShortDramaTag(tag),
    }..remove('');

    final scored =
        <({ShortDramaItem item, int overlap, int rank, int order})>[];
    final seenKeys = <String>{currentKey};
    var order = 0;

    for (final item in candidates) {
      if (item.id.isEmpty || item.id == current.id) continue;
      if (item.coverUrl.trim().isEmpty) continue;
      if (isBlocked != null && isBlocked(item)) continue;
      final key = _dedupKey(item);
      if (key.isEmpty || !seenKeys.add(key)) continue;

      var overlap = 0;
      if (currentTags.isNotEmpty) {
        for (final tag in item.tags) {
          if (currentTags.contains(normalizeShortDramaTag(tag))) {
            overlap++;
          }
        }
      }
      scored.add((
        item: item,
        overlap: overlap,
        rank: item.rank ?? 9999,
        order: order++,
      ));
    }

    scored.sort((a, b) {
      if (a.overlap != b.overlap) return b.overlap.compareTo(a.overlap);
      if (a.rank != b.rank) return a.rank.compareTo(b.rank);
      return a.order.compareTo(b.order);
    });

    final capped = [
      for (final entry in scored.take(targetSize)) entry.item,
    ];
    return ShortDramaEndPool(
      forDramaId: current.id,
      items: capped,
      batchSize: batchSize,
    );
  }

  static String _dedupKey(ShortDramaItem item) {
    final core = ShortDramaSourceService.normalizeCoreTitle(item.title);
    if (core.isEmpty) return item.id;
    final seq = ShortDramaSourceService.extractSequelNumber(item.title) ?? 1;
    return '$core#$seq';
  }

  /// 取出下一批推荐；池子轮完一圈时回到开头并标记 `wrapped = true`。
  ShortDramaRecommendationBatch nextBatch() {
    if (items.isEmpty) {
      return const ShortDramaRecommendationBatch(
        items: [],
        nextCursor: 0,
        wrapped: false,
        poolSize: 0,
      );
    }

    final size = batchSize.clamp(1, items.length);
    var wrapped = false;
    if (_cursor >= items.length) {
      _cursor = 0;
      _shownKeys.clear();
      wrapped = true;
    }

    final batch = <ShortDramaItem>[];
    var scanned = 0;
    while (batch.length < size && scanned < items.length) {
      if (_cursor >= items.length) {
        if (batch.isNotEmpty && items.length <= size) break;
        _cursor = 0;
        _shownKeys.clear();
        wrapped = true;
      }
      final candidate = items[_cursor++];
      scanned++;
      final key = _dedupKey(candidate);
      if (_shownKeys.add(key)) {
        batch.add(candidate);
      }
    }

    if (batch.isEmpty) {
      // 极端情况下所有项 key 冲突或已被消费，回绕从头取首批。
      _cursor = size % items.length;
      _shownKeys
        ..clear()
        ..addAll([for (final item in items.take(size)) _dedupKey(item)]);
      return ShortDramaRecommendationBatch(
        items: items.take(size).toList(growable: false),
        nextCursor: _cursor,
        wrapped: true,
        poolSize: items.length,
      );
    }

    return ShortDramaRecommendationBatch(
      items: List.unmodifiable(batch),
      nextCursor: _cursor,
      wrapped: wrapped,
      poolSize: items.length,
    );
  }
}
