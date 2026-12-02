import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/sports_live/sports_live_models.dart';
import 'package:kazumi/pages/route_error_page.dart';
import 'package:kazumi/pages/sports_live/sports_live_player_page.dart';
import 'package:kazumi/pages/sports_live/sports_live_search_page.dart';
import 'package:kazumi/pages/sports_live/sports_live_sources_page.dart';

final sportsLiveModule = createModule(
  path: '/sports-live',
  register: (c) {
    c
      ..route(
        '/play',
        child: (context, state) {
          final args = state.arguments;
          if (args is! SportsLivePlaybackArgs) {
            return const RouteErrorPage(message: '体育赛事直播参数无效，请返回频道重试。');
          }
          return SportsLivePlayerPage(args: args);
        },
      )
      ..route(
        '/search',
        child: (context, state) => const SportsLiveSearchPage(),
      )
      ..route(
        '/sources',
        child: (context, state) => const SportsLiveSourcesPage(),
      );
  },
);
