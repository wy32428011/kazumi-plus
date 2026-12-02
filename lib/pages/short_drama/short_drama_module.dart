import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/short_drama/short_drama_models.dart';
import 'package:kazumi/pages/route_error_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_detail_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_player_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_search_page.dart';
import 'package:kazumi/pages/short_drama/short_drama_sources_page.dart';

final shortDramaModule = createModule(
  path: '/short-drama',
  register: (c) {
    c
      ..route(
        '/detail',
        child: (context, state) {
          final args = state.arguments;
          if (args is! ShortDramaItem) {
            return const RouteErrorPage(message: '短剧详情参数无效，请返回红果短剧频道重试。');
          }
          return ShortDramaDetailPage(item: args);
        },
      )
      ..route(
        '/play',
        child: (context, state) {
          final args = state.arguments;
          if (args is! ShortDramaPlaybackArgs) {
            return const RouteErrorPage(message: '短剧播放参数无效，请从详情页重试。');
          }
          return ShortDramaPlayerPage(args: args);
        },
      )
      ..route(
        '/search',
        child: (context, state) => const ShortDramaSearchPage(),
      )
      ..route(
        '/sources',
        child: (context, state) => const ShortDramaSourcesPage(),
      );
  },
);
