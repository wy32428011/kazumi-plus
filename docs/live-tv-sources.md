# Kazumi Plus 国内电视直播源核验与架构说明（2026-12-01）

## 1. 架构与存储隔离

- **频道归属**：放映室顶部频道栏新增「直播」（`MediaKind.live`），涵盖央视频道、卫视频道、地方频道、纪录与科教、影视与轮播等国内电视频道。
- **独立存储**：所有直播订阅配置、清单缓存、频道收藏、最近观看、优选固定线路与按日 EPG 缓存均保存在独立本机 Hive 盒中：
  - `plus_live_sources_v1`
  - `plus_live_state_v1`
  - **不写入**点播四表（`plus_source_*`）、规则文件（`plugins.json`）与动漫 WebDAV 目录（`/kazumiPlusSync`）。
- **预置增量安装**：`LiveRepository` 仅在首次见到预置 ID 时安装，完整尊重用户对预置源的禁用或删除决定，应用升级不强制恢复。
- **统一播放器直播模式**：`LivePlaybackSession` 复用 `PlayerControlsController` / `PlayerItem` / `VideoPageLayout` / `TvPlaybackControls`，在 `isLive == true` 时跳过本地 VOD `HlsProxyService` 直连 `libmpv`，并按能力隐藏进度条、倍速、快进、跳过片头尾、弹幕、一起看、下载等点播专属入口。
- **低延迟与防卡顿容灾**（`LiveStreamProber` + `LiveStallDetector`）：
  - **播放器低延迟参数**：直播收紧 `demuxer-max-bytes` 至 32 MiB、`demuxer-readahead-secs` / `cache-secs` 至 12 秒、`stream-buffer-size` 至 128 KiB、`network-timeout` 至 8 秒、`cache-pause-initial=no`、`cache-pause-wait=1.0`，HLS 携带 `live_start_index=-2` 与修正的 `reconnect_on_http_error=[429,5xx]`。
  - **播前并发测速竞速**：多线路未预验证时，并发采样最多 6 个不同主机的候选流前段字节（总预算 2.4 秒，命中 `>= 550 KB/s` 且首包 `<= 1200ms` 提前胜出），低速（`< 180 KB/s`）与坏线自动降权冷却。
  - **播中卡顿换线**：起播 3 秒宽限期后，存在备用线路且处于非暂停状态时，连续缓冲满 6 秒或 30 秒内出现 3 次 `>= 500ms` 卡顿即自动顺延切换最快备用线路。

---

## 2. 预置直播订阅清单与多镜像策略

| 稳定 ID | 显示名称 | 默认状态 | 主 URL（jsDelivr 国内镜像） | 备用镜像 |
| --- | --- | --- | --- | --- |
| `kazumi-plus.live.vbskycn` | 国内直播 · 极速源 (vbskycn) | **启用**（优先级 1） | `https://cdn.jsdelivr.net/gh/vbskycn/iptv@master/tv/iptv4.m3u` | `fastly.jsdelivr.net` / `raw.githubusercontent.com` |
| `kazumi-plus.live.bestfan` | 国内直播 · 央视卫视全量源 (best-fan) | **启用**（优先级 2） | `https://cdn.jsdelivr.net/gh/best-fan/iptv-sources@main/cn_all.m3u8` | `fastly.jsdelivr.net` / `raw.githubusercontent.com` |
| `kazumi-plus.live.fanmingming-v6` | 国内直播 · IPv6 专享源 (fanmingming) | **关闭**（标注需 IPv6） | `https://cdn.jsdelivr.net/gh/fanmingming/live@main/tv/m3u/ipv6.m3u` | `raw.githubusercontent.com` |

缺省台标回退使用开源项目 `fanmingming/live` 的 jsDelivr PNG 资源（如 `CCTV1.png`、`湖南卫视.png`），已在 2026-12-01 验证 `200 OK`；无图频道以暗房文字徽章兜底。

---

## 3. 2026-12-01 真实流抽样核验记录

### 3.1 候选公开仓库筛选对比

