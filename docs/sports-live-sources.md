# Kazumi Plus 体育赛事直播源核验与架构说明（2026-12-02）

## 1. 架构与存储隔离

- **独立频道入口**：放映室顶部频道栏新增「赛事直播」（`MediaKind.sportsLive`），原「体育」频道更名为「体育纪录」（`MediaKind.sports`），保持既有 79 部体育纪录片及本地点播库不受影响。「赛事直播」内含「赛事大厅（实时比分赛程 + 全球单场赛事信号）」「体育频道（按项目/地区分组）」「我的收藏」三大视图，支持搜索（`/sports-live/search`）与独立源管理（`/sports-live/sources`）。
- **完全隔离存储**：订阅列表、清单缓存、收藏、最近观看、固定线路与赛程缓存独立保存在本机 Hive 盒：
  - `plus_sports_live_sources_v1`
  - `plus_sports_live_state_v1`
  - **不写入**点播四表（`plus_source_*`）、通用直播两表（`plus_live_*`）、F1 两表（`plus_f1_*`）、规则文件（`plugins.json`）与动漫 WebDAV 同步目录（`/kazumiPlusSync`）。
- **预置增量安装**：`SportsLiveRepository` 通过 `sports_live_seeded_preset_ids_v1` 增量记录已安装过的预置源；用户禁用或删除任意预置源后，应用升级不会强制恢复。
- **低延迟统一播放器**：`SportsLivePlaybackSession` 复用 `MediaKind.live` 低延迟 `libmpv` 参数与容灾架构——播前 2.4 秒并发竞速（`LiveStreamProber.raceCandidates`，国内高速直连优先）+ 7 秒起播看门狗 + `LiveStallDetector` 播中卡顿检测自动换线与可撤销提示横幅，并按能力隐藏进度条、倍速、快进、弹幕、一起看与下载入口。

---

## 2. 预置体育赛事直播源池（2026-12-02 实网核验）

所有探测均在本地网络直连执行，保持标准 TLS 校验，不做任何反爬或 DRM 绕过：

| 稳定 ID | 名称 | 默认状态 | 更新机制 | 主 URL | 覆盖与 2026-12-02 实测复核情况 |
| --- | --- | --- | --- | --- | --- |
| `kazumi-plus.sports-live.bestfan` | 央视体育极速主源 (best-fan) | **启用**（优先级 1） | 每日构建 | `https://cdn.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8` | CCTV-5 / CCTV-5+ / CCTV-16 主力，实测 10/10 可播（最快 230ms） |
| `kazumi-plus.sports-live.vbskycn` | 央视 50fps 备源 (vbskycn · 可选) | **关闭**（优先级 2） | 每 6 小时自动检测 | `https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u` | 2026-12-02 复测当前已不含体育台（0 贡献），改为默认关闭按需启用 |
| `kazumi-plus.sports-live.ccsh` | 国内全品类体育台 (CCSH) | **启用**（优先级 3） | 每日多次 | `https://cdn.jsdelivr.net/gh/CCSH/IPTV@main/live.m3u` | 国内/港台主力体育台（风云足球、高网、台球、五星、广东、劲爆、山东、辽宁、纬来等）；已过滤地区限制伪 200 节点与 TLS 坏域 |
| `kazumi-plus.sports-live.jiandantv` | 国内多线体育备份 (IPTV2026) | **启用**（优先级 4） | 每日自动测速 | `https://cdn.jsdelivr.net/gh/jiandantv/IPTV2026@main/live.m3u` | 国内体育多线备份，实测 10/12 可播（最快 89ms） |
| `kazumi-plus.sports-live.doms9-events` | 全球实时单场赛事流 (doms9 · 可选) | **关闭**（优先级 5） | 每日多次 | `https://raw.githubusercontent.com/doms9/iptv/default/M3U8/events.m3u8` | 2026-12-02 复测 96% 条目为短时效过期/绑 IP 403 或 410/404 死链；改为默认关闭并优先直连 raw 减少 CDN 缓存滞后，聚合层同时屏蔽已知 403/410/404 死链域 |
| `kazumi-plus.sports-live.doms9-tv` | 国际一线体育频道 (doms9) | **启用**（优先级 6） | 每日多次 | `https://raw.githubusercontent.com/doms9/iptv/default/M3U8/TV.m3u8` | 24/7 国际体育台（ESPN/ESPN2、Sky Sports PL/F1、TNT Sports 1、NBA TV、beIN Sports、Tennis Channel、FloRacing 等），抽样 **10/12 可播**；聚合层自动过滤其中重复混入的 `Live Events` 单场死链 |
| `kazumi-plus.sports-live.akira-fast` | 海外免费 FAST 体育台 (akiralereal) | **启用**（优先级 7） | 每日社区维护 | `https://cdn.jsdelivr.net/gh/akiralereal/iptv@main/IPTV-overseas.m3u` | 海外免费 1080p FAST 体育台（FIFA+、Tennis Channel Intl、beIN Sports Xtra、World of Freesports、FloRacing、Sky Racing 1/2、SportsGrid、ACCDN、Pac-12），抽样 **9/10 可播** |
| `kazumi-plus.sports-live.iptv-org` | 全球开源体育扩展池 (iptv-org · 可选) | **关闭**（优先级 8） | 每日社区维护 | `https://iptv-org.github.io/iptv/categories/sports.m3u` | 全球公开体育扩展池，可在「赛事源管理」一键开启 |

