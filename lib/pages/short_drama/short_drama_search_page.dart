import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 红果短剧聚合搜索页：并发检索全网已启用的公开无加密短剧源。
class ShortDramaSearchPage extends StatefulWidget {
  const ShortDramaSearchPage({super.key, this.sourceService});

  final ShortDramaSourceService? sourceService;

  @override
  State<ShortDramaSearchPage> createState() => _ShortDramaSearchPageState();
}

class _ShortDramaSearchPageState extends State<ShortDramaSearchPage> {
  late final ShortDramaSourceService _sourceService =
      widget.sourceService ?? inject<ShortDramaSourceService>();
  final _controller = TextEditingController();

  bool _searching = false;
  bool _searched = false;
  List<ShortDramaItem> _results = const [];
  int _gen = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit(String raw) async {
    final q = raw.trim();
    final gen = ++_gen;
    if (q.isEmpty) {
      setState(() {
        _searching = false;
        _searched = false;
        _results = const [];
      });
      return;
    }
    setState(() {
      _searching = true;
      _searched = true;
    });
    final list = await _sourceService.searchDramas(q);
    if (!mounted || gen != _gen) return;
    setState(() {
      _results = list;
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Scaffold(
      backgroundColor: tokens.canvas,
      appBar: AppBar(
        backgroundColor: tokens.surface1,
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: '输入短剧剧名或关键词（如：闪婚 / 重生 / 古装）…',
            border: InputBorder.none,
            hintStyle: TextStyle(color: tokens.textMuted),
          ),
          style: TextStyle(color: tokens.textPrimary),
          onSubmitted: _submit,
        ),
        actions: [
          if (_controller.text.isNotEmpty)
            IconButton(
              tooltip: '清空',
              onPressed: () {
                _controller.clear();
                unawaited(_submit(''));
              },
              icon: const Icon(Icons.clear_rounded),
            ),
          IconButton(
            tooltip: '搜索',
            onPressed: () => unawaited(_submit(_controller.text)),
            icon: Icon(Icons.search_rounded, color: tokens.accent),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_searching) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: !_searched
                ? Center(
                    child: Text(
                      '输入剧名按回车，全网短剧源并发检索免费全集。',
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  )
                : _results.isEmpty && !_searching
                ? Center(
                    child: Text(
                      '未检索到相关短剧，请尝试缩短关键词。',
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    itemCount: _results.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final item = _results[idx];
                      return Material(
                        color: tokens.surface1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: tokens.hairline),
                        ),
                        child: ListTile(
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: SizedBox(
                              width: 44,
                              height: 60,
                              child: item.coverUrl.isNotEmpty
                                  ? NetworkImgLayer(
                                      src: item.coverUrl,
                                      width: 44,
                                      height: 60,
                                      borderRadius: BorderRadius.zero,
                                    )
                                  : ColoredBox(
                                      color: tokens.surface2,
                                      child: Icon(
                                        Icons.ondemand_video_rounded,
                                        color: tokens.accent,
                                      ),
                                    ),
                            ),
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            [
                              item.originLabel,
                              if (item.heatText.isNotEmpty) item.heatText,
                              ...item.tags.take(2),
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.textSecondary,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => context.pushNamed(
                            '/short-drama/detail',
                            arguments: item,
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
