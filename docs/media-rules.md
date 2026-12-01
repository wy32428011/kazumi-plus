# Kazumi Plus 影视资料规则

影视规则使用 `plusSchemaVersion: 1`，原有 `api`、搜索和选集配置继续兼容。完整配置见 `assets/plugins/baofeng.json`、`subo.json`、`modu.json`、`guangsu.json`。

## 身份与类型

- `ruleId`：来源稳定编号；改名、升级或换域名时保留。编辑器不允许修改已保存编号。
- `supportedMediaTypes`：支持的内容类型，可包括 `anime`、`tv`、`movie`、`sports`。
- `enabled`：是否启用。覆盖导入或升级保留用户禁用状态；删除的预置源不会在下次启动自动重装。
- `catalog.channels.<媒体类型>`：按频道配置资料能力（如 `catalog.channels.sports`）。

每个频道声明 `categoryIds` 白名单、`defaultCategoryId`，以及 `categories`、`discover`、`search`、`detail` 操作。未知分类不自动进入频道；站点评分和当前可用集数按来源实际返回展示。

## 操作配置

每个操作包含 `mode: api|xpath`、`request`、`listPath`、`fields`。请求复用现有 GET/POST、headers/query、JSON/form body 和 Cookie 机制，变量支持 `@keyword`、`@source`、`@categoryId`、`@page`、`@seasonId`、`@mediaType`、`@sort`。

资料条目字段要求 `title`、`source`、`categoryId`；分类要求 `id`、`name`。可选资料字段为 `id`、`poster`、`year`、`region`、`status`、`rating`、`description`、`aliases`、`genres`、`cast`。无站内编号时采用完整详情入口后备身份，保留查询参数；不要使用临时媒体 URL 或作品名称充当作品 ID。

API 字段可写 JSONPath 字符串；XPath 字段可写路径，或 `{ "path": "//a", "attribute": "href" }`。不声明属性时读取文本。API 保持现有受限 JSONPath 能力，不执行脚本。

分页从1开始，配置 `totalPagesPath` 或 `hasMorePath`；XPath 可使用 `nextPagePath`。三者只配置一种。单页来源不配置分页。过滤后空页仍遵循来源总页数；重复页面应通过界面诊断停止自动翻页。

分季资料可在详情中配置 `seasonsPath`；启用后 `seasonFields.id/name/source` 必填，`number` 可选。每季 `source` 必须返回独立章节入口（URL 或站内编号），作为现有章节请求的 `@source`；响应缺少入口时明确报错，绝不回退原作品列表。没有源端季结构时不推断第1季；每季独立详情的站点不按名称自动合并。

## 预置暴风规则

接口为 `https://bfzyapi.com/api.php/provide/vod/`。分类读取 `class`，资料读取 `list`，分页读取 `pagecount`。电影仅使用21–28，电视剧仅使用31–38；默认电影26、电视剧31。

详情用站内 `vod_id` 作为 `@source`；线路来自 `vod_play_from`，分集串来自 `vod_play_url`。沿用原分隔字符串选集机制。单项电影显示正片，电视剧仅识别明确集号；无法明确识别的标题不会从首个数字猜集号。

在规则编辑器的「资料」页配置类型和资料操作，并通过资料预览核验分类、分页、搜索、详情及播放列表。预览解析成功不代表媒体实际可播放；实际音画需要进入播放器核验。

## 新增预置来源（2026-10-12）

| 稳定编号 | 接口 | 电影白名单 / 默认 | 电视剧白名单 / 默认 |
| --- | --- | --- | --- |
| `kazumi-plus.subo` | `https://subocj.com/api.php/provide/vod/from/subm3u8/` | 6–13 / 10 | 14–18、20、21 / 14 |
| `kazumi-plus.modu` | `https://www.mdzyapi.com/api.php/provide/vod/` | 5、10–25 / 15 | 26–33 / 26 |
| `kazumi-plus.guangsu` | `https://api.guangsuapi.com/api.php/provide/vod/from/gsm3u8/` | 6–12、20、24 / 10 | 13–16、21–23 / 13 |

## 扩展预置来源及画质核验（2026-11-11 修订）

以下来源支持 `anime`、`tv`、`movie`。来源名称、目录顺序及清单中的分辨率声明均不构成全站画质保证；预置显示名不再附加“4K”“蓝光高码”等未经逐片证实的标签。已经安装的用户规则不会被强制覆盖。

本轮实际分片核验：豪华与新浪的《街头霸王2026》样本为 1920×1080，猫眼《无所不能》为 800×448；魔都样本的子清单连接失败。未验证到可用 4K 样本，不能宣称全站 4K、蓝光或无水印。详见 [画质与播放核验记录](playback-quality-2026-11-11.md)。

