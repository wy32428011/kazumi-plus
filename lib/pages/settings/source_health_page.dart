import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/modules/media/media_models.dart';
import 'package:kazumi/modules/media/work_cluster_models.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/media/source_health_repository.dart';
import 'package:kazumi/services/media/source_scoring_engine.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/television/tv_focus.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

/// 片源健康与智能选源诊断中心（`/settings/source-health`）。
class SourceHealthPage extends StatefulWidget {
  const SourceHealthPage({super.key});

  @override
  State<SourceHealthPage> createState() => _SourceHealthPageState();
}

class _SourceHealthPageState extends State<SourceHealthPage> {
  static final _kindOrder = {
    MediaKind.movie,
    MediaKind.tv,
    ...MediaKind.vodValues,
  };
  final _health = SourceHealthRepository.instance;
  final _scoring = SourceScoringEngine.instance;
  final _pluginsController = inject<PluginsController>();

  MediaKind _selectedKind = MediaKind.movie;
  late SourceRecommendationStrategy _strategy;
  late bool _autoFailover;

  @override
  void initState() {
    super.initState();
    _strategy = SourceRecommendationStrategy.parse(
      GStorage.getSetting(SettingsKeys.sourceRecommendationStrategy),
    );
    _autoFailover =
        GStorage.getSetting(SettingsKeys.autoFailoverEnabled) as bool? ?? true;
  }

  Future<void> _setStrategy(SourceRecommendationStrategy value) async {
    if (_strategy == value) return;
    setState(() => _strategy = value);
    await GStorage.putSetting(
      SettingsKeys.sourceRecommendationStrategy,
      value.name,
    );
  }

  Future<void> _setAutoFailover(bool value) async {
    setState(() => _autoFailover = value);
    await GStorage.putSetting(SettingsKeys.autoFailoverEnabled, value);
  }