- **伪 200 过滤与超时分级**：`LiveStreamProber` 拒绝 `text/html`/`text/plain` 地区封锁或频道不存在的伪 HTTP 200 响应；国际/海外及经代理转发的体育流将播前测速超时放宽至 5.5s、起播看门狗放宽至 16s、`libmpv` `network-timeout` 放宽至 15s（国内台维持 3s 竞速 + 9s 看门狗），并自动从 `Referer` 派生 `Origin` 请求头。
- **海外体育台代理规则预设**：在「设置 → 网络设置 → 需代理地址列表」中支持一键导入本次实测可用的海外体育频道域名规则，按规则代理转发提速且保持国内源直连。

> 画质真实性声明：频道列表与线路卡片不附带未经逐片证实的“4K”“蓝光”宣传词；仅在 `libmpv` 解出当前流实际宽高后于播放器内展示实测徽章。

---

## 3. 实时赛程与淘汰记录（2026-12-02）

- **ESPN 公开 Scoreboard API**（免 Key，实测 200 OK）：覆盖 `basketball/nba`、`soccer/eng.1`、`soccer/uefa.champions`、`soccer/esp.1`、`soccer/ita.1`、`soccer/ger.1`、`soccer/fra.1`、`soccer/chn.1`、`tennis/atp`、`tennis/wta`、`mma/ufc`、`racing/f1`、`hockey/nhl`、`football/nfl`、`baseball/mlb` 共 15 个联赛。
- **央视体育 CNTV 节目单**（实测 200 OK）：`cctv5`（24 档）、`cctv5plus`（18 档）、`cctvfyzq`（19 档）当日中文赛事直播时段。
- **本轮已淘汰候选**：`xjzhang318/TV`（抽样多路超时、RTSP 或喜马拉雅音频流）、`sm-monirulislam/Upcoming-and-Live-Sports-Data`（主体为 `cenc.mpd` DRM 加密流且明文流多为 403）。

---

## 4. 验收边界声明

- 以上核验基于命令行 HTTP/M3U8 探针、`ffprobe` 抽样解码、Dart 生产服务实网冒烟、静态分析与单元/Widget 测试；**不等同于 Windows / Android 手机 / Android TV / Apple 真机端长时连续播放、遥控器换台与自动切线手测通过**。各端真机实播须在目标构建后独立验收。
