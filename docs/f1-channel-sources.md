# Kazumi Plus F1 直播 / 回放独立频道源核验与架构说明（2026-12-02）

## 1. 架构与数据隔离

- **独立频道入口**：放映室顶部频道栏新增「F1」（`MediaKind.f1`），位于 `动漫 / 电视剧 / 电影 / 体育 / 直播 / F1`；内含「赛事直播」「赛事回放」「赛季赛历」三大视图，支持全站 F1 搜索（`/f1/search`）与独立源管理（`/f1/sources`）。
- **完全隔离存储**：F1 订阅列表、线路缓存、收藏、固定线路、回放缓存、赛历缓存与回放断点续播记录独立保存在本机 Hive 盒：
  - `plus_f1_sources_v1`
  - `plus_f1_state_v1`
  - **不写入**点播四表（`plus_source_*`）、通用直播两表（`plus_live_*`）、规则文件（`plugins.json`）与动漫 WebDAV 同步目录（`/kazumiPlusSync`）。
- **预置增量安装**：`F1Repository` 通过 `f1_seeded_preset_ids_v1` 增量记录已提供过的预置订阅编号；用户禁用或删除任意预置源后，应用升级不会强制恢复。
- **双模式统一播放器**：
  - **F1 直播（`F1LivePlaybackSession` + `F1LivePlayerPage`）**：复用 `MediaKind.live` 低延迟 `libmpv` 参数与防卡顿架构——**播前并发测速竞速**（`LiveStreamProber.raceCandidates`，并发采样最多 6 个不同主机线路，总预算 2.4 秒，命中 `>= 550 KB/s` 且首包 `<= 1200ms` 提前胜出，低速 `< 180 KB/s` 与死链自动降权冷却 10 分钟）+ **7 秒起播看门狗** + **播中卡顿检测自动换线**（`LiveStallDetector`，连续缓冲 6 秒或 30 秒内出现 3 次 `>= 500ms` 卡顿自动顺延切往最快备用线并弹出可撤销横幅）。
  - **F1 回放（`F1ReplayPlaybackSession` + `F1ReplayPlayerPage`）**：复用统一 VOD 播放器能力（进度拖动、0.5x–2.0x 倍速、断点续播、PiP、桌面快捷键、Android TV 遥控器），启用 `HlsProxyService` 本地分片预取缓冲与多 CDN 保进度自动容灾切换；按能力隐藏 Bangumi 评论、一起看、弹幕与动漫离线下载。

---

## 2. F1 直播预置源与 2026-12-02 实测核验

### 2.1 预置高可用自动更新源池（含国内 jsDelivr 双镜像）

| 稳定 ID | 名称 | 更新频率（GitHub Commits 实查） | 主 URL | 角色 |
| --- | --- | --- | --- | --- |
| `kazumi-plus.f1.bestfan` | F1 极速主源 · 央视体育 (best-fan) | 每日 Jenkins 自动构建 | `https://cdn.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8` | CCTV-5+ / CCTV-5 高速 1080p 主力 |
| `kazumi-plus.f1.vbskycn` | F1 极速备源 · 央视 50fps (vbskycn) | 每 6 小时自动检测更新 | `https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u` | CCTV-5+ 1080p50 极速备份 |
| `kazumi-plus.f1.ccsh` | F1 全程转播 · 五星/广东/劲爆/纬来 (CCSH) | 每日多次自动更新 | `https://cdn.jsdelivr.net/gh/CCSH/IPTV@main/live.m3u` | 五星体育、广东体育、劲爆体育、纬来体育主力 |
| `kazumi-plus.f1.herberthe` | F1 备用源 · 五星体育补充 (HerbertHe) | gh-pages 自动发布 | `https://m3u.ibert.me/cn_c.m3u` | 五星体育独立备份线路 |
| `kazumi-plus.f1.iptv-org-sports` | F1 国际原声动态池 (iptv-org) | 每日社区维护 | `https://iptv-org.github.io/iptv/categories/sports.m3u` | 动态聚合 Sky Sports F1 / DAZN F1 等国际信号 |

同时支持用户在「F1 源管理」中添加自定义 M3U / TXT 订阅或单条直连 `.m3u8` 链接（自定义订阅内所有频道无损保留展示）。

### 2.2 2026-12-02 真实拉流 `ffprobe` 与吞吐量抽样结果

所有探测均在本机网络下直连执行，保持标准 TLS 校验，不绕过任何鉴权或反爬；吞吐量基于实际 HLS 媒体分片纯下载耗时测算（不含握手）：