所有探测均在本地网络环境下直接请求，保持标准 TLS 校验，不绕过任何鉴权或反爬；流媒体可用性以 `ffprobe` 实测解出视频轨与音频轨为准。

| 候选来源 | 最近推送（GitHub API） | 规模 / 特征 | 首轮 9 台抽样 | 结论 |
| --- | --- | --- | --- | --- |
| `best-fan/iptv-sources` (`cn_all.m3u8`) | 2026-11-29 | 368 条（37 央视 / 34 卫视，纯 IPv4） | **8 / 9 可播** | 默认启用 |
| `vbskycn/iptv` (`tv/iptv4.m3u`) | 2026-12-01 | 326 条（178 地方台 / 17 卫视 / 部分央视，纯 IPv4） | **4 / 4 命中秒开** | 默认启用 |
| `fanmingming/live` (`tv/m3u/ipv6.m3u`) | 2026-12-01 | 82 条（55 条 IPv6 地址） | 当前无公网 IPv6 下 0/9 | 预置默认关闭 |
| `suxuang/myIPTV` (`ipv4.m3u`) | 2026-11-24 | 1,226 条（含高校内网与港澳台） | 3 / 9 可播 | 不预置 |
| `peterHchina/iptv` (`CNTV-V4.m3u`) | 2026-12-01 | 272 条 | 4 / 4（与 `vbskycn` 流高度重合） | 去重不重复预置 |
| `Guovin/iptv-api` (`gd` 分支 `ipv4/result.m3u`) | 2026-10-14 | 473 条（大量海外代理 IP） | 1 / 9 可播（8 路超时） | 淘汰 |
| `iptv-org/iptv` (`countries/cn.m3u`) | 2026-12-01 | 158 条（无省级卫视） | 1 / 3 可播 | 淘汰 |
| `YueChan/Live` | 2026-11-20 | 96 条（全为 `rtp://239.3.1.x` 组播） | 0 / 9 | 淘汰 |
| `Kimentanm/aptv` / `hujingguang/ChinaIPTV` / `jiandantv/IPTV2026` | 活跃 | 代理 403/404 或移动内网不可达 | 0 / 9 | 淘汰 |

### 3.2 合并池 22 个热门频道 `ffprobe` 实测

采用「优先 `vbskycn`，失败自动顺延 `best-fan` 多线路」后，22 个抽样台 **22 / 22 可播**：
- 央视 10 台（CCTV-1/2/3/4/5/5+/6/8/13/14）：全部实测为 H.264 1920×1080（音频 AAC / MP2）。
- 卫视 12 台（湖南、浙江、江苏、东方、北京、广东、深圳、山东、安徽、湖北、四川、河南）：湖南实测 HEVC 3840×2160，浙江/江苏/东方/北京/深圳/安徽/湖北/河南实测 H.264 1920×1080，广东/山东实测 H.264 1280×720，四川实测 MPEG-2 720×576。

> 遵循项目画质真实性纪律：以上实测仅代表 2026-12-01 抽样时刻节点结果，频道列表与线路名**不附带未证实的“4K”“蓝光”宣传标签**；播放器内仅在 `libmpv` 解出当前流实际宽高后展示实测画质徽章。

### 3.3 公开 EPG 节目单实测

| 角色 | 地址 | 实测响应 | 覆盖日期样本 |
| --- | --- | --- | --- |
| 主用 | `https://epg.112114.xyz/pp.xml` | 200 OK (2.91 MB) | `20261201` 中文节目单 |
| 备用 1 | `https://peterhchina.github.io/iptv/EPG.xml` | 200 OK (2.91 MB) | `20261201` 中文节目单 |
| 备用 2 | `http://epg.51zmt.top:8000/e.xml` | 200 OK (1.08 MB) | `20261201` 中文节目单 |

---

## 4. 验收边界声明

- 上述流媒体核验基于命令行 `ffprobe` 首段拉流；**脚本实测通过不等同于 Windows / Android 手机 / Android TV / Apple 真机端长时连续播放、遥控器换台与系统级 PiP 手测通过**。各端真机音画实播与遥控器交互须在对应目标构建后独立验收。