  Future<void> _resetAll() async {
    final tokens = KazumiThemeTokens.of(context);
    final confirmed = await KazumiDialog.show<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: tokens.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: tokens.hairline),
        ),
        title: const Text('重置全部片源健康记录？'),
        content: const Text(
          '将清空所有片源的实测分辨率、延迟、吞吐统计以及熔断/验证冷却状态，不影响已安装的规则和片单。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认重置'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _health.clearAll();
    if (mounted) {
      KazumiDialog.showToast(message: '已重置全部片源健康与测速记录');
    }
  }

  List<Plugin> _pluginsFor(MediaKind kind) {
    final list = _pluginsController.pluginList.where((p) {
      if (!p.enabled) return false;
      if (kind == MediaKind.anime) {
        return p.supportedMediaTypes.contains(MediaKind.anime.name) ||
            p.catalog == null;
      }
      return p.supportedMediaTypes.contains(kind.name) &&
          p.catalog?.channels.containsKey(kind.name) == true;
    }).toList();
    list.sort((a, b) {
      final sa = _scoring.scorePlugin(a, kind);
      final sb = _scoring.scorePlugin(b, kind);
      return sb.compareTo(sa);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    final textTheme = Theme.of(context).textTheme;

    return SettingsDetailScaffold(
      title: const Text('片源健康与智能选源'),
      actions: [
        IconButton(
          tooltip: '打开规则管理',
          onPressed: () => context.pushNamed('/settings/plugin/'),
          icon: const Icon(Icons.extension_outlined),
        ),
        IconButton(
          tooltip: '重置全部健康记录',
          onPressed: _resetAll,
          icon: const Icon(Icons.restart_alt_rounded),
        ),
        const SizedBox(width: 4),
      ],
      body: AnimatedBuilder(
        animation: _health,
        builder: (context, _) {
          final plugins = _pluginsFor(_selectedKind);
          final now = DateTime.now();

          var healthyCount = 0;
          var cooldownCount = 0;
          var untestedCount = 0;
          for (final p in plugins) {
            final key = SourceHealthRepository.pluginIdentityKey(p);
            final h = _health.healthFor(key, _selectedKind);
            final captcha = _health.isSourceInCaptchaCooldown(
              key,
              _selectedKind,
              now: now,
            );
            if (captcha || (h != null && h.isCircuitOpen(now))) {
              cooldownCount++;
            } else if (h == null) {
              untestedCount++;
            } else {
              healthyCount++;
            }
          }

          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                children: [
                  // 1. 智能选源策略与播中容灾配置卡
                  Material(
                    color: tokens.surface1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(color: tokens.hairline),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: tokens.accentSoft,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.auto_graph_rounded,
                                  size: 20,
                                  color: tokens.accent,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '智能选源策略',
                                      style: textTheme.titleMedium?.copyWith(
                                        color: tokens.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '按实播解码分辨率、首包延迟、吞吐率与跨 CDN 稳定性综合打分，自动规避虚标与故障节点。',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final s in SourceRecommendationStrategy.values)
                                TvFocusFrame(
                                  radius: 999,
                                  child: ChoiceChip(
                                    label: Text(s.label),
                                    selected: _strategy == s,
                                    showCheckmark: false,
                                    backgroundColor: tokens.surface2,
                                    selectedColor: tokens.accentSoft,
                                    side: BorderSide(
                                      color: _strategy == s
                                          ? tokens.accent.withValues(alpha: 0.65)
                                          : tokens.hairline,
                                    ),
                                    labelStyle: TextStyle(
                                      fontSize: 13,
                                      fontWeight: _strategy == s
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: _strategy == s
                                          ? tokens.accent
                                          : tokens.textSecondary,
                                    ),
                                    onSelected: (_) => unawaited(_setStrategy(s)),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Divider(color: tokens.hairline, height: 1),
                          const SizedBox(height: 4),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '播中卡顿自动容灾切源',
                              style: textTheme.bodyLarge?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              '遭遇断流、404 或持续缓冲时，自动预探独立 CDN 备源并保进度热切（提供 6 秒撤销）',
                              style: textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                            value: _autoFailover,
                            onChanged: (v) => unawaited(_setAutoFailover(v)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 2. 频道切换胶囊与实时遥测摘要
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final kind in _kindOrder)
                            TvFocusFrame(
                              radius: 999,
                              child: ChoiceChip(
                                label: Text(kind.label),
                                selected: _selectedKind == kind,
                                showCheckmark: false,
                                backgroundColor: tokens.surface1,
                                selectedColor: tokens.accentSoft,
                                side: BorderSide(
                                  color: _selectedKind == kind
                                      ? tokens.accent.withValues(alpha: 0.6)
                                      : tokens.hairline,
                                ),
                                labelStyle: TextStyle(
                                  fontSize: 13,
                                  fontWeight: _selectedKind == kind
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _selectedKind == kind
                                      ? tokens.accent
                                      : tokens.textSecondary,
                                ),
                                onSelected: (_) =>
                                    setState(() => _selectedKind = kind),
                              ),
                            ),
                        ],
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _SummaryPill(
                            label: '健康 $healthyCount',
                            color: tokens.healthy,
                          ),
                          if (cooldownCount > 0)
                            _SummaryPill(
                              label: '冷却 $cooldownCount',
                              color: tokens.danger,
                            ),
                          _SummaryPill(
                            label: '待测 $untestedCount',
                            color: tokens.textSecondary,
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  if (plugins.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: tokens.surface1,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: tokens.hairline),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.extension_off_outlined,
                            size: 36,
                            color: tokens.textMuted,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '当前频道暂无已启用片源规则',
                            style: TextStyle(color: tokens.textSecondary),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () =>
                                context.pushNamed('/settings/plugin/'),
                            icon: const Icon(
                              Icons.extension_outlined,
                              size: 18,
                            ),
                            label: const Text('前往规则管理'),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final plugin in plugins)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _buildRuleHealthTile(
                          context,
                          tokens,
                          plugin,
                          now,
                        ),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRuleHealthTile(
    BuildContext context,
    KazumiThemeTokens tokens,
    Plugin plugin,
    DateTime now,
  ) {
    final identityKey = SourceHealthRepository.pluginIdentityKey(plugin);
    final health = _health.healthFor(identityKey, _selectedKind);
    final inCaptcha = _health.isSourceInCaptchaCooldown(
      identityKey,
      _selectedKind,
      now: now,
    );
    final isCircuitOpen = health != null && health.isCircuitOpen(now);
    final isHalfOpen = health != null && health.isHalfOpen(now);

    final (statusLabel, statusColor) = inCaptcha
        ? ('需人工验证', tokens.warning)
        : isCircuitOpen
        ? ('熔断冷却中', tokens.danger)
        : isHalfOpen
        ? ('半开试探', tokens.warning)
        : health == null
        ? ('待实测', tokens.textMuted)
        : ('健康', tokens.healthy);

    final score = _scoring.scorePlugin(plugin, _selectedKind, now: now);
    final scoreInt = (score * 100).round().clamp(0, 100);
    final verifiedBadge = health?.lastVerifiedProfile?.uiBadgeText ?? '';

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: tokens.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.35),
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  '$scoreInt',
                  style: TextStyle(
                    color: tokens.accent,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plugin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      plugin.baseUrl.isEmpty ? plugin.ruleId : plugin.baseUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textMuted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: statusColor.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _MetricBadge(label: '综合分 $scoreInt', highlight: true),
              if (verifiedBadge.isNotEmpty)
                _MetricBadge(label: '实测 $verifiedBadge', highlight: true),
              if (health?.ewmaTtfbMs != null)
                _MetricBadge(label: '首包 ${health!.ewmaTtfbMs!.round()}ms'),
              if (health?.ewmaThroughputKbps != null)
                _MetricBadge(
                  label:
                      '吞吐 ${(health!.ewmaThroughputKbps! / 1000).toStringAsFixed(1)}Mbps',
                ),
              if (health != null)
                _MetricBadge(
                  label: '起播 ${(health.startupSuccessRate * 100).round()}%',
                ),
              if (health != null && health.lastCdnGroup.isNotEmpty)
                _MetricBadge(label: 'CDN ${health.lastCdnGroup}'),
            ],
          ),
          if (health != null && health.lastError.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: tokens.warning.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '最近记录：${health.lastError}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: tokens.warning, fontSize: 11.5),
              ),
            ),
          ],
          if (health != null || inCaptcha) ...[
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (inCaptcha)
                  TextButton.icon(
                    onPressed: () {
                      _health.clearCaptchaCooldown(
                        identityKey,
                        kind: _selectedKind,
                      );
                      KazumiDialog.showToast(
                        message: '已解除 ${plugin.name} 冷却，下次请求将重新校验',
                      );
                    },
                    icon: const Icon(Icons.lock_open_rounded, size: 16),
                    label: const Text('解除验证冷却'),
                  ),
                TextButton.icon(
                  onPressed: () {
                    _health.resetSourceHealth(
                      identityKey,
                      kind: _selectedKind,
                    );
                    KazumiDialog.showToast(message: '已重置 ${plugin.name} 健康统计');
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('重置此源'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryPill extends StatelessWidget {
  const _SummaryPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _MetricBadge extends StatelessWidget {
  const _MetricBadge({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final tokens = KazumiThemeTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: highlight ? tokens.accentSoft : tokens.surface2,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlight
              ? tokens.accent.withValues(alpha: 0.35)
              : tokens.hairline,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
          color: highlight ? tokens.accent : tokens.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
