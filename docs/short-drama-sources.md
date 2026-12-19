# Kazumi Plus 红果短剧实时榜单、统一规则导入与 XPath 网页嗅探架构说明（2026-12-02）

## 1. 架构、合规路线与存储隔离

- **独立频道入口**：放映室顶部频道栏提供「红果短剧」（`MediaKind.shortDrama`），包含「红果热榜（实时更新）」「最新全集（按题材实时更新）」「追剧与历史」三大视图，支持全源并发搜索（`/short-drama/search`）、剧目详情与选集（`/short-drama/detail`）及短剧规则管理（`/short-drama/sources`）。
- **合规双引擎架构（纯 Dart，零原生逆向库）**：
  - 2026-12-02 实网排查确认：红果网页播放页（`hongguoduanju.com/player/...`）已启用 `protectedPlayback: true`、`videoList: {}`、VolcEngine `drm_kek` / `veplayer` 保护且 `vid_list` 仅保留前 5 集；红果 App 目录/搜索接口（`directory/all_items/v`、`search/tab/v`）无客户端签名时返回空体，取流接口依赖逆向 `X-Argus`/`X-Ladon`/`Medusa v5` 签名与 CENC 内容密钥解密。遵循项目「严禁绕过鉴权/加密保护」合规红线与全端轻量化原则，本频道采用**红果官方无签名实时榜单目录 + 统一 `Plugin` 短剧回源规则引擎**。
  - 极少数刚上线数小时、公开短剧源尚未同步的红果独播新剧，详情页诚实展示「公开全集源同步中」并提供**外部浏览器打开红果官网（`https://hongguoduanju.com/player/<series_id>`）**合规外链兜底，不伪造流也不绕过保护。
- **接入统一 `Plugin` 规则中心（方案 A）与边界隔离**：
  - `MediaKind.ruleSupportedValues` 扩展支持 `shortDrama`，规则系统可统一管理、编辑、测试、排序与通过 **URL / 剪贴板（JSON 或 `kazumi://` 链接）/ 本地 JSON 文件**导入短剧规则；规则支持 **API 直链** 与 **XPath + WebView 网页嗅探**两种模式，既可配置完整的 `catalog.channels.shortDrama` 驱动「最新全集」目录，也可像动漫规则一样仅配置 `search` + `chapter` 极简 XPath 规则按红果剧名回源播放。
  - **`MediaKind.vodValues` 保持 `[anime, tv, movie, sports]` 不变**：短剧规则不进入动漫/电视剧/电影/体育目录、离线下载或点播健康页；榜单缓存、追剧收藏、断点续播与单剧固定优先源继续完全隔离保存在本机 `plus_short_drama_sources_v1` 与 `plus_short_drama_state_v1`（不进入点播四表或动漫 WebDAV `/kazumiPlusSync`）。
  - 老版本在 `plus_short_drama_sources_v1` 中手动添加的自定义 MacCMS 源会在服务启动时平滑迁移进统一 `PluginsController`。
- **统一播放器增强（支持直链 + WebView 网页嗅探双通道）**：
  - `ShortDramaPlaybackSession` 复用 `WebViewVideoSourceService`、`HlsProxyService` 本地分片预取缓冲与 `LiveStallDetector` 保进度热切源。
  - 选集 URL 为 `.m3u8`/`.mp4` 等媒体直链时跳过 WebView 秒起播；为网页播放页（如 XPath 提取的 `/vodplay/xxx.html`）时自动拉起跨平台 `VideoWebviewController` 嗅探真实流地址（支持规则内 `useLegacyParser`、`adBlocker`、`userAgent`、`referer` 透传），嗅探超时或设备无 WebView 时按线路粒度自动容灾切换至下一可用线路，并在退出播放时释放 WebView 资源。
  - 保持播完自动连播下一集、手机竖屏友好视窗比例，以及隐藏 Bangumi 评论、一起看、弹幕与动漫离线下载。

---

## 2. 红果官方实时榜单与随包预置短剧规则（2026-12-02）

### 2.1 红果官方公开榜单接口（无签名、免登录）

- **接口**：`https://api5-normal-sinfonlinea.fqnovel.com/reading/bookapi/bookmall/cell/change/v`
- **实测 5 大榜单**（2026-12-02 全部返回 `code: 0` 且 `has_more: true`）：`hot_play`（热播榜）、`new_rank`（新剧榜）、`hot_search`（热搜榜）、`comic_series_hot_play`（漫剧热播）、`comic_series_new_rank`（漫剧新剧）。

### 2.2 随包预置短剧规则清单（`assets/plugins/*-short-drama.json`）

以下 **7 份**经实网与 `ffprobe` 核验的规则（6 份 API 直链 + 1 份纯 XPath + WebView 网页嗅探）随包打包，由 `PluginsController` 通过 `plus_seed_v1.json` 增量安装（保留用户的修改、停用与删除决定）。所有规则均配置分类白名单，**严格剔除「擦边短剧」分类编号（红牛 `50`、金鹰 `47`）**，`isStandardPort` 按 **API/网页 + M3U8 + TS 分片全链路端口** 诚实标记：

