import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/pages/collect/collect_controller.dart';
import 'package:kazumi/pages/download/download_controller.dart';
import 'package:kazumi/pages/history/history_controller.dart';
import 'package:kazumi/pages/my/my_controller.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/repositories/collect_crud_repository.dart';
import 'package:kazumi/repositories/collect_repository.dart';
import 'package:kazumi/repositories/download_repository.dart';
import 'package:kazumi/repositories/danmaku_shield_repository.dart';
import 'package:kazumi/repositories/history_repository.dart';
import 'package:kazumi/repositories/search_history_repository.dart';
import 'package:kazumi/services/download/download_manager.dart';
import 'package:kazumi/services/player/audio_controller.dart';
import 'package:kazumi/services/player/history_playback_service.dart';
import 'package:kazumi/services/shaders/shader_asset_service.dart';
import 'package:kazumi/services/sync/danmaku_shield_sync_service.dart';
import 'package:kazumi/services/sync/webdav.dart';
import 'package:kazumi/services/f1/f1_live_service.dart';
import 'package:kazumi/services/f1/f1_replay_service.dart';
import 'package:kazumi/services/f1/f1_repository.dart';
import 'package:kazumi/services/f1/f1_schedule_service.dart';
import 'package:kazumi/services/live/live_epg_service.dart';
import 'package:kazumi/services/live/live_repository.dart';
import 'package:kazumi/services/live/live_source_service.dart';
import 'package:kazumi/services/media/media_catalog.dart';
import 'package:kazumi/services/media/rule_media_catalog_service.dart';
import 'package:kazumi/services/media/source_scoring_engine.dart';
import 'package:kazumi/services/short_drama/hongguo_catalog_service.dart';
import 'package:kazumi/services/short_drama/short_drama_repository.dart';
import 'package:kazumi/services/short_drama/short_drama_source_service.dart';
import 'package:kazumi/services/sports_live/sports_live_repository.dart';
import 'package:kazumi/services/sports_live/sports_live_schedule_service.dart';
import 'package:kazumi/services/sports_live/sports_live_source_service.dart';

/// Root-owned application data and cross-feature coordinators.
///
/// This module intentionally has no path, so its registrations live for the
/// whole application. Page and feature-local state belongs in route `provide`
/// callbacks or path-bearing modules instead.
final coreModule = createModule(
  register: (c) {
    c
      // Repository layer.
      ..addSingleton<ICollectRepository>(CollectRepository.new)
      ..addSingleton<ISearchHistoryRepository>(SearchHistoryRepository.new)
      ..addSingleton<ICollectCrudRepository>(CollectCrudRepository.new)
      ..addSingleton<IHistoryRepository>(HistoryRepository.new)
      ..addSingleton<IDownloadRepository>(DownloadRepository.new)
      ..addSingleton<IDanmakuShieldRepository>(DanmakuShieldRepository.new)
      // Service layer.
      ..addSingleton<IDownloadManager>(DownloadManager.new)
      ..addSingleton<AudioController>(AudioController.new)
      ..addSingleton<HistoryPlaybackService>(HistoryPlaybackService.new)
      ..addSingleton<ShaderAssetService>(ShaderAssetService.new)
      ..addSingleton<WebDav>(WebDav.new)
      ..addSingleton<DanmakuShieldSyncService>(DanmakuShieldSyncService.new)
      // Cross-feature state and coordinators.
      ..addSingleton<PluginsController>(PluginsController.new)
      ..addSingleton<MediaCatalogService>(
        (PluginsController plugins) => RuleMediaCatalogService(
          plugins,
          scoreProvider: (plugin, kind) =>
              SourceScoringEngine.instance.scorePlugin(plugin, kind),
        ),
      )
      ..addSingleton<CollectController>(CollectController.new)
      ..addSingleton<HistoryController>(HistoryController.new)
      ..addSingleton<MyController>(MyController.new)
      ..addSingleton<DownloadController>(DownloadController.new)
      // Live TV services (isolated local storage).
      ..addInstance<LiveRepository>(LiveRepository.instance)
      ..addSingleton<LiveEpgService>(
        (LiveRepository repo) => LiveEpgService(repository: repo),
      )
      ..addSingleton<LiveSourceService>(
        (LiveRepository repo, LiveEpgService epg) =>
            LiveSourceService(repository: repo, epgService: epg),
      )
      // F1 dedicated channel services (isolated local storage).
      ..addInstance<F1Repository>(F1Repository.instance)
      ..addSingleton<F1LiveService>(
        (F1Repository repo, LiveEpgService epg) =>
            F1LiveService(repository: repo, epgService: epg),
      )
      ..addSingleton<F1ReplayService>(
        (F1Repository repo) => F1ReplayService(repository: repo),
      )
      ..addSingleton<F1ScheduleService>(
        (F1Repository repo) => F1ScheduleService(repository: repo),
      )
      // Sports Live channel services (isolated local storage).
      ..addInstance<SportsLiveRepository>(SportsLiveRepository.instance)
      ..addSingleton<SportsLiveSourceService>(
        (SportsLiveRepository repo, LiveEpgService epg) =>
            SportsLiveSourceService(repository: repo, epgService: epg),
      )
      ..addSingleton<SportsLiveScheduleService>(
        (SportsLiveRepository repo) =>
            SportsLiveScheduleService(repository: repo),
      )
      // Hongguo Short Drama channel services (isolated local storage; playback rules unified in PluginsController).
      ..addInstance<ShortDramaRepository>(ShortDramaRepository.instance)
      ..addSingleton<HongguoCatalogService>(
        (ShortDramaRepository repo) => HongguoCatalogService(repository: repo),
      )
      ..addSingleton<ShortDramaSourceService>(
        (ShortDramaRepository repo, PluginsController plugins) =>
            ShortDramaSourceService(
              repository: repo,
              pluginsController: plugins,
            ),
      );
  },
);
