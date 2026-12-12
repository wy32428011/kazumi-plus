import 'package:flutter/material.dart';

import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/widget/content_section.dart';
import 'package:kazumi/pages/about/about_widgets.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/theme/kazumi_theme_tokens.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key, required this.onCheckUpdate});

  final Future<bool> Function() onCheckUpdate;

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
    title: const Text('关于'),
    body: AboutContent(
      children: [
        _ProjectHeader(onCheckUpdate: onCheckUpdate),
        const SizedBox(height: 22),
        LayoutBuilder(
          builder: (context, constraints) {
            final sections = [
              ContentSection.group(
                title: '项目',
                children: const [
                  AboutLinkTile(
                    icon: Icons.code_rounded,
                    title: '源代码',
                    subtitle: '浏览分支代码与提交历史',
                    url: ApiEndpoints.sourceTreeUrl,
                  ),
                  AboutLinkTile(
                    icon: Icons.language_rounded,
                    title: '项目主页',
                    subtitle: '查看特性说明与文档索引',
                    url: ApiEndpoints.projectUrl,
                  ),
                  AboutLinkTile(
                    icon: Icons.bug_report_rounded,
                    title: '问题反馈',
                    subtitle: '报告异常或提交功能建议',
                    url: '${ApiEndpoints.sourceUrl}/issues',
                  ),
                  AboutLinkTile(
                    icon: Icons.folder_copy_outlined,
                    title: 'Gitee 镜像',
                    subtitle: '国内高速代码托管与版本发布源',
                    url: ApiEndpoints.giteeUrl,
                  ),
                ],
              ),
              ContentSection.group(
                title: '开源',
                children: const [
                  AboutLinkTile(
                    icon: Icons.handshake_outlined,
                    title: '贡献指南',
                    subtitle: '参与开发与规则规范指引',
                    url:
                        '${ApiEndpoints.sourceFilesUrl}/static/doc/CONTRIBUTING.md',
                  ),
                  AboutLinkTile.route(
                    icon: Icons.favorite_outline_rounded,
                    title: '致谢',
                    subtitle: '上游项目、公开服务与开源依赖',
                    route: '/settings/about/credits',
                  ),
                  AboutLinkTile(
                    icon: Icons.balance_rounded,
                    title: 'GPL-3.0 许可证',
                    subtitle: 'GNU 通用公共许可证第三版',
                    url: '${ApiEndpoints.sourceFilesUrl}/LICENSE',
                  ),
                  AboutLinkTile.route(
                    icon: Icons.description_outlined,
                    title: '第三方许可证',
                    subtitle: '全部依赖组件的开源署名',
                    route: '/settings/about/license',
                  ),
                ],
              ),
            ];
            if (constraints.maxWidth >= 640 &&
                MediaQuery.textScalerOf(context).scale(14) < 21) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: sections[0]),
                  const SizedBox(width: 16),
                  Expanded(child: sections[1]),
                ],
              );
            }
            return Column(
              children: [
                sections[0],
                const SizedBox(height: 20),
                sections[1],
              ],
            );
          },
        ),
      ],
    ),
  );
}

class _ProjectHeader extends StatelessWidget {
  const _ProjectHeader({required this.onCheckUpdate});

  final Future<bool> Function() onCheckUpdate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = KazumiThemeTokens.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: tokens.accent.withValues(alpha: isDark ? 0.30 : 0.24),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              tokens.accent.withValues(alpha: isDark ? 0.14 : 0.10),
              tokens.surface2,
            ),
            tokens.surface1,
          ],
        ),
      ),
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: tokens.accent.withValues(alpha: 0.45),
                  ),
                ),
                child: Icon(
                  Icons.local_movies_rounded,
                  size: 28,
                  color: tokens.accent,
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      'Kazumi Plus',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accentSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'v${ApiEndpoints.version}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: tokens.accent,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '覆盖动漫、影视点播、体育赛事、电视直播、F1 专区与红果短剧的多平台开源客户端。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CheckUpdateButton(onCheckUpdate: onCheckUpdate),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 42),
                  foregroundColor: tokens.textPrimary,
                  side: BorderSide(color: tokens.hairline),
                ),
                onPressed: () => openAboutLink(
                  context,
                  ApiEndpoints.releasePageUrl,
                ),
                icon: Icon(
                  Icons.history_edu_rounded,
                  size: 18,
                  color: tokens.accent,
                ),
                label: const Text('更新日志'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