| F1 转播频道 | 实测可用 IPv4 线路数 | 最高实测吞吐量 / 首包延迟 | `ffprobe` 实测视频轨与音轨 | 来源池 |
| --- | ---: | --- | --- | --- |
| **CCTV-5+ 体育赛事** | 11 | **6,797 KB/s** (35ms) · **3,830 KB/s** (72ms) | H.264 **1920×1080 @ 50fps** / 25fps + AAC | `best-fan`、`vbskycn`、`CCSH` |
| **广东体育（粤语 F1）** | 14 | **17,287 KB/s** (353ms) · **1,722 KB/s** (89ms) | H.264 **1920×1080 @ 50fps** / 1280×720 + 音轨 | `CCSH`、`Guovin`、`suxuang` |
| **五星体育（国语 F1 全程）** | 4 | **508 KB/s** · **456 KB/s** · **449 KB/s** | H.264 **1920×1080 @ 25fps** / 1280×720 + AAC | `CCSH`、`HerbertHe` |
| **CCTV-5 体育** | 7 | **524 KB/s** · **491 KB/s** (449ms) | H.264 **1920×1080 @ 25fps** / 1280×720 + AAC | `best-fan`、`CCSH` |
| **劲爆体育** | 2 | **879 KB/s** (99ms) · **500 KB/s** (95ms) | H.264 **1920×1080 @ 50fps** + 双音轨 | `CCSH` |
| **纬来体育** | 7 | **423 KB/s** · **387 KB/s** | H.264 **1920×1080 @ 29fps** / 1280×720 + AAC | `CCSH` |

> 画质真实性声明：遵循项目纪律，频道卡片与线路列表**不附带未逐帧证实的“4K”“蓝光”宣传词**；播放器内仅在 `libmpv` 实际解出当前流 `videoParams` 宽高后才展示实测画质徽章。

---

## 3. F1 赛事回放双引擎与赛历接口核验（2026-12-02）

### 3.1 主引擎：央视体育官方 F1 全场回放（`sports.cctv.com` + `vdn.apps.cntv.cn`）

- **检索接口**：`https://search.cctv.com/ifsearch.php`（严格过滤 `channel == '体育'` 或 `sports.cctv.com` 且标题命中 F1 / 一级方程式 / 大奖赛，自动剔除《天下财经》《朝闻天下》等无关节目）。
- **覆盖规模**：实测 2026 赛季已覆盖澳大利亚、中国、日本、迈阿密、加拿大、摩纳哥、西班牙、奥地利、匈牙利、荷兰、意大利、马德里、新加坡、美国、墨西哥、巴西、拉斯维加斯、卡塔尔等正赛全场（90–120 分钟），以及 2025 / 2024 赛季正赛、排位赛、冲刺赛与官方集锦（`>1h` 累计 230 条，`30–60m` 累计 855 条）。
- **选流与花屏治理（禁用专有加密流，仅走公开未加密流）**：
  - `getHttpVideoInfo.do` 返回的 `manifest.hls_h5e_url`（`/asp/h5e/hls/`）与 `manifest.hls_enc_url`（`/asp/enc/hls/`）虽保留明文 MPEG-TS 头与 SPS/PPS，但实际对 H.264 视频切片负载使用了央视私有加密（无标准 `#EXT-X-KEY`），标准 `ffmpeg` / `libmpv` 解码会报大量宏块错误导致画面持续花屏。遵循合规红线，应用**明确禁止接入或解密 `h5e` / `enc` 路径**。
  - 改为仅读取公开未加密主接口 `info.hls_url`（`/asp/hls/main/.../main.m3u8`），并并发探测升级同视频的公开未加密 `/asp/hls/850/.../850.m3u8` 双 CDN（`newcntv.qcloudcdn.com` 与 `hls.cntv.lxdns.com`），若 `850` 不可用则自动降级回主清单未加密档位 `/asp/hls/450/.../450.m3u8`。（注意：未加密路径 `/asp/hls/1200` 与 `2000` 会被服务端静默回落为 `480×270`，故不用于升级。）
- **实测样本**：
  - `2026 卡塔尔大奖赛 正赛`（`5454.6s`）：未加密 `/asp/hls/850/.../850.m3u8` 在 `newcntv.qcloudcdn.com` 与 `hls.cntv.lxdns.com` 双 CDN 下经 `ffprobe` 与 `ffmpeg` 解码首/中/尾分片均实测为 **H.264 640×360 @ 25fps + AAC**，**0 解码错误**；`/asp/hls/450` 实测为 **H.264 480×270 @ 25fps + AAC**，**0 解码错误**。

### 3.2 补充引擎：哔哩哔哩 F1 回放与集锦（`api.bilibili.com`）