| 稳定 `ruleId` | 随包规则文件 | 名称 | 模式 / 端口 | 合法分类白名单 | `ffprobe` 实测视频/音轨 |
| --- | --- | --- | --- | --- | --- |
| `kazumi-plus.short-drama.modu` | `assets/plugins/modu-short-drama.json` | 魔都短剧 | API 直链 · **443** | `38` 短剧 + `42` AI漫剧 | 《闪婚老公大十岁》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.zy360` | `assets/plugins/zy360-short-drama.json` | 360 短剧（分钟更新） | API 直链 · **443** | `46–53`（28,400 部） | 《逢君时花正开》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.ruyi` | `assets/plugins/ruyi-short-drama.json` | 如意短剧（分集） | API 直链 · **443** | `46` 短剧（15,670 部，分集） | 《重生天灾末世…》63 集 **H.264 1280×720 + AAC** |
| `kazumi-plus.short-drama.dbku` | `assets/plugins/dbku-short-drama.json` | 独播库短剧 | **XPath + 网页嗅探 · 443** | `/vodtype/21.html` 短剧（9 页约 400+ 部） | 《黑境》第 1 集 **H.264 1280×546 + AAC 48 kHz**（无加密 HLS） |
| `kazumi-plus.short-drama.hongniu` | `assets/plugins/hongniu-short-drama.json` | 红牛短剧 | API 直链 · `:65` 备选 | `43–49` + `51` AI漫剧（排除 `50` 擦边） | 《闪婚老公大十岁》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.jinying` | `assets/plugins/jinying-short-drama.json` | 金鹰短剧 | API 直链 · `:18443` 备选 | `40–46` + `48` AI漫剧（排除 `47` 擦边） | 《闪婚老公大十岁》**H.264 1080×1920 + AAC** |
| `kazumi-plus.short-drama.iqiyi` | `assets/plugins/iqiyi-short-drama.json` | 爱奇艺采集短剧（备选） | API 直链 · `:65` 备选 | `38` 短剧 + `43` AI漫剧 | 更新至当日 12:23，排在全链路 443 源之后兜底 |

- **本轮已淘汰候选**：
  - API 源：`cenguigui`（SSL 失败/超时）、`baofeng`/`liangzi`（HLS 404）、`zuida`（忽略 `wd` 搜索参数）、`feifan`/`dytt`/`suoni`/`niuniu`/`uku`（HLS 403/502）、`wujin`/`maotai`/`maoyan`/`kuaikan`（SSL 失败）。
  - 公开网页 HTML 候选：`360zy`/`mdzyapi`/`hongniuzy2`/`jyzyapi`/`rycjapi`/`iqiyizyapi` 前台网页均返回 403/404/500/超时或安全验证；`www.duboku.info` 触发安全验证；`nnyy.in` 详情页选集为 `href="javascript:;"` 非独立 URL；`gz360.tv` 为 Nuxt 前端动态路由、`sunnafh.com` 为 Next.js 且接入极验；`tommy5.net` 返回 403、`syils.com` 连接失败、`zj-wuxing.cn` SSL 失败；`huanghuoduanju.top` 含低俗/App 下载引流、`tj-light.com` 为文字导读+下载推广页、`olevod.com` 为 Vue SPA + WASM 渲染、`4k-av.com` 搜索返回 403。

---

## 3. 自建 / 导入 XPath + 网页嗅探短剧规则模板

在「红果短剧 → 源管理 → 导入短剧规则 / 新建 XPath 嗅探规则」或全局「设置 → 规则管理 → 添加规则」中，可直接导入如下结构的极简 XPath 规则（**无需编写 `catalog` 即可参与红果热榜按剧名回源与聚合搜索**；如需同时展示在「最新全集」列表，可额外添加 `plusSchemaVersion: 1`、`ruleId` 与 `catalog.channels.shortDrama`）：

```json
{
  "api": "9",
  "type": "shortDrama",
  "name": "自定义XPath短剧源",
  "version": "1.0.0",
  "supportedMediaTypes": ["shortDrama"],
  "muliSources": true,
  "useWebview": true,
  "useNativePlayer": true,
  "usePost": false,
  "useLegacyParser": false,
  "adBlocker": true,
  "userAgent": "",
  "baseURL": "https://example.com",
  "referer": "https://example.com/",
  "searchMode": "xpath",
  "chapterMode": "xpath",
  "searchURL": "https://example.com/vodsearch/-------------.html?wd=@keyword",
  "searchList": "//div[contains(@class,'module-search-item')]",
  "searchName": ".//h3/a",
  "searchResult": ".//h3/a",
  "chapterRoads": "//div[contains(@class,'module-play-list')]",
  "chapterRoadName": ".//preceding-sibling::div[1]",
  "chapterResult": ".//a"
}
```

- `searchResult` 与 `chapterResult` 需选中包含 `href`（或 `src`）属性的节点（如 `<a>`），引擎会自动结合 `baseURL` 补全相对链接。
- 若选集链接指向网页播放页（非 `.m3u8`/`.mp4` 直链），播放器自动启用 WebView 嗅探；遇到嵌套 iframe 播放器时可在规则编辑器「高级选项」中开启「简易解析（`useLegacyParser`）」。

---

## 4. 参考 HGuoX 的体验与工程化优化（2026-12-19）

- **合规与许可边界**：参考 [feyakit/HGuoX](https://github.com/feyakit/HGuoX) 的产品交互思路与工程方法论，以纯 Dart/Flutter 独立实现，**不引入其 `PolyForm Noncommercial 1.0.0` 代码，不接入 `huangguoai.com` 或其镜像站源，不新增任何无后端接口的假控件**（如评论、账号、发帖或会员卡）。
- **本轮已落地优化**：
  1. **独立健康避让与智能选线**：`ShortDramaRepository` 新增按 `sourceId` 的连续失败计数（连续失败 2 次进入 5 分钟短窗口避让，偶发单次抖动不直接拉黑固定源）与最新实测延迟记忆；`ShortDramaSourceService.sortResolvedLines` 自动降权冷却线路，并在双方均有真实测速且差距 ≥ 120ms 时按延迟优选（绝不编造未测数值）；支持域名族折叠（`shortDramaDomainFamily`）。
  2. **下一集 HLS 静默预热（`ShortDramaEpisodePreheater`）**：在片尾 12s 内（对齐 `HlsProxyService` 默认 15s 种子 TTL）、平稳在播、页面可见且非移动数据省流模式时提前拉取下一集 `.m3u8` 播放列表种子，换剧/换线即清账并取消在途请求，记账上限 24 条；切集透传当前倍速与预热种子。
  3. **片尾伪时长守卫、连播倒计时与结束态推荐卡**：`ShortDramaPlaybackSession` 拒绝将 `< 2s` 异常短流误判播完；多集剧播完提供 3s 可取消「即将连播」悬浮倒计时；全剧播完（含合全集）展示 `ShortDramaEndCard`（3 部同类推荐 + `ShortDramaEndPool` 游标轮换「换一批」+ 重新看第 1 集 + 返回继续看 / 右上角 × 关闭）；错误页新增一键「复制诊断」（已脱敏，不含完整直链与参数）。
  4. **大厅、详情与搜索体验升级**：大厅新增「继续追剧」横向迷你续播条（带真实进度条）、红果热榜 TOP 3 金银铜领奖台、数据新鲜度（回前台 / 5 分钟静默刷新，失败保留旧内容）、「最新全集」触底分页与「换一批」洗牌、长按海报快捷菜单、短剧标签屏蔽偏好（独立保存于 `plus_short_drama_state_v1`、可暂停/恢复）、清空历史二次确认与追剧多选批量移除；详情页新增封面主色氛围光晕（`ResizeImage` 48px 采样 + 24 条内存缓存）、自动定位上次观看集分段、真实延迟/冷却徽标与 3 分钟应用层 `resolveLines` 缓存（不向 URL 拼 `_t=` 参数）；搜索页接入红果真实热搜词（`HongguoBoard.hotSearch`）与本机搜索历史。
  5. **播放页细节**：选集面板分段自动跟随当前播放集；手机竖屏视窗比例放宽至最大 60% 高度（`0.62–16/9`）；底层增加柔和封面氛围背景（尊重禁用动画设置，不干预硬件视频层）。

---

## 5. 验收边界声明

- 本轮已完成：`flutter analyze --no-pub --no-fatal-infos --fatal-warnings` 零警告/零错误通过；`dbku-short-drama.json` 实网分类/目录/搜索/详情/选集解析与 `ffprobe` 首分片核验通过；单元与 Widget 回归测试（含 7 份预置短剧规则增量安装与点播隔离、独播库 XPath 规则解析、JSON/`kazumi://` 导入极简 XPath 规则、`ShortDramaPlaybackSession` 网页嗅探调用/失败容灾/资源释放、`ShortDramaSourcesPage` 统一规则视图，以及 2026-12-19 新增的连续失败避让、预热器守卫、推荐池轮换、伪时长守卫、脱敏诊断、标签屏蔽、搜索历史、大厅/详情/搜索/结束卡 Widget 测试）全部通过。
- **未替代真机验收**：以上测试未替代 Windows / Android 手机 / Android TV / macOS / iOS 真机环境下的真实 WebView 网页嗅探起播、下一集预热实测提速、竖屏播放手势、播完连播倒计时/结束卡与冷启动续播验收，须在目标构建后独立手测。
