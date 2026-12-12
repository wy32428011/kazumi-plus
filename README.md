# Kazumi Plus

基于 [Predidit/Kazumi](https://github.com/Predidit/Kazumi) 的独立 Flutter 客户端，提供动漫、电视剧、电影、体育四个频道。开发基线为 `4960f9c04246eb52e1f36728f0f5c60ae6fa54dc`，当前版本见 [pubspec.yaml](pubspec.yaml)。

![Kazumi Plus](assets/images/logo/logo_rounded.png)

## 首版功能

| 能力 | 动漫 | 电视剧 / 电影 |
| --- | --- | --- |
| 资料 | 原有 Bangumi 目录、搜索与详情 | 当前影视规则提供分类、海报、简介、演职员等资料 |
| 来源 | 兼容原有 XPath/API 规则 | 预置暴风、速播、魔都、光速影视，支持导入、编辑、启停和更新 |
| 浏览与搜索 | 保留原有体验 | 独立频道、分类分页、按来源分组搜索 |
| 播放 | 原有播放器与附属能力 | 共用原动漫界面及通用控件，影视独立保存来源、收藏与续播 |
| 片单与历史 | 保留原数据模型和动漫同步 | 本地独立保存，跨频道统一筛选与续播 |
| 下载 | 播放页可逐集缓存，也可批量选择 | 详情页和播放页可逐集缓存，也可批量选择 |
| 云同步 / 一起看 / 自动弹幕 | 原有能力 | 后续版本范围 |

电视剧只使用来源实际提供的季结构；缺少季信息时显示来源剧集。当前可用集数不代表整季完结总集数。电影使用正片或来源版本，评分等缺失字段不补造。

Windows、Android 手机版与安卓电视版已完成本地构建和限定运行核验。个人[私有源码仓库](https://github.com/wy32428011/kazumi-plus)已创建并推送，macOS Universal DMG 与 iOS/iPadOS 未签名 IPA 已完成真实云构建、产物检查和本地文件回读；当前结果与验收边界见 [多平台实施记录](docs/multi-platform-implementation.md)。

## iOS 安装教程

Kazumi Plus 目前未上架 App Store 或 TestFlight，官方发布的 iOS 安装包（`Kazumi-Plus-<版本号>-ios.ipa`）为**未签名 ARM64 真机包**，无法在 iPhone / iPad 上直接点击安装，需要通过自签名工具侧载（或通过支持永久免签的系统工具 / macOS Xcode 编译）后安装使用。本应用不含 App Extension，也未依赖付费专属系统权限，使用免费个人 Apple ID 即可完成签名（仅占用 1 个 App ID 名额）。

### 安装前准备

- **系统与设备要求**：iOS / iPadOS **15.0 及以上**，ARM64 真机（同时支持 iPhone 与 iPad）。
- **下载安装包**：前往 [Gitee Releases](https://gitee.com/ZoomEnterprise/kazumi-plus/releases)（国内推荐，保留最新一版）或 [GitHub Releases](https://github.com/wy32428011/kazumi-plus/releases)（含历史版本），下载最新版 `Kazumi-Plus-<版本号>-ios.ipa`。如需校验文件完整性，可同时下载同版本 `SHA256SUMS.txt` 核对 SHA256。
- **安装方式对比**：

| 方式 | 适用环境 / 系统版本 | 有效期与限制 | 推荐程度 |
| --- | --- | --- | --- |
| **Sideloadly** | Windows / macOS 电脑 + 任意 iOS 15+ | 免费 Apple ID 每 **7 天**续签一次（支持同局域网 Wi-Fi 自动续签），每台设备最多 3 个侧载应用 | 推荐（上手最简单） |
| **SideStore / AltStore** | Windows / macOS 首次安装 + 任意 iOS 15+ | 免费 Apple ID 每 **7 天**续签；SideStore 首次配对后可脱离电脑在手机端续签（商店自身占 1 个名额） | 推荐（适合无线续签） |
| **TrollStore（巨魔商店）** | 仅限 iOS / iPadOS **15.0 – 16.6.1 / 16.7 RC / 17.0** | **永久免签**，无需 Apple ID，无 7 天过期与应用数量限制 | 支持版本首选 |
| **付费开发者证书 / Xcode 编译** | 付费 Apple Developer 账号（99 美元/年）或 macOS | 付费证书有效期 **1 年**，无 3 应用数量限制；免费账号通过 Xcode 编译仍为 7 天 | 进阶 / 开发者 |

> **安全提示**：请使用自己的 Apple ID（可单独注册一个备用 Apple ID）或自有合法开发者证书签名，**切勿使用来历不明的第三方企业证书或代签网站**，以免遭遇频繁掉签或隐私安全风险。

### 方式一：使用 Sideloadly 安装（Windows / macOS，推荐）

1. **安装工具与依赖**
   - 在电脑上下载并安装 [Sideloadly](https://sideloadly.io/)。
   - **Windows 用户必看**：请卸载 Microsoft Store 商店版 iTunes / iCloud，改用 **Apple 官网独立安装包版（Web 版）iTunes 与 iCloud**（Sideloadly 官网下载页可直接获取对应直链），否则可能无法识别设备或签名失败。
   - 准备一个可正常登录的 Apple ID（需已开启双重认证）。
2. **连接设备并签名安装**
   - 用数据线将 iPhone / iPad 连接到电脑，解锁设备并在弹窗中点击 **信任**，输入锁屏密码。
   - 打开 Sideloadly，确认 `iDevice` 下拉框已正确识别到你的设备。
   - 将下载好的 `Kazumi-Plus-<版本号>-ios.ipa` 拖入左侧 **IPA** 图标区域（或点击该图标手动选择文件）。
   - 在 `Apple Account` 中输入你的 Apple ID，其余设置保持默认，点击 **Start**。
   - 按提示输入 Apple ID 密码及设备上收到的 6 位双重认证验证码，等待底部状态变为 **Done** 即安装成功。
3. **首次打开前的系统授权（必做）**
   - **信任开发者证书**：在 iPhone / iPad 上进入 **设置 → 通用 → VPN 与设备管理**（部分旧版系统为「描述文件与设备管理」），点开你的 Apple ID 开发者条目，点击 **信任** 并确认。
   - **开启开发者模式（iOS 16 及以上必需）**：前往 **设置 → 隐私与安全性 → 开发者模式**，打开开关并按提示重启设备，重启后再次确认开启（该菜单项通常在首次安装侧载应用后才会显示）。
   - 返回主屏幕即可正常打开 **Kazumi Plus**。
4. **7 天续签与自动续签**
   - 免费 Apple ID 证书每 **7 天**过期一次。可在电脑端保持 Sideloadly 后台守护进程（Daemon）开启并启用 Wi-Fi 续签：只要手机与电脑处于同一局域网，Sideloadly 会自动完成续签；也可随时用数据线重新连接并点击 **Start** 覆盖安装。

### 方式二：使用 SideStore / AltStore 安装（适合无线续签）

- **SideStore**（[sidestore.io](https://sidestore.io/)）：按官网指南在电脑上完成 SideStore 首次安装与设备配对文件导入后，将 `Kazumi-Plus-<版本号>-ios.ipa` 保存到 iPhone / iPad 的「文件」App 中，在 SideStore 的 **My Apps** 页面点击左上角 `+` 选择该 IPA 即可签名安装。后续按官方说明开启本地回环 VPN 后，仅连接 Wi-Fi 即可**脱离电脑**在手机端一键续签。
- **AltStore**（[altstore.io](https://altstore.io/)）：在 Windows / macOS 上运行 AltServer 并在手机安装 AltStore 后，同样在 **My Apps** 点击 `+` 导入 IPA 安装；设备与运行 AltServer 的电脑在同一 Wi-Fi 下时可自动续签。
- 安装完成后同样需要执行「信任开发者证书」以及（iOS 16+）「开启开发者模式」。

### 方式三：使用 TrollStore 永久安装（仅限支持的低版本系统）

如果你的设备系统停留在 **iOS / iPadOS 15.0 – 16.6.1、16.7 RC 或 17.0**，且已安装 [TrollStore](https://github.com/opa334/TrollStore)（iOS 16.7 正式版及 iOS 17.0.1 以上不支持）：

1. 在 iPhone / iPad 上直接下载 `Kazumi-Plus-<版本号>-ios.ipa`。
2. 在「文件」App 中找到该 IPA，点击左下角 **分享** 按钮，选择通过 **TrollStore** 打开。
3. 点击 **Install** 即可完成永久安装，无需登录 Apple ID，也没有 7 天过期或应用数量限制。

### 方式四：macOS 使用 Xcode 从源码编译安装（开发者）

适合拥有 macOS 电脑（或付费 Apple Developer 账号）的开发者：

1. 准备本仓对应工具链：macOS、Xcode、CocoaPods 与 Flutter `3.47.7`（详见下方 [构建](#构建) 与 [多平台实施记录](docs/multi-platform-implementation.md)）。
2. 在仓库根目录拉取依赖并安装 Pods：
   ```bash
   flutter pub get
   cd ios && pod install
   ```
3. 使用 Xcode 打开 `ios/Runner.xcworkspace`（务必打开 `.xcworkspace` 而非 `.xcodeproj`）。
4. 选中左侧 **Runner** 工程 → **Runner** Target → **Signing & Capabilities**：
   - 勾选 **Automatically manage signing**，在 **Team** 中选择自己的 Apple 账号。
   - 若提示默认包名 `app.kazumiplus.client` 已被其他团队占用，可改为自己的唯一 Bundle Identifier（例如 `com.<你的名称>.kazumiplus`）。
5. **切换为 Release 模式**：点击顶部菜单 **Product → Scheme → Edit Scheme → Run → Info**，将 **Build Configuration** 从 `Debug` 改为 **`Release`**（若直接以 `Debug` 模式装入真机，拔掉数据线后单独点击桌面图标会闪退）。
6. 数据线连接真机并在顶部设备栏选中你的 iPhone / iPad，按 `Cmd + R` 编译安装；首次打开同样需要信任证书并开启开发者模式。

### 版本升级与数据保留

- **不支持应用内自动更新**：iOS 端在「关于 / 检查更新」中检测到新版本时仅引导前往发布页，需手动下载新版 IPA 重装。
- **保留本地数据的升级方法**：**切勿先卸载旧版 App**。下载新版 `Kazumi-Plus-<版本号>-ios.ipa` 后，使用**同一个 Apple ID 与同一个签名工具**（保持一致的签名身份与 Bundle ID）直接重新安装覆盖，本机片单、历史记录、续播进度、缓存视频与自定义规则会自动保留。
- 建议在重要版本升级或更换签名工具/账号前，先使用应用内**动漫 WebDAV 同步**（根目录 `/kazumiPlusSync`）或导出自定义规则备份。

### 常见问题排查

- **使用 7 天后打开闪退，或提示「应用不再可用」**
  - 免费个人 Apple ID 证书已到期。**不要删除应用**，直接使用原 Apple ID 和原签名工具重新签名覆盖安装一次即可恢复，原有数据不会丢失。
- **提示「未受信任的开发者」**
  - 前往 **设置 → 通用 → VPN 与设备管理**，找到对应的 Apple ID 证书并点击 **信任**。
- **提示「需要开发者模式」（iOS 16+）**
  - 前往 **设置 → 隐私与安全性 → 开发者模式** 开启开关，按系统提示重启设备并确认。
- **提示 `Maximum number of apps for free development profiles has been reached`**
  - 免费个人 Apple ID 每台设备同一时间最多激活 **3 个**自签名应用（AltStore / SideStore 本身也占 1 个名额）。请卸载或停用其他侧载应用后再重试。
- **Windows 下 Sideloadly 找不到设备，或提示 `anisette` / 登录错误**
  - 请确认已卸载 Microsoft Store 版 iTunes / iCloud 并安装 Apple 官网独立版，重插数据线在设备上重新点击「信任此电脑」；若登录报错可检查网络环境或更换备用 Apple ID 重试。
- **首次使用时的系统权限弹窗**
  - 应用可能按需申请「本地网络」（用于局域网 DLNA 投屏设备发现）及「相册 / 相机」（用于保存视频截图或以图搜番），按实际需求允许即可。

## 使用与数据隔离

在放映室顶部选择**体育**，可按「F1 赛车」「篮球 / NBA」「足球」「网球」或「综合体育」浏览，也可搜索人物或片名。七个预置来源共收录 53 项，包括《疾速争胜》第七、八季、两部不同的舒马赫纪录片、《先发五虎》第二季和《比尔·拉塞尔：传奇中锋》。从详情页选择正片或剧集即可在线播放，体育片单、历史和续播进度保存在本机。[预置片目与逐片画质抽样](docs/media-rules.md#体育纪录片精选)

已安装 v0.2.8 的手机和桌面端可在「设置 → 规则管理 → 添加规则 → 从文件导入」分别导入两份新增规则，然后在体育频道按片名搜索。[爱奇艺影视体育纪录片](assets/plugins/iqiyi-sports.json) · [红牛影视体育纪录片](assets/plugins/hongniu-sports.json)

- Android 包名为 `app.kazumiplus.client`，Windows 程序为 `kazumi_plus.exe`，可以与原版并存。
- 独立版使用新数据目录，不扫描或搬移原版库。原规则仍可导入；原版完整数据迁移工具暂未提供。
- 动漫 WebDAV 根目录为 `/kazumiPlusSync`。影视片单与进度仅保存在本机，不进入 Bangumi 或动漫 WebDAV 同步。
- 影视规则删除或停用后，片单和历史保留摘要快照；重新启用相同规则编号可恢复关联。
- Android 影视默认自动解码遵循播放器的平台兼容判断；模拟器使用软件解码，真机保留硬解能力。恢复进度在视频输出初始化后定位并核对实际位置，确认前不覆盖原记录。
- 新增随包影视来源在首次运行该版本时按来源编号增量安装；保留已有规则及禁用状态，用户删除已提供的来源后不会在下次启动自动重装。来源可能失效，界面提供重试和规则管理入口。
- 应用不使用原版安装包更新渠道。发布者可通过 `KAZUMI_PLUS_UPDATE_URL` 编译参数配置独立更新地址；缺省使用独立版发布包更新。
- Gitee 按版本号保留最新发行版的上传附件，预发布标签也参与排序。镜像上传前会清理较早版本的安装包和校验清单，保留标签、源码归档和中文说明。历史安装包可从 [GitHub Releases](https://github.com/wy32428011/kazumi-plus/releases) 下载。
- Gitee 同步先传 `SHA256SUMS.txt`，再依次传完 **Windows 安装版（EXE）→ Android TV 版 → Android 手机版**，最后并发上传 Windows 便携版（ZIP）、macOS、iOS 等其余附件。
- 自动和手动补传均沿用上述顺序；同名附件只有一份且字节数匹配时直接跳过。手动补传请从当前发布分支运行 `Sync to Gitee`。附件作业最多运行 180 分钟，单文件每次上传最多 40 分钟。
- 分页读取 Gitee 发行版或附件清单时，若连接、TLS 握手或读取响应超时，会分别等待 5 秒、10 秒重试同一页。第三次仍超时就停止，不跳页，也不把失败当作空清单。这项重试不适用于写请求。

影视规则协议与完整示例见 [规则说明](docs/media-rules.md) 和 [暴风预置规则](assets/plugins/baofeng.json)。2026-10-12 新增来源与可用性证据见 [来源扩充记录](docs/media-sources-2026-10-12.md)。

### 2026-10-12 影视来源扩充

电影和电视剧来源从1个增加到4个。原暴风影视保留，新增以下来源，两个频道均支持分类、分页、搜索、详情和选集：

| 来源 | 电影分类数 | 电视剧分类数 | 随包规则 |
| --- | ---: | ---: | --- |
| 速播影视 | 8 | 7 | [subo.json](assets/plugins/subo.json) |
| 魔都影视 | 17 | 8 | [modu.json](assets/plugins/modu.json) |
| 光速影视 | 9 | 7 | [guangsu.json](assets/plugins/guangsu.json) |

启动新版后，在电视剧或电影频道的来源选择处切换。当前来源偏好会保留；可以在影视搜索页选择全部来源搜索。旧版也可进入规则管理的「导入规则」，粘贴 `dist/Kazumi-Plus-extra-media-sources-20261012.json` 文件的完整 JSON 数组，一次导入三个新增来源。

本次通过真实请求和应用现有解析器核对分类、目录两页、搜索、详情、选集、HLS主/子清单、加密密钥及首分片；未新增或运行自动化测试。源站内容可能重合，分类数不等于独立影片数。新来源尚未逐一进行播放器音画验收，单次媒体链抽样成功也不保证全部历史影片或后续网络状态。

新增来源包使用日期后缀，保留此前交付包：`dist/Kazumi-Plus-0.1.0-sources-20261012-windows-x64.zip`、`dist/Kazumi-Plus-0.1.0-sources-20261012-android-arm64.apk`。本次校验值见 `dist/SHA256SUMS-sources-20261012.txt`，构建和启动回读状态见来源扩充记录。

需要重新核实源站时，可从项目根目录执行以下命令。该脚本读取随包规则，并调用应用正在使用的资料及选集解析器；每个来源的API请求串行且保留1秒间隔。

```powershell
& '.\.tools\flutter\bin\cache\dart-sdk\bin\dart.exe' run scripts\inspect_media_sources.dart .tools/media-sources-live subo modu guangsu
```

失败会返回非零退出码；原始响应、媒体清单和摘要写入指定目录。仅做抽样检查，不下载完整影片。

### 2026-10-13 播放界面统一

动漫、电视剧、电影共用原动漫的播放器布局、控制栏、选集列表和侧栏。手机竖屏采用上方视频与下方选集，横屏及桌面窗口沿用可收起侧栏；电视继续使用遥控器控制层。电视剧与电影使用通用手势、快捷键、倍速、比例、截图、全屏和画中画，收藏仍保存到独立影视片单。

影视没有接入的弹幕、评论及一起看入口按能力隐藏，包括紧凑布局、更多菜单、快捷键和 Android 原生画中画。选集下载对动漫和影视都可用。原动漫的对应能力保留。影视播放会话继续使用真实来源和稳定播放项身份，保留切集失效保护、Android 恢复进度确认、私密模式和电视剧自动下一集；电影不会自动切换来源版本。

本轮实现及验收记录见 [播放界面统一记录](docs/unified-player-implementation.md)。不新增或运行自动化测试套件，交付通过静态分析、三端构建、包体回读及实际运行核验；每项结果在记录中分别标明，模拟器结果不替代物理设备验收。

2026-10-14 已完成最终批次 [20261013-235146-363-7a81c1ef-6ab7eaba](dist/packages/20261013-235146-363-7a81c1ef-6ab7eaba/) 的三端交付：

| 平台 | 最终安装包 |
| --- | --- |
| Windows x64 | [完整运行 ZIP](dist/packages/20261013-235146-363-7a81c1ef-6ab7eaba/Kazumi-Plus-0.1.0-windows-x64.zip) |
| Android 手机 ARM64 | [手机 APK](dist/packages/20261013-235146-363-7a81c1ef-6ab7eaba/Kazumi-Plus-0.1.0-android-arm64.apk) |
| Android TV ARM64 / ARMv7 | [电视 APK](dist/packages/20261013-235146-363-7a81c1ef-6ab7eaba/Kazumi-Plus-0.1.0-android-tv-arm.apk) |

Windows 完整解压后运行 `kazumi_plus.exe`；Android 包沿用原签名身份，可覆盖对应的同签名旧版。实际包体、签名、架构、原生库及 [5项 SHA256](dist/packages/20261013-235146-363-7a81c1ef-6ab7eaba/SHA256SUMS.txt) 独立回读通过，三个目标绑定同一构建源码摘要。

最终包三端均重新核验动漫、电视剧、电影实播及续播；Windows 全屏返回、画中画恢复和进度保存通过，手机倍速菜单和电影画中画通过，电视与手机错误页重试修复通过。手机和电视仍为 API36 x64 模拟器运行 ARM 包。本轮更广的手势、锁定、连续切集、电视精确 ±10 秒和冷启动检查按候选批次单独记录，没有冒充最终包全部重跑；完整范围见 [验收摘要](docs/unified-player-acceptance-2026-10-14.json)。本段是构建后的交付文档补充，包内来源保持构建时快照。

## 构建

环境要求与 `pubspec.yaml` 一致：Flutter `3.47.7`、Dart `>=3.10.0 <4.0.0`。Windows 需要 Visual Studio C++ 桌面组件；Android 使用 SDK36、NDK `28.2.13676358` 及兼容 JDK。

本任务的 SDK 安装在 `.tools/flutter`，该目录不纳入 Git。使用已安装 Flutter 时将下面的路径替换成相应命令。

```powershell
& '.\.tools\flutter\bin\flutter.bat' analyze --no-fatal-infos --fatal-warnings
& '.\scripts\build_plus.ps1' -Target WindowsRelease
& '.\scripts\build_plus.ps1' -Target AndroidRelease
# 专属模拟器的 x86_64 调试构建：
& '.\scripts\build_plus.ps1' -Target AndroidDebug
```

底层 `build_plus.ps1` 需要 PowerShell 7.2+，默认要求干净源码提交，记录提交及逐文件摘要；开发构建可显式传 `-AllowDirty` 并保留 dirty 标记。脚本仅在当前进程启用 Git 长路径，并为 Windows 上的 Android 构建传入 `kotlin.incremental=false`，避免跨盘增量缓存错误。保留 Flutter 的依赖检查和平台注册器刷新，确保 debug/release 切换正确排除开发专用插件。直接使用该脚本指定其他 SDK 时可传 `-FlutterRoot` 参数。

原版 `ech_http 0.2.1` 的 CA 字符串触发 MSVC C2026。项目通过本地 `dependency_overrides` 引用保留完整 CA 字节的最小补丁，未修改全局 Pub 缓存。来源、哈希和修复说明见 [ech_http 补丁记录](third_party/ech_http/KAZUMI_PLUS_PATCH.md)。Windows runner 显式使用 UTF-8 编译中文注释，保留编译警告检查。

独立图标来自项目内几何标识，可使用 `scripts/generate_plus_icons.ps1` 重新生成。

### 一键打包 Windows、Android 手机与电视版

在项目根目录双击 [一键打包.exe](一键打包.exe)，即可顺序完成 Windows x64 Release、Android 手机 ARM64 Release、Android TV ARMv7+ARM64 Release 的构建、检查及归档。控制台会显示当前阶段、日志及最终路径；全部成功后自动打开产物文件夹，结束时保留窗口供阅读。重复启动会提示已有打包任务，失败会保留诊断信息并返回非零退出码。

入口自动定位 PowerShell 7.2+，并根据自身所在目录定位项目；项目移动后无需修改固定盘符。仍需本机具备上述 Flutter、Windows/Android 工具链及现有签名文件。默认使用项目内 `.tools/flutter`；重建前退出从 `build/windows/x64/runner/Release` 运行的程序，避免文件占用。macOS 与 iOS 沿用现有 Apple 云构建，参见下方多平台记录。

双击入口显式允许当前工作区未提交修改，并在源码清单中保留实际提交、dirty 状态及逐文件摘要。需要只接受干净提交时，运行 `一键打包.exe --require-clean`。直接调用 `package_plus.ps1` 时默认要求干净提交，开发工作区需显式传 `-AllowDirty`。

一键入口先按现有 `pubspec.lock` 准备依赖，优先使用本地缓存，缓存无法满足时再按锁文件下载；不会升级依赖版本。准备阶段备份并重新生成 Flutter 平台注册文件，再使用同一个 Dart SDK 实际打开依赖文件。只有这一步通过后才冻结编译源码，每个目标开始前也会重新检查可读性。准备期间仅允许明确列出的 7 个插件注册生成文件更新，其他源码及锁文件变化会停止打包；正式构建仍执行完整的源码一致性检查。相关日志、前后快照及备份保存在批次 `evidence/preparation/`。

依赖准备后会归档 Flutter 原生库发现阶段的缓存标记，强制重新发现原生构建 hook，避免依赖曾不可读时留下的残缺缓存持续生效。下载缓存和其他编译缓存继续复用。Windows 打包还会核对播放器的 `libmpv-2.dll`、`media_kit_event_loop.dll`、`ech_http.dll` 等必要运行文件及三个原生资产绑定；缺少任一项就拒绝生成合格 ZIP。

2026-10-13 已修复依赖读取异常后的生成文件恢复、过早冻结源码及残缺原生库缓存复用问题。最终在独立桌面控制台从现有 EXE 完成三目标打包，22:32:23 启动、22:35:13 退出，实际退出码为 0。[最新合格批次](dist/packages/20261013-223223-974-7a81c1ef-168ada6c/) 的 Windows ZIP 有 66 个文件，两个播放器 DLL 与三个原生绑定已从 ZIP 内直接回读确认；每个目标均有 241 个包元数据、452 个直接导入可读，失败数和日志编译错误数均为 0；最终 5 项 SHA256 一致。锁文件摘要保持一致，三个目标绑定同一源码摘要。详细因果证据、无效候选保留方式和验收范围见 [修复记录](docs/one-click-packaging-plan.md#桌面启动依赖读取错误排查计划)。

每次运行生成新的 `dist/packages/<yyyyMMdd-HHmmss-fff-短sha-短guid>/` 批次目录，包含所选目标的安装包、`SHA256SUMS.txt`、`build-manifest.json`、`source-manifest.json` 及 `evidence/<Target>/` 构建证据。Windows ZIP 包含完整 Release 运行目录中的 DLL、`data` 和 `LICENSE`，排除 PDB 调试符号；Android 各目标完成后立即复制 APK，避免下一目标刷新共享构建目录。构建清单记录本次实际结果，只有全部所选目标构建、检查和归档成功才报告打包完成。

需要单独打包或用于脚本调用时，可在项目根目录执行：

```powershell
# 只打 Windows，允许当前未提交修改，成功后打开产物目录。
& '.\一键打包.exe' --target windows

# 严格要求干净提交；适合自动调用，结束时不暂停、不打开文件夹。
& '.\一键打包.exe' --target all --require-clean --no-pause --no-open

# 直接调用 PowerShell 入口，只打手机包；-AllowDirty 与 -OpenOutput 按需使用。
pwsh -NoProfile -File '.\scripts\package_plus.ps1' -Target Android -AllowDirty -OpenOutput

# 修改启动器源码后重新生成根目录的可执行文件。
pwsh -NoProfile -File '.\scripts\build_packager.ps1'
```

EXE 的 `--target` 可选 `all`（原入口默认）、`windows`、`windows-installer`、`android`、`android-tv`；`--help` 显示说明，`--require-clean` 启用干净源码要求，`--no-pause` 关闭结束等待，`--no-open` 关闭成功后自动打开文件夹。PowerShell 入口的 `-Target` 可选 `All`（默认）、`Windows`、`WindowsInstaller`、`Android`、`AndroidTv`，`-AllowDirty` 允许未提交修改，`-OpenOutput` 在成功后打开目录。入口实现及验收要求见 [一键打包计划](docs/one-click-packaging-plan.md)。

Flutter 首次运行可能在机读版本 JSON 后追加遥测说明。打包脚本使用 JSON 读取器解析完整版本对象，原始输出保存为每个目标证据目录的 `flutter-version-output.log`，纯版本数据保存为 `flutter-version.json`；工具退出码与 Flutter 3.47.7 校验保持有效。遇到版本解析错误时，错误信息会显示原始日志位置。

2026-10-13 修复版本 JSON 后附加提示导致的 `Additional text encountered after finished reading JSON content: T`。已使用真实失败文件验证解析，并从现有 EXE 再次完成全部三目标打包，21:25:47 开始、21:27:23 完成、退出码 0。最新结果见 [修复后批次目录](dist/packages/20261013-212547-014-7a81c1ef-4a51e8f0/)；三个目标的原始版本日志与纯 JSON 均存在，Windows ZIP 66 个文件核验通过，最终 SHA256 清单 5 项独立回读一致。修复只更新运行脚本，现有 EXE 可直接使用，无需重新生成入口。

2026-10-13 已从生成的 EXE 实际执行全部三目标，20:55:28 开始、21:00:05 完成，程序退出码为 0。产物位于 [本次批次目录](dist/packages/20261013-205528-289-7a81c1ef-fd94cbb4/)，Windows ZIP 的 66 个文件逐条回读通过；手机和电视的签名、包名、ABI 及复制后摘要通过，最终 [SHA256SUMS.txt](dist/packages/20261013-205528-289-7a81c1ef-fd94cbb4/SHA256SUMS.txt) 的 5 项独立回读一致。[构建清单](dist/packages/20261013-205528-289-7a81c1ef-fd94cbb4/build-manifest.json) 如实记录 `source_dirty=true`，绑定运行时的源码快照；后补本文验收记录不改变该批次来源。入口帮助、参数错误、严格模式拒绝未提交源码、重复启动保护及 Windows PowerShell 5.1 连续两次生成 EXE 均已核验。本轮未新增或运行自动化测试套件。

Windows 用户完整解压 ZIP 后运行 `kazumi_plus.exe`。分发到其他电脑时还需处理 Visual C++ 运行库依赖，参见 [Flutter Windows 部署文档](https://docs.flutter.dev/platform-integration/windows/building)。Android 手机版 Release 延续原调试证书；正式手机发行需要另配发布签名，参见 [Flutter Android 签名文档](https://docs.flutter.dev/deployment/android#sign-the-app)。电视 Release 已固定独立发布证书，后续升级应保持该签名身份。

### 一键生成 Windows 安装程序

在项目根目录双击 [一键打包Windows安装包.exe](一键打包Windows安装包.exe)，即可自动完成 Windows Release 构建、完整便携 ZIP 核验和 `Kazumi-Plus-<版本>-windows-x64-setup.exe` 安装程序生成。成功后打开本次 `dist/packages/` 批次目录。原来的多平台入口继续默认生成 Windows ZIP、手机 APK 和电视 APK。

安装程序采用简体中文向导，默认安装到 `%LOCALAPPDATA%\Programs\Kazumi Plus`，无需管理员权限，创建开始菜单入口，提供可选桌面快捷方式和卸载入口。后续覆盖安装沿用同一 AppId 与原安装目录。安装及卸载时若 Kazumi Plus 正在运行，会要求正常退出。规则、收藏和播放历史仍保存在 `%APPDATA%\KazumiPlus\Kazumi Plus`，卸载程序不删除这些数据。

入口首次需要获取固定的官方 [Inno Setup 7.1.0](https://jrsoftware.org/isdl.php) 工具，校验下载 SHA256、发布者签名和编译引擎版本，并以官方 [portable 模式](https://github.com/jrsoftware/issrc/blob/is-7_1_0/isportable.iss) 保存到项目 `.tools/inno-setup/7.1.0/`。后续核对并复用缓存，无需手动安装编译器。工具准备与原打包过程共用互斥锁。

安装载荷来自本次已核验 ZIP，并附带 Visual Studio 官方可再分发目录中的 x64 `msvcp140.dll`、`vcruntime140.dll`、`vcruntime140_1.dll`。三份运行库按 [Microsoft 的部署说明](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files?view=msvc-170) 以 app-local 方式随应用安装，记录来源、签名、版本、架构和摘要；不修改系统运行库。安装器面向 Windows 10 19041+ / Windows 11 x64，当前不配置发布证书签名。网页解析功能仍依赖目标系统的 WebView2 Runtime，安装器不将 Loader DLL 等同于已安装完整 Runtime。

```powershell
# 使用独立入口，结束后直接退出，适合自动调用。
& '.\一键打包Windows安装包.exe' --no-pause --no-open

# 使用原入口选择安装包目标，或直接调用 PowerShell。
& '.\一键打包.exe' --target windows-installer
pwsh -NoProfile -File '.\scripts\package_plus.ps1' -Target WindowsInstaller -AllowDirty -OpenOutput

# 重新生成 Windows 安装包入口。
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '.\scripts\build_packager.ps1' -WindowsInstaller
```

安装配置、分工及验收规格见 [Windows 安装包计划](docs/windows-installer-plan.md)。

2026-10-14 最终已从独立入口完成真实打包，程序退出码 0。当前可直接使用 [Windows 安装程序](dist/packages/20261014-071930-163-7a81c1ef-b9bb2d9d/Kazumi-Plus-0.1.0-windows-x64-setup.exe)，大小 33,196,741 字节；同批 [便携 ZIP](dist/packages/20261014-071930-163-7a81c1ef-b9bb2d9d/Kazumi-Plus-0.1.0-windows-x64.zip) 保留供完整文件回读。使用同一个安装 EXE 在隔离目录实际安装、覆盖安装和卸载，三次退出码均为 0；69 个安装载荷文件逐项摘要一致，开始菜单/桌面/卸载快捷方式及 HKCU 安装项正确，7 个必要原生 DLL 确认从安装目录加载，应用占用状态下安装被拒绝。卸载后安装文件、快捷方式及安装项清理完成，原有 37 个用户数据文件摘要完全不变。[安装验收摘要](dist/packages/20261014-071930-163-7a81c1ef-b9bb2d9d/evidence/WindowsInstaller/installation-acceptance.json) 与 [构建清单](dist/packages/20261014-071930-163-7a81c1ef-b9bb2d9d/build-manifest.json) 分别记录安装验证和生成来源，最终 [SHA256SUMS.txt](dist/packages/20261014-071930-163-7a81c1ef-b9bb2d9d/SHA256SUMS.txt) 4 项独立回读一致。后补文档不改变该批次源码来源；未新增或运行自动化测试套件，也未重复播放器 GUI/媒体源播放验收。

## 实施与验证记录

### macOS、iOS 与安卓电视版

本轮已交付 macOS 12 起的 Universal DMG、iOS 15 起的未签名 ARM64 IPA，以及 API 24 起的 Android TV/Google TV/安卓盒子版本。苹果端已接入个人私有仓库，真实 CocoaPods 和 SwiftPM 锁已回读并冻结。Mac 包的全部29个原生文件均为双架构，实际只读挂载后的结构与签名检查通过，ARM64云主机启动25秒无致命错误；iOS包的29个原生文件、Payload结构及未签名状态通过检查。本轮不包含真实Mac播放或iPhone/iPad安装。

电视版使用独立 `app.kazumiplus.client.tv` 包名和遥控器界面，三类内容复用现有资料、规则、收藏与播放内核。新增“从网址导入”支持下载预览后确认保存；电视提供内置规则、规则仓库与网址导入。缺少系统 WebView 时仍能启动，网页解析来源显示原因并允许换源。

Windows、手机包绑定源码提交 `880f0541a1eaec64b18d7cc38896678cd649611c`；最终电视包包含侧栏焦点及规则搜索确认输入修复，单独绑定 `60096ad9447899a38154c9076bfcf971b7dd1e5d`。各自串行构建、签名/包名/架构及干净源码清单后验均退出 0；电视发布包仅含 ARM64、ARMv7，两组播放原生库齐全。后续 Apple 与文档提交不会改变既有包的来源。

| 平台 | 当前分发文件 | 验证结果 |
| --- | --- | --- |
| Android TV / Google TV / 安卓盒子 | [电视 ARM APK](dist/Kazumi-Plus-0.1.0-tv-20261013-60096ad9-android-arm.apk) | 最终包哈希、保数据升级、动漫/影视实播、媒体暂停、规则搜索/清空、导入失败保规则及电影冷启动回读通过；来源 PTS 与真机边界见下文 |
| Android 手机 | [手机 ARM64 APK](dist/Kazumi-Plus-0.1.0-multiplatform-20261013-android-arm64.apk) | 实际 ARM64 Release 包在 x64 模拟器转换环境中完成旧片单保留、电视剧/电影续播与保存；真机待验 |
| Windows x64 | [Windows 便携 ZIP](dist/Kazumi-Plus-0.1.0-multiplatform-20261013-windows-x64.zip) | ZIP 66/66 文件摘要核对通过；解压包的影视播放、旧收藏及退出重启进度回读通过 |
| macOS 12+ | [Universal DMG](dist/Kazumi-Plus-0.1.0-apple-20261013-cfd5a774-macos-universal.dmg) | ARM64+Intel全部原生文件、实际只读挂载、ad-hoc签名和云端启动通过；真实Mac播放待验 |
| iOS / iPadOS 15+ | [ARM64 未签名 IPA](dist/Kazumi-Plus-0.1.0-apple-20261013-dbc5e522-ios-arm64-unsigned.ipa) | Release构建、29个原生文件、包体及应用未签名状态通过；未安装到真机 |

表中的安装包位于本地 `dist/`，该目录不随源码推送。Apple 云制品及证据通过个人仓库的 [Actions 构建页](https://github.com/wy32428011/kazumi-plus/actions/workflows/plus-build.yaml) 交付；首次仅使用私有 Artifacts，配置保留14天。本地副本不受云端保留期影响。

macOS 成品来源为 `cfd5a774ef5c14b94149cd24d017ab266233e032`，iOS 成品来源为 `dbc5e5227e55ec0714aba1493567a13bf0e26769`。两端按真实构建提交分别记录，后续文档提交不改变安装包来源。Apple签名、架构、最低系统、启动及挂载结果见 [Apple构建清单](dist/apple-build-20261013.json)。

本轮统一文件、实际运行状态与源码快照见 [交付摘要](dist/delivery-20261013.json)。源码ZIP由最终文档提交执行 `git archive`，只含已跟踪源码；构建工具缓存和本地签名私钥不包含在快照中。总校验清单按实际分发文件重新计算，保留旧包的来源和摘要。

在 Mac 上挂载 DMG，将 `Kazumi Plus.app` 拖到「应用程序」。该包使用 ad-hoc 签名，未做 Developer ID 公证；首次打开按 [Apple 官方说明](https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unidentified-developer-mh40616/mac) 处理。iOS IPA 为未签名设备版构建，当前不能直接安装；本轮不提供签名、侧载或商店发布流程。日常自行签名安装步骤请参阅上方 [iOS 安装教程](#ios-安装教程)。

Windows、手机及首批文件的实际校验值见 [SHA256SUMS.txt](dist/SHA256SUMS.txt)，本批来源见 [平台构建清单](dist/multi-platform-build-20261013.json)。最终电视另有 [构建清单](dist/tv-build-20261013-60096ad9.json) 和 [专用校验和](dist/SHA256SUMS-tv-20261013-60096ad9.txt)。构建清单是构建时快照，实际运行结论单独保存在对应验收摘要中。旧包全部保留；旧 Windows ZIP 的过时校验值已按实际文件纠正。详细命令、固定工具链、产物检查和运行边界见 [多平台实施记录](docs/multi-platform-implementation.md)。

首版历史任务状态与环境证据见 [实施记录](docs/kazumi-plus-implementation.md)。2026-10-12 的 Windows 验收曾由用户中止；2026-10-13 按多平台方案另行验证本批新 ZIP，已完成电视剧/电影出画、续播和重启持久化。各次验收按对应包与源码区分。构建通过、HLS 清单可达、实际画面和音频实测分别记录；按照本次需求未新增或运行全套自动化测试。

首版旧包 `dist/Kazumi-Plus-0.1.0-windows-x64.zip`、`dist/Kazumi-Plus-0.1.0-android-arm64.apk` 及前次 `dist/Kazumi-Plus-0.1.0-android-tv-arm.apk` 保留供历史对照；本轮使用上表带日期与来源标识的新包。手机版 Release 延续原调试证书，电视 Release 使用专用发布证书；ARM 真机运行尚未验证。

已知来源边界：暴风某些剧集的插播使用独立 PTS 时间轴，插播期间退出可能保存偏低的进度。已确认首集约300.68秒断点样本；初始化续播定位与这个来源断点分别记录。现有来源广告过滤开关可配置，但该断点的修复尚未计为通过，未把候选过滤设置默认写入预置规则。

## 来源、许可证与致谢

本项目保留上游 GPL-3.0 许可证，见 [LICENSE](LICENSE)。上游原始说明可查阅 [固定基线 README](https://github.com/Predidit/Kazumi/blob/4960f9c04246eb52e1f36728f0f5c60ae6fa54dc/README.md)。

感谢 Kazumi 及其贡献者，以及 Bangumi、media-kit、XPathSelector、Hive、弹弹play、Anime4K、SyncPlay、trace.moe 等上游依赖和服务。字体仍使用 Mi Sans，相关权利归原作者。Kazumi Plus 使用本项目生成的几何图标；上游授权插画的权利仍归其作者，不随 GPL 代码授权转移。

本程序不新增遥测或服务器端资料聚合服务。作品资料和媒体由当前选择的来源提供。
