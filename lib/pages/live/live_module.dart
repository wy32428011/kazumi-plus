import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/live/live_models.dart';
import 'package:kazumi/pages/live/live_player_page.dart';
import 'package:kazumi/pages/live/live_search_page.dart';
import 'package:kazumi/pages/live/live_sources_page.dart';
import 'package:kazumi/pages/route_error_page.dart';

final liveModule = createModule(
  path: '/live',
  register: (c) {
    c
      ..route(
        '/play',
        child: (context, state) {
          final args = state.arguments;
          if (args is! LivePlaybackArgs) {
            return const RouteErrorPage(message: '直播播放参数无效，请返回直播列表重新进入。');
          }
          return LivePlayerPage(args: args);
        },
      )
      ..route(
        '/search',
        child: (context, state) => const LiveSearchPage(),
      )
      ..route(
        '/sources',
        child: (context, state) => const LiveSourcesPage(),
      );
  },
);