| 稳定编号 | 名称 | 接口 | 画质规格 | 动漫白名单 / 默认 | 电影白名单 / 默认 | 电视剧白名单 / 默认 |
| --- | --- | --- | --- | --- | --- | --- |
| `kazumi-plus.maoyan` | 猫眼影视 | `https://api.maoyanapi.top/api.php/provide/vod/from/mym3u8/` | 抽样 800×448 | 4、29、38–40 / 40 | 6–12、20–29、45、54 / 6 | 13–16、30–33 / 13 |
| `kazumi-plus.modu` | 魔都影视 | `https://www.mdzyapi.com/api.php/provide/vod/` | 清单声明 1080P，分片未证实 | 1–5 / 2 | 5、10–25 / 15 | 26–33 / 26 |
| `kazumi-plus.haohua` | 豪华影视 | `https://hhzyapi.com/api.php/provide/vod/from/hhm3u8/` | 抽样 1920×1080 | 17、23–26 / 25 | 9–16、23、34–37 / 9 | 3–7、20、28 / 20 |
| `kazumi-plus.xinlang` | 新浪影视 | `https://api.xinlangapi.com/xinlangapi.php/provide/vod/from/xlm3u8/` | 抽样 1920×1080 | 3、17、38–40 / 39 | 5–12、17、41–44 / 6 | 13–16、18、20、21 / 13 |
| `kazumi-plus.huya` | 虎牙影视 | `https://www.huyaapi.com/api.php/provide/vod/from/hym3u8/` | 本轮未核验 | 17、23–26 / 25 | 9–16、23 / 9 | 3–7、20、28 / 20 |
| `kazumi-plus.jinying` | 金鹰影视 | `https://jyzyapi.com/provide/vod/from/jinyingm3u8/` | 本轮未核验 | 17、23–26 / 25 | 9–16、23 / 9 | 3–7、20、28 / 20 |
| `kazumi-plus.ikun` | ikun影视 | `https://ikunzyapi.com/api.php/provide/vod/from/ikm3u8/` | 本轮未核验 | 4、22、35–37 / 37 | 6–22 / 6 | 23–30 / 23 |
| `kazumi-plus.guangsu` | 光速影视 | `https://api.guangsuapi.com/api.php/provide/vod/from/gsm3u8/` | 本轮未核验 | 4、20、41–43 / 42 | 6–12、20、24 / 10 | 13–16、21–23 / 13 |
| `kazumi-plus.subo` | 速播影视 | `https://subocj.com/api.php/provide/vod/from/subm3u8/` | 本轮未核验 | 3、13、24–26 / 25 | 6–13 / 10 | 14–18、20、21 / 14 |
| `kazumi-plus.baofeng` | 暴风影视 | `https://bfzyapi.com/api.php/provide/vod/` | 本轮未核验 | 39–44、50 / 41 | 21–28 / 26 | 31–38 / 31 |
| `kazumi-plus.hongniu` | 红牛影视 | `https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8/` | 抽样 1920×1080（剧）、1920×800（影）、1280×720（漫） | 20、36–38 / 37 | 5–11、19、20 / 5 | 12–18 / 12 |
| `kazumi-plus.iqiyi` | 爱奇艺影视 | `https://iqiyizyapi.com/api.php/provide/vod/` | 抽样 1920×1080（影/剧/漫） | 1–5 / 2 | 5、10–24 / 10 | 26–33 / 26 |
| `kazumi-plus.zy360` | 360影视 | `https://360zy.com/api.php/provide/vod/` | 抽样 1920×1080（影/剧/漫） | 29、38–40 / 40 | 6–12、20–27、29、45 / 6 | 13–16、30–33 / 13 |
| `kazumi-plus.4kav` | 4K-AV | `https://www.4k-av.com/movie/`（XPath） | 抽样 3840×1608 HEVC 10-bit HDR 60fps（部分老片为 1080P） | 未启用 | `/movie/` / `/movie/` | 未启用 |

新增规则沿用 `class/list/pagecount`、`vod_id` 及 `vod_play_from/vod_play_url` 分隔字符串。速播和光速指定源站的 M3U8 线路接口，魔都实测返回 `modum3u8`；不引入额外解析服务器。电影分类按源站实际返回包含动画电影、纪录片等电影内容；综艺、体育及其他未列出的分类不会混入频道。