- **作用**：现同步承担 **720P 未加密高清正赛全场**、排位赛（含广东体育粤语 / 五星体育解说）、冲刺赛与全场集锦供给，用户可在「F1 源管理」随时启停。
- **实测样本**：`BV1XT1gz7EnF`（`F1 2026 R22 卡塔尔大奖赛 排位赛(广东体育)`，`4592s`）与 `BV1Wx1kzsET7`（`F1 2026 R22 卡塔尔大奖赛 正赛`）、`BV1v7yyzyEKh`（`拉斯维加斯站 主賽事`）等，匿名 `html5&high_quality=1` 公开接口返回直连 MP4，经 `ffprobe` 与 `ffmpeg` 解码实测为 **H.264 1280×720 + AAC**，**0 解码错误**。
- **过滤机制**：支持简/繁体关键词识别（`正赛/正賽/主賽事/排位賽/衝刺`），自动剔除手游（Monoposto）、模拟器/游戏实况、播客与 F2/F3/MotoGP/女子学院等非 F1 真实赛事干扰视频。

### 3.3 赛季赛历接口（Jolpica Ergast F1 API）

- **接口**：`https://api.jolpi.ca/ergast/f1/2026.json` 与 `2025.json`，2026-12-02 实测均返回 `200 OK`，完整覆盖 2026 赛季 23 站及练习赛/冲刺赛/排位赛/正赛 UTC 时间，本地缓存并自动转换为本机时间与中文分站名。

### 3.4 本轮已淘汰候选记录

- `overtakefans.com`：2026-12-02 实测播放页明确提示 `Replay servers are down`，未接入。
- `watchf1full.com` / `f1full.com`：嵌入页指向付费短链跳转站（`lkss.site` -> 俄区 `ok.ru`），存在广告劫持与海外高延迟风险，未接入。
- `fullraces.com` / `racereplay.net` / `98zhibo.com`：直连失败或超时，未接入。
- `vdn.live.cntv.cn` 央视官方网页直播流：返回 `drm=1`，遵守合规红线不做绕过，CCTV-5 / CCTV-5+ 直播改用公开可直连的高速 IPTV 源池。
- `iptv-org` 中的静态 `Sky Sports F1`（`cdn.stmify.com`）与 `DAZN F1`（`45.134.141.161`）：本次抽样返回 HTTP 403，未硬编码失效直链，保留 `iptv-org` 动态订阅池与用户自定义链接入口。
- 现有 MacCMS 影视采集站（红牛/金鹰/最大/暴风等）：`体育赛事` 分类仅存 2024 年零星条目（如比利时站），2025/2026 F1 缺失，未作为主回放源。

---

## 4. 2026-12-02 实网解码复核与验收边界声明

- **实网服务与音画解码核验**：使用应用真实类 `F1LiveService`、`LiveStreamProber`、`F1ReplayService`、`F1ScheduleService` 结合 `ffprobe` / `ffmpeg` 对外网源池全链路实测：
  - 直播聚合出 8 个 F1 转播频道（五星体育 11 线、CCTV-5+ 22 线、CCTV-5 27 线、广东体育 19 线、劲爆体育 7 线、纬来体育 10 线、Sky Sports F1 3 线、DAZN F1 2 线），并过滤喜马拉雅纯音频流与已知失效代理；
  - `LiveStreamProber` 并发竞速胜出实测：`CCTV-5+` **2,579 KB/s (44ms)**、`广东体育` **1,831 KB/s (79ms)**、`五星体育` **703 KB/s**；
  - 回放选流与无花屏核验：明确禁用央视专有加密路径（`/asp/h5e/hls/`、`/asp/enc/hls/`）；央视源仅走公开未加密 `hls_url`，实测 `2026 卡塔尔大奖赛 正赛` 等多场回放自动升级为公开未加密 `/asp/hls/850/.../850.m3u8` 双 CDN（`newcntv.qcloudcdn.com` 与 `hls.cntv.lxdns.com` 均 **640×360 @ 25fps**、`ffmpeg` 解码 **0 错误**）并以 `450.m3u8`（**480×270**、**0 错误**）兜底；B 站补充引擎实测 720P 正赛/排位/冲刺/集锦（**1280×720**）**0 解码错误**；
  - 2026 赛季赛历拉取 23 站并准确识别下一场收官战「阿布扎比大奖赛」。
- **验收边界**：以上结论基于命令行 `ffprobe` / `ffmpeg` 解码检查、HTTP 分片测速、Dart 实网服务解析验证、静态分析与单元/Widget 测试；**不等同于 Windows / Android 手机 / Android TV / Apple 真机端图形界面长时连续播放、拖动快进、遥控器换台与系统级 PiP 手测通过**，各端真机实播须在目标构建后独立验收。
