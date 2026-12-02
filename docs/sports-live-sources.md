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

| 稳定 ID | 名称 | 默认状态 | 更新机制 | 主 URL（jsDelivr 国内镜像） | 覆盖与 2026-12-02 实测情况 |
| --- | --- | --- | --- | --- | --- |
| `kazumi-plus.sports-live.bestfan` | 央视体育极速主源 (best-fan) | **启用**（优先级 1） | 每日构建 | `https://cdn.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8` | CCTV-5 / CCTV-5+ 1080p 主力（实测最高 6,797 KB/s） |
| `kazumi-plus.sports-live.vbskycn` | 央视 50fps 备源 (vbskycn) | **启用**（优先级 2） | 每 6 小时自动检测 | `https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u` | CCTV-5+ 1080p50 / 四海钓鱼（实测 3,830 KB/s） |
| `kazumi-plus.sports-live.ccsh` | 国内全品类体育台 (CCSH) | **启用**（优先级 3） | 每日多次 | `https://cdn.jsdelivr.net/gh/CCSH/IPTV@main/live.m3u` | 35 路国内/港台体育台（风云足球、高尔夫网球、央视台球、五星、广东、劲爆、足球频道、山东、辽宁、纬来等），山东/辽宁/风云足球等 66–200ms 秒开 `#EXTM3U` |
| `kazumi-plus.sports-live.jiandantv` | 国内多线体育备份 (IPTV2026) | **启用**（优先级 4） | 每日自动测速 | `https://cdn.jsdelivr.net/gh/jiandantv/IPTV2026@main/live.m3u` | 27 路国内体育台，风云足球 76ms、山东 66ms、辽宁 77ms、北京体育休闲/央视台球 200 OK `#EXTM3U` |
| `kazumi-plus.sports-live.doms9-events` | 全球实时单场赛事流 (doms9) | **启用**（优先级 5） | 每日多次 | `https://cdn.jsdelivr.net/gh/doms9/iptv@default/M3U8/events.m3u8` | **353 条实时单场流**（NBA 94、NHL 56、NCAA 33、英超 20、西甲 8、国王杯 12、德国杯 12 等），聚合层自动合并同场多线；抽样 NBA 流 3/5 返回 `#EXTM3U` |
| `kazumi-plus.sports-live.doms9-tv` | 国际一线体育频道 (doms9) | **启用**（优先级 6） | 每日多次 | `https://cdn.jsdelivr.net/gh/doms9/iptv@default/M3U8/TV.m3u8` | **345 个国际体育台**（ESPN/ESPN2、Sky Sports 全系、TNT Sports 1–4、NBA TV、beIN Sports、Tennis/Golf Channel 等），抽样 5/6 返回 `#EXTM3U`；ESPN `ffprobe` 实测 **H.264 1280×720 @ 59.94fps + AAC** |
| `kazumi-plus.sports-live.akira-fast` | 海外免费 FAST 体育台 (akiralereal) | **启用**（优先级 7） | 每日社区维护 | `https://cdn.jsdelivr.net/gh/akiralereal/iptv@main/IPTV-overseas.m3u` | 13 个免翻 1080p FAST 体育台（FIFA+、Tennis Channel Intl、beIN Sports Xtra、World of Freesports、FloRacing、Sky Racing 1/2、SportsGrid、ACCDN、Pac-12），抽样 7/8 返回 200 `#EXTM3U` |
| `kazumi-plus.sports-live.iptv-org` | 全球开源体育扩展池 (iptv-org) | **关闭**（可选开启） | 每日社区维护 | `https://iptv-org.github.io/iptv/categories/sports.m3u` | 533 个全球公开体育台，可在「赛事源管理」一键开启 |

每条 GitHub 源均内置 `fastly.jsdelivr.net` 与 `raw.githubusercontent.com` 备用镜像；聚合层屏蔽 `live.xmcdn.com`、`ottrrs.hl.chinamobile.com`、`kkk.888.3116598.xyz`、`121.199.48.54/live1/jsbv`、`8.138.7.223/tv/migu.php`、`stream1.freetv.fun`、`dassby.qqff.top` 与 `.mpd`/`rtsp://` 坏链。

> 画质真实性声明：频道列表与线路卡片不附带未经逐片证实的“4K”“蓝光”宣传词；仅在 `libmpv` 解出当前流实际宽高后于播放器内展示实测徽章。

---

## 3. 实时赛程与淘汰记录（2026-12-02）

- **ESPN 公开 Scoreboard API**（免 Key，实测 200 OK）：覆盖 `basketball/nba`、`soccer/eng.1`、`soccer/uefa.champions`、`soccer/esp.1`、`soccer/ita.1`、`soccer/ger.1`、`soccer/fra.1`、`soccer/chn.1`、`tennis/atp`、`tennis/wta`、`mma/ufc`、`racing/f1`、`hockey/nhl`、`football/nfl`、`baseball/mlb` 共 15 个联赛。
- **央视体育 CNTV 节目单**（实测 200 OK）：`cctv5`（24 档）、`cctv5plus`（18 档）、`cctvfyzq`（19 档）当日中文赛事直播时段。
- **本轮已淘汰候选**：`xjzhang318/TV`（抽样多路超时、RTSP 或喜马拉雅音频流）、`sm-monirulislam/Upcoming-and-Live-Sports-Data`（主体为 `cenc.mpd` DRM 加密流且明文流多为 403）。

---

## 4. 验收边界声明

- 以上核验基于命令行 HTTP/M3U8 探针、`ffprobe` 抽样解码、Dart 生产服务实网冒烟、静态分析与单元/Widget 测试；**不等同于 Windows / Android 手机 / Android TV / Apple 真机端长时连续播放、遥控器换台与自动切线手测通过**。各端真机实播须在目标构建后独立验收。
