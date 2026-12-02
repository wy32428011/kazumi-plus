# Kazumi Plus 红果短剧实时榜单与全集源核验架构说明（2026-12-02）

## 1. 架构、合规路线与存储隔离

- **独立频道入口**：放映室顶部频道栏新增「红果短剧」（`MediaKind.shortDrama`），提供「红果热榜（实时更新）」「最新全集（按题材实时更新）」「追剧与历史」三大视图，支持全源并发搜索（`/short-drama/search`）、剧目详情与选集（`/short-drama/detail`）及源管理（`/short-drama/sources`）。
- **合规双引擎架构（纯 Dart，零原生逆向库）**：
  - 2026-12-02 实网排查确认：红果网页播放页（`hongguoduanju.com/player/...`）已启用 `protectedPlayback: true`、`videoList: {}`、VolcEngine `drm_kek` / `veplayer` 保护且 `vid_list` 仅保留前 5 集；红果 App 目录/搜索接口（`directory/all_items/v`、`search/tab/v`）无客户端签名时返回空体，取流接口依赖逆向 `X-Argus`/`X-Ladon`/`Medusa v5` 签名与 CENC 内容密钥解密。遵循项目「严禁绕过鉴权/加密保护」合规红线与全端轻量化原则，本频道采用**红果官方无签名实时榜单目录 + 全网公开无加密短剧全集回源引擎**。
  - 极少数刚上线数小时、公开短剧库尚未同步的红果独播新剧（如当日榜首《初见玫瑰》《锦绣家风：岁月温情》），详情页诚实展示「公开全集源同步中」并提供**外部浏览器打开红果官网（`https://hongguoduanju.com/player/<series_id>`）**合规外链兜底，不伪造流也不绕过保护。
- **完全隔离存储**：来源配置、榜单缓存、追剧收藏、断点续播与优选来源独立保存在本机 Hive 盒：
  - `plus_short_drama_sources_v1`
  - `plus_short_drama_state_v1`
  - **不写入**点播四表（`plus_source_*`）、通用直播/赛事直播/F1 表、规则文件（`plugins.json`）或动漫 WebDAV 同步目录（`/kazumiPlusSync`）。
- **统一播放器增强**：`ShortDramaPlaybackSession` 复用 `HlsProxyService` 本地分片预取缓冲与 `LiveStallDetector` 保进度热切源，已修复 `videoParams` 广播流首帧漏收竞态（挂载监听后同步回读 `player.state.videoParams` / `width` / `height`）、分段初始化与出画看门狗超时（22s/18s）及浏览器 `User-Agent` 透传；新增**播完自动连播下一集**与**手机竖屏友好视窗比例**（不强制锁定横屏），同时按能力隐藏 Bangumi 评论、一起看、弹幕与动漫离线下载。

---

## 2. 红果官方实时榜单与公开短剧源核验（2026-12-02）

### 2.1 红果官方公开榜单接口（无签名、免登录）

- **接口**：`https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/bookmall/cell/change/v`
- **实测 5 大榜单**（2026-12-02 全部返回 `code: 0` 且 `has_more: true`）：`hot_play`（热播榜）、`new_rank`（新剧榜）、`hot_search`（热搜榜）、`comic_series_hot_play`（漫剧热播）、`comic_series_new_rank`（漫剧新剧）。

### 2.2 公开无加密短剧全集回源池（按全链路端口分级）

所有预置源均配置分类白名单，**严格剔除「擦边短剧」分类编号（红牛 `50`、金鹰 `47`）**，并补齐魔都 `42`、红牛 `51`、金鹰 `48`、爱奇艺采集 `43` 的 `AI漫剧` 合法分类；`isStandardPort` 按 **API + M3U8 + TS 分片全链路端口** 诚实标记，优先排布全链路 443 源：

| 稳定 ID | 名称 | 接口地址 | 全链路端口/优先级 | 合法分类白名单 | `ffprobe` 实测视频/音轨 |
| --- | --- | --- | --- | --- | --- |
| `kazumi-plus.short-drama.modu` | 魔都短剧 | `https://www.mdzyapi.com/api.php/provide/vod/` | **全链路 443** (1) | `38` 短剧 + `42` AI漫剧 | 《闪婚老公大十岁》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.zy360` | 360 短剧（分钟更新） | `https://360zy.com/api.php/provide/vod/` | **全链路 443** (2) | `46–53`（28,400 部） | 《逢君时花正开》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.ruyi` | 如意短剧（分集） | `https://cj.rycjapi.com/api.php/provide/vod/from/rym3u8/` | **全链路 443** (3) | `46` 短剧（15,670 部，分集） | 《重生天灾末世…》63 集 **H.264 1280×720 + AAC** |
| `kazumi-plus.short-drama.hongniu` | 红牛短剧 | `https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8/` | 分片 `:65` 备选 (4) | `43–49` + `51` AI漫剧（排除 `50` 擦边） | 《闪婚老公大十岁》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.jinying` | 金鹰短剧 | `https://jyzyapi.com/provide/vod/from/jinyingm3u8/` | 分片 `:18443` 备选 (5) | `40–46` + `48` AI漫剧（排除 `47` 擦边） | 《闪婚老公大十岁》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.iqiyi` | 爱奇艺采集短剧（备选） | `https://iqiyizyapi.com/api.php/provide/vod/` | `:65` 备选 (6) | `38` 短剧 + `43` AI漫剧 | 更新至当日 12:23，排在全链路 443 源之后兜底 |

- **本轮已淘汰候选**：`cenguigui` 第三方红果接口（SSL 连接失败与超时）、`baofeng` 暴风短剧（样本 HLS 返回 HTTP 404）、`liangzi` 量子短剧（样本 HLS 返回 HTTP 404）、`zuida` 最大资源（忽略 `wd` 搜索参数）、`feifan`/`dytt`/`suoni`/`niuniu`/`uku`（HLS 返回 HTTP 403/502）、`wujin`/`maotai`/`maoyan`/`kuaikan`（SSL 连接失败）。

---

## 3. 验收边界声明

- 以上核验基于命令行接口探测、`ffprobe` 样本解码、Dart 生产服务实网冒烟、静态分析与单元/Widget 测试；**不等同于手机竖屏播放手势、自动连播下一集、断点续播与 TV 遥控器操作真机通过**。各端真机实播须在目标构建后独立验收。
