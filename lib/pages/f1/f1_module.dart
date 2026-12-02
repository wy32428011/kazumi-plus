import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/modules/f1/f1_models.dart';
import 'package:kazumi/pages/f1/f1_live_player_page.dart';
import 'package:kazumi/pages/f1/f1_replay_player_page.dart';
import 'package:kazumi/pages/f1/f1_search_page.dart';
import 'package:kazumi/pages/f1/f1_sources_page.dart';
import 'package:kazumi/pages/route_error_page.dart';

final f1Module = createModule(
  path: '/f1',
  register: (c) {
    c
      ..route(
        '/live',
        child: (context, state) {
          final args = state.arguments;
          if (args is! F1LivePlaybackArgs) {
            return const RouteErrorPage(message: 'F1 直播播放参数无效，请返回 F1 频道重试。');
          }
          return F1LivePlayerPage(args: args);
        },
      )
      ..route(
        '/replay',
        child: (context, state) {
          final args = state.arguments;
          if (args is! F1ReplayPlaybackArgs) {
            return const RouteErrorPage(message: 'F1 回放播放参数无效，请返回 F1 频道重试。');
          }
          return F1ReplayPlayerPage(args: args);
        },
      )
      ..route(
        '/search',
        child: (context, state) => const F1SearchPage(),
      )
      ..route(
        '/sources',
        child: (context, state) => const F1SourcesPage(),
      );
  },
);