`PluginsController` 的内置清单明确关联稳定编号与资源路径，所有 JSON 由 `assets/plugins/` 打包。`plugins/v2/plus_seed_v1.json` 的 `ruleIds` 累计记录已经提供过的来源：升级仅安装尚未处理的编号，已有同编号规则保持用户版本及启停状态；已处理但被用户删除的来源不会重装。同名自定义规则只使新预置显示名追加 Plus 后缀。记录损坏时明确报错并停止预置安装，不把损坏记录当作首次启动。

真实来源核验脚本为 `scripts/inspect_media_sources.dart`，复用 `CatalogRuleStrategy` 和 `ApiRuleStrategy`。核实证据及排除来源见 [来源扩充记录](media-sources-2026-10-12.md)。

## 体育纪录片精选

体育使用独立频道 `sports`，共用来源详情页与统一播放器。放映室提供「全部」「F1 赛车」「篮球 / NBA」「足球」「网球」「综合体育」六个入口。《奥本山宫殿斗殴》讲述 NBA 联盟事件，《救赎之队》讲述多位 NBA 球员代表美国男篮参加北京奥运会的经历。

| 随包规则 / 公开 API | 源站分类白名单 / 默认 | 稳定作品编号 | 已核实的播放项 | 首段及片中视频轨 |
| --- | --- | --- | --- | --- |
| [魔都体育纪录片](../assets/plugins/modu-sports.json) · `kazumi-plus.modu-sports` · [API](https://www.mdzyapi.com/api.php/provide/vod/) | 24 记录片 / 24 | `52104` | 《一级方程式：疾速争胜》第七季，第 1 集（目录 10 集） | 1920×1080，H.264 |
| 同上 | 同上 | `32946` | 《救赎之队：2008美国男篮奥运梦》正片 | 1920×1080，H.264 |
| [360 体育纪录片](../assets/plugins/zy360-sports.json) · `kazumi-plus.zy360-sports` · [API](https://360zy.com/api.php/provide/vod/) | 27 纪录片、37 欧美综艺 / 27 | `88303` | 《体坛秘史：奥本山宫殿斗殴》正片，讲述步行者与活塞的 NBA 事件 | 1920×1080，H.264 |
| 同上 | 同上 | `92177` | 《一级方程式：疾速争胜》第八季，第 1 集（目录 8 集；源站归在 37） | 1920×1080，H.264 |

2026-11-30 按作品编号回查了源站分类、目录、详情和选集。四项均读到 HLS 主清单、子清单和首分片。360 两项使用的 AES-128 密钥长度均为 16 字节。`ffprobe` 在片头和片中样本均读到 1920×1080 的 H.264 视频轨和 AAC 音轨，`ffmpeg` 从四个片中样本各解出一帧。Windows 的 `media_kit` / `libmpv` 通过本地 HLS 回放了这四个片中样本，逐项读到相同轨道并观察到播放时钟推进。F1 抽样限于每季第 1 集。真机连续音画、拖动与冷启动续播仍待验收。

官方候选中，Red Bull TV 提供了车队纪录片的官方观看页，目前只确认网页观看。雷霆队发布了《BASELINE》的首映公告。两者均未取得可在通用播放器内核验的公开正片入口。[Red Bull TV《Open the Doors》](https://www.redbull.tv/zh_CN/page/rrn%3Acontent%3Afilms%3A237aa8b0-7619-40fd-839b-076effb3e607/scuderia-alphatauri-documentary) · [雷霆队《BASELINE》首映公告](https://www.nba.com/thunder/news/release-baseline-260519)

`catalog.channels.sports.curatedWorks` 是可选的单页 API 精选表。键为稳定的源站作品编号，要求 `fields.id` 与 `fields.source` 相同，值为可搜索的主题词数组。目录和搜索将以逗号分隔的精选编号传给 `@source`，详情传单个编号。分类和作品编号均命中才收录，客户端再按片名、别名和主题词筛选。普通规则沿用来源分类和分页。体育跨源聚合需有一致的外部作品编号，显式季号不同或两边标注的完结总集数相差超过 20% 时分开，不凭同名同年合并。各体育目录首次增量安装时沿用同站原规则的删除、停用与换站选择，之后可分别管理。体育放映室会读取所有已启用且健康的精选来源，默认最多三个来源同时请求。

### 2026-12-01 新增 F1 与 NBA 纪录片

新增爱奇艺影视和红牛影视两份体育精选，共 2 部 F1 纪录片、4 部 NBA 纪录片。这六部与上表四项均为不同作品。《舒马赫》是 2021 年的人物传记，《舒马赫1994：传奇诞生》聚焦 1994 赛季。

| 随包规则与稳定编号 | 公开目录接口 | 体育分类白名单 / 默认 |
| --- | --- | --- |
| [爱奇艺影视体育纪录片](../assets/plugins/iqiyi-sports.json) · `kazumi-plus.iqiyi-sports` | `https://iqiyizyapi.com/api.php/provide/vod/` | 24 记录片 / 24 |
| [红牛影视体育纪录片](../assets/plugins/hongniu-sports.json) · `kazumi-plus.hongniu-sports` | `https://www.hongniuzy2.com/api.php/provide/vod/from/hnm3u8/` | 19 纪录片 / 19 |

| 来源 / 作品编号 | 作品与抽查播放项 | 两处正文抽样位置（分:秒） | 正文视频尺寸 | 两段分片码率（Mb/s） |
| --- | --- | --- | --- | --- |
| 爱奇艺影视 `32690` | 《舒马赫》正片，源站唯一播放项标作「第01集」 | 33:47 / 82:20 | 均为 1280×720 | 1.53 / 1.28 |
| 红牛影视 `195761` | 《舒马赫1994：传奇诞生》正片 | 0:35 / 53:39 | 均为 1920×1080 | 3.06 / 2.31 |
| 红牛影视 `119238` | 《先发五虎》第二季第 1 集，目录 8 集 | 0:36 / 23:21 | 均为 1920×1080 | 1.94 / 3.89 |
| 红牛影视 `72500` | 《比尔·拉塞尔：传奇中锋》第 1 集，目录 2 集 | 0:35 / 46:34 | 均为 1920×1080 | 1.11 / 4.77 |
| 爱奇艺影视 `76316` | 《体坛秘史：监狱拓荒者》正片，讲述波特兰开拓者队 | 21:16 / 51:45 | 均为 1920×1080 | 1.13 / 1.88 |
| 爱奇艺影视 `50705` | 《体坛秘史：枪狂后卫》正片，讲述阿里纳斯与克里坦顿的更衣室事件 | 25:56 / 63:05 | 均为 1920×1080 | 0.71 / 1.38 |

六个播放入口均直接返回 HLS 媒体清单，逐项读取了首分片前 1024 字节。红牛三部使用标准 AES-128，抽样密钥均为 16 字节。`ffmpeg` 解出了表中 12 个正文样本的画面，`ffprobe` 读出 H.264 视频和 AAC 音轨，分片码率取自 `format.bit_rate`。

爱奇艺影视三部的片头样本均带有博彩推广字幕。《舒马赫》在 56:27 的 1920×1080 样本是全屏插播广告。表中的 720p 来自两段可辨认的人物采访。《枪狂后卫》在 63:05 的采访画面也有推广字幕。红牛的拉塞尔纪录片抽样画面带有角标。

在线验证使用应用的 `HlsProxyService` 从原 CDN 读取每部的一段已辨认正文及清单声明的密钥（如有），再由 Windows `media_kit` / `libmpv` 播放。每次清单限定一个短分片。六部均读到与表中相同的解码尺寸、H.264 和 AAC 轨道，且播放时钟推进。剧集抽查第 1 集。手机和电视真机的整集连续播放、拖动与冷启动续播尚未实测。

暴风影视另有《疾速争胜》第一季 `118869`、第六季 `63609` 和《最后的舞动》`68594`。三部的第 1 集播放清单均返回 HTTP 404，本轮未收录。

### 2026-12-01 豪华、新浪与速播候选核验

豪华、新浪和速播各抽查三部与现有片单不同的纪录片，独立赛季单列。九部都能按关键词找到，也能按站内编号读到详情和选集。本轮新增可内播作品 0 部。

| 来源与分类 | 候选作品及站内编号 | 本次播放核验 |
| --- | --- | --- |
| 豪华 · 16 记录片 | 《一级方程式：疾速争胜》第一季 `124764`、《最后的舞动》`55615`、《舒马赫》`61602` | 三部的首个 HLS 清单均在 `play.hhuus.com` 发生 TLS 错误 |
| 新浪 · 5 纪录片 | 《先发五虎》`118839`、《比尔·拉塞尔：传奇中锋》`92902` | 两部的首个 HLS 清单均在 `play.xluuss.com` 发生 TLS 错误 |
| 新浪 · 5 纪录片 | 《一级方程式：疾速争胜》第二季 `154620` | 源站标注 10 集，返回 11 项。两个「第5集」指向不同地址，选集存疑，止于详情核对 |
| 速播 · 5 纪录片 | 《扬尼斯：传奇之旅》`55435`、《梅西的世界杯：传奇崛起》`54881`、《体坛秘史：枪狂后卫》`160623` | 前两部在 `play.subokk.com`、后一部在 `play.xluuss.com` 读取首个 HLS 清单时发生 TLS 错误 |

八次媒体请求均报告 `DECRYPTION_FAILED_OR_BAD_RECORD_MAC`。剧集抽查第 1 集，单片抽查正片。此次未取得可供 `ffprobe` 测量的视频分片，画质和应用实播均待验证。

目录还命中已有作品。豪华和新浪均列出《疾速争胜》第七、八季，速播列出《体坛秘史：奥本山宫殿斗殴》。这五条仅在搜索结果中查到，未核验为备用播放线路。

### 2026-12-01 全网体育片源与多题材扩展

在原有 4 个体育精选来源（10 部 F1 与篮球纪录片）基础上，进一步对公开 MacCMS VOD 站点进行全网检索与真实分片探针核验，新增 3 个独立 CDN 体育精选来源与 43 部不重复体育纪录片（总计 7 个体育来源、53 部纪录片），涵盖 F1 赛车、篮球 / NBA、足球、网球与综合体育五个题材。

| 随包规则与稳定编号 | 公开目录接口 | 体育分类白名单 / 默认 | 新增作品统计 |
| --- | --- | --- | --- |
| [ikun 体育纪录片](../assets/plugins/ikun-sports.json) · `kazumi-plus.ikun-sports` | `https://ikunzyapi.com/api.php/provide/vod/from/ikm3u8/` | 20 记录片 / 20 | 17 部（F1 6、篮球 3、足球 3、网球 2、综合体育 3） |
| [金鹰体育纪录片](../assets/plugins/jinying-sports.json) · `kazumi-plus.jinying-sports` | `https://jyzyapi.com/provide/vod/from/jinyingm3u8/` | 16 纪录片 / 16 | 15 部（篮球 2、足球 5、网球 2、综合体育 6） |
| [如意体育纪录片](../assets/plugins/ruyi-sports.json) · `kazumi-plus.ruyi-sports` | `https://cj.rycjapi.com/api.php/provide/vod/from/rym3u8/` | 20 记录片、28 欧美综艺 / 20 | 11 部（篮球 1、足球 7、网球 1、综合体育 2） |

已核验的代表性样本（`ffprobe` 读取首个播放项视频/音轨）：

| 来源 / 作品编号 | 作品 | `ffprobe` 视频轨 | `ffprobe` 音轨 | 估算总时长（秒） |
| --- | --- | --- | --- | --- |
| `ikun` `36601` | 《一级方程式：疾速争胜第一季》 | H.264 1280×720 | AAC 44100 Hz | 2244.4 |
| `ikun` `52959` | 《梅西的世界杯：传奇崛起》 | H.264 1280×640 | AAC 44100 Hz | 2767.0 |
| `ikun` `29039` | 《徒手攀岩》 | H.264 1280×692 | AAC 44100 Hz | 6162.6 |
| `jinying` `44073` | 《最后的舞动》 | H.264 1920×1080 | AAC 44100 Hz | 3017.3 |
| `jinying` `46826` | 《欢迎来到雷克瑟姆 第一季》 | H.264 1280×720 | AAC 48000 Hz | 1690.1 |
| `jinying` `60614` | 《费德勒 最后的12天》 | H.264 1920×1080 | AAC 44100 Hz | 5253.5 |
| `ruyi` `73955` | 《体坛秘史：拉玛·奥多姆的生死边缘》 | H.264 1920×1080 | AAC 44100 Hz | 4927.2 |
| `ruyi` `10252` | 《菲戈往事：改变足坛的世纪转会》 | H.264 1920×1080 | AAC 44100 Hz | 6377.2 |
| `ruyi` `44735` | 《小维尼修斯：足坛新星成名传》 | H.264 1080×606 | AAC 44100 Hz | 6528.2 |

本轮其余候选取舍与剔除记录：
- 虎牙影视与金鹰影视共享 `c.baisiweiting.com` 镜像片单与分片 CDN，不重复收录。
- 如意站内 `90518`、`77305`、`84982` 的 HLS 地址返回 HTTP 403，已剔除；`21966` 与金鹰 `5942` 重复，保留金鹰条目；`ikun` `68762` 为三合集，保留如意的独立三部条目。
- 黑木耳、卧龙、华为8、旺旺、海外看、天空、快车、魔爪返回 HTML 页面；豆瓣资源等站点与光速、极速发生 TLS 连接/解密失败；猫眼证书过期；天翼、闪电、牛牛禁用搜索；最大、茅台忽略搜索参数或播放标签为空；电影天堂、非凡5、优酷、优质、樱花、百度 HLS 返回 403；量子、淘片 HLS 返回 404；成人源严格排除。
- 手机、桌面与电视真机内的完整音画连续播放与快进退仍待端到端手测验收。
