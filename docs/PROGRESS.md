# LemonPlayer 进度日志

> 更新：2026-11-03 21:50 · 维护规则：每次迭代结束必须更新「当前状态」与「日志」；里程碑结束补「复盘」。

---

## 1. 当前状态

| 项目 | 值 |
|---|---|
| 当前里程碑 | **v2.13.1 已发布（番剧详情页头部重新设计）** |
| 当前阶段目标 | 真机回归 v2.13.1：第二轮 UI 评审的观感确认（`docs/design/UI_DESIGN_REVIEW_2026-12-18.md` 第 6 节）+ 代码评审遗留的真机验证项 |
| 整体进度 | M0-M7 ✅ · v1.0.0~v2.13.1 已出包 · Flutter 跨端版并行推进（Phase 0–3） |
| 构建状态 | ✅ build CI 全绿；UI 模拟器工作流可跑 |
| 单测覆盖率 | 8 个包 **196 个用例**（1 skipped；另有 6 个 Swift Testing 用例） |
| 最新产物 | Release `v2.13.1`：https://github.com/2744317644/LemonPlayer/releases/tag/v2.13.1 |
| 下一步 | 真机回归 v2.13.1；待定项见评审报告第 6 节（登录页条款链接、iPad 网盘通栏、播放页工具按钮样式） |
| 阻塞项 | MKV PiP/AirPlay P2 |

---

## 2. 里程碑进度

| 里程碑 | 主题 | 状态 | 完成度 | 计划完成 |
|---|---|---|---|---|
| M0 | 立项与文档 | ✅ 已完成 | 100% | 2026-11 |
| M1 | 可编译骨架 + CI 出包 | ✅ 已完成 | 100% | 2026-11 |
| M2 | 登录 + 网盘浏览 | ✅ 已完成 | 100% | 2026-12 |
| M3 | 播放内核 + 直链播放 | ✅ 基本完成 | 95% | 2026-12 |
| M4 | 外挂字幕（核心差异） | 🚧 进行中 | 50% | 2027-01 |
| M5 | 媒体库 + 剧集（Bangumi 优先） | 🚧 进行中 | 60% | 2027-01 |
| M6 | 离线缓存 + 多任务 | ✅ 基本完成 | 60% | 2027-02 |
| M7 | 打磨与发布 v1.0 | 🚧 进行中 | 55% | 2027-02 |

---

## 3. 进度日志

> 一行一条，日期精确到分钟；「产物」列写可点击的仓库路径；CI 列填 Actions run 链接。

| 日期时间 | 阶段 | 内容 | 产物 | 结果 |
|---|---|---|---|---|
| 2026-11-03 21:42 | M0 | 环境侦察：工作区空目录、Windows 无 Xcode/Swift、gh 已登录 GitHub 账号 `2744317644`（含 repo/workflow 权限） | — | ✅ |
| 2026-11-03 21:45 | M0 | 需求对话：确认 iOS 端、官方 API 直连、FFmpeg 系内核、全量字幕+媒体库、GitHub Actions 出包、docs 进度管理 | 对话结论 | ✅ |
| 2026-11-03 21:48 | M0 | 输出需求清单（F/N/C/R/J 编号） | [`docs/REQUIREMENTS.md`](REQUIREMENTS.md) | ✅ |
| 2026-11-03 21:50 | M0 | 输出目标列表与里程碑（M0-M7、G-01~G-10） | [`docs/GOALS.md`](GOALS.md) | ✅ |
| 2026-11-03 21:52 | M0 | 初始化任务看板（60+ 任务卡，M0-M7 全量拆分） | [`docs/TASKS.md`](TASKS.md) | ✅ |
| 2026-11-03 21:54 | M0 | 并行启动两项调研：光鸭 API 逆向、播放内核与 CI 方案 | `docs/api`、`docs/tech` | 🚧 |
| 2026-11-03 21:56 | M0 | 架构设计（分层/8 个 SPM 包/领域模型/四条链路）与 ADR-001~011 | [`docs/ARCHITECTURE.md`](ARCHITECTURE.md)、[`docs/DECISIONS.md`](DECISIONS.md) | ✅ |
| 2026-11-03 22:02 | M0 | 光鸭 API 调研完成：22 接口、直链链路、gcid、错误码、10 项待验证；纠正 client_id 与 API 域名 | [`docs/api/GUANGYA_API.md`](api/GUANGYA_API.md) | ✅ |
| 2026-11-03 22:08 | M0 | 第二轮需求确认：private 仓库、iOS 26.0+、未签名 IPA 自签、Bundle ID `com.lemonplayer.ios`、TMDB 后补、仅自签分发、先用官方 token 联调 | 对话结论 → ADR-012/013 | ✅ |
| 2026-11-03 22:12 | M0 | 评估 swift-ios-skills（86 技能）：质量通过、许可 PolyForm Perimeter；因 DSH 不能热装 + shell 无法直连 GitHub，改为"索引 + 按需 web_fetch" | [`docs/tech/SKILLS.md`](tech/SKILLS.md) | ✅ |
| 2026-11-03 22:20 | M0 | 创建私有仓库并推送成功（gh 账号 2744317644），3 次提交上云 | https://github.com/2744317644/LemonPlayer | ✅ |
| 2026-11-03 22:30 | M0 | 核实 CI 环境：macos-26 镜像预装 **Xcode 26.6（默认）**、iOS 26.5 SDK、CocoaPods 1.17.0 | `docs/tech/CI_BUILD.md` | ✅ |
| 2026-11-03 22:36 | M0 | 播放内核定案：**MobileVLCKit 3.7.5 主选**（libass、LGPL、2026-10-31 发布），MPVKit 备选，AetherEngine 列为观察（Xcode 27 + 不渲染 ASS） | [`docs/tech/PLAYER_KERNEL.md`](tech/PLAYER_KERNEL.md)、ADR-003 | ✅ |
| 2026-11-03 22:40 | M0 | 验证本机代理 `127.0.0.1:7890` 可用（github.com / raw 均 200），写入 Windows 开发说明 | `docs/tech/CI_BUILD.md` §4 | ✅ |
| 2026-11-03 22:45 | M0 | **M0 收口**：文档 9 份齐备、ADR-001~013 定稿、仓库上云 | 全部 `docs/` | ✅ |
| 2026-11-03 22:48 | M1 | 用户提供 token 探针失败：`oidc: malformed jwt`（非 JWT）→ 需扫码登录获取真 token | — | ⚠️ 阻塞真机联调 |
| 2026-11-03 22:50 | M1 | 决策调整：媒体库改为 **Bangumi 优先 + TMDB 兜底**（用户主力动漫），新增 ADR-014 与 F-LIB-10~12、C-07、R-09/R-10、J-05 | `docs/DECISIONS.md`、`docs/REQUIREMENTS.md` | ✅ |
| 2026-11-03 22:52 | M1 | 骨架落地：`project.yml`（XcodeGen）+ 8 个 SPM 包 + 三页占位 UI + `build.yml`，提交 `81b8a62` 推送 | `project.yml`、`Packages/**`、`.github/workflows/build.yml` | ✅ |
| 2026-11-03 22:53 | M1 | Actions 首跑 `41650264063` 触发（macos-26 / Xcode 26.6），后台监控中 | CI | 🚧 |
| 2026-11-03 22:55 | M1 | 并行启动 Bangumi API 接入调研（`docs/api/BANGUMI_API.md`） | — | 🚧 |
| 2026-11-03 22:59 | M1 | **CI 首跑全绿**（run 41650264063，1m16s）：XcodeGen 生成、8 包编译、包内单测、未签名 IPA 归档、artifact 上传 | GitHub Actions | ✅ |
| 2026-11-03 23:02 | M1 | 内核/CI 调研 v0.2 合并（后台 agent 迟到产出：768 行，补充 SwiftVLC、MPVKit 1.1.0 预发布校正、xcode-27 镜像、CocoaPods 缓存策略） | `docs/tech/*.md` | ✅ |
| 2026-11-03 23:05 | M1 | **M1 收口**：构建链闭环，进入 M2 | — | ✅ |
| 2026-11-03 23:15 | M2 | **设备码流程实测通过**：`device/code` 返回 200，字段为 `verification_url`（非 `verification_uri`）、`expires_in=120`、`interval=2`；轮询未扫码返回 HTTP 400 + `authorization_pending` | `docs/api/GUANGYA_API.md` | ✅ |
| 2026-11-03 23:25 | M2 | 登录链路编码完成：LemonNetwork（HTTP 封装）、LemonGuangya（设备码/轮询/刷新/探针）、LemonPersistence（Keychain/TokenStore）、SessionStore、二维码登录页 + 单测 | commit `ff60534`（本地） | 🟡 待 CI |
| 2026-11-03 23:32 | M2 | CI 失败：包默认 macOS 10.13，`URLSession.data(for:)` 需 macOS 12+；已给所有本地包补 `platforms` | commit `ff60534` | ✅ 已修 |
| 2026-11-03 23:36 | M2 | **推送被 GitHub 403 拦截**：`You must verify your email address.`；尝试 API 提交同样 403（`At least one email address must be verified`） | `scripts/push-via-api.ps1` | 🔴 阻塞 |
| 2026-11-03 23:40 | M2 | Bangumi API 调研完成（1380 行）：20 个端点实测、剧集接口实为 `/v0/episodes?subject_id=`、`sort` 跨季续编号、无 PKCE 等结论 | [`docs/api/BANGUMI_API.md`](api/BANGUMI_API.md) | ✅ |
| 2026-11-03 23:50 | M2 | 用户验证 GitHub 邮箱，推送恢复 | — | ✅ |
| 2026-11-03 23:52 | M2 | 积压提交一次性推送成功（`d7fecd3..d55feb9`）：登录 + 目录浏览 | GitHub | ✅ |
| 2026-11-03 23:55 | M2 | 目录浏览实现：FileModels/FileKind、listFiles（code 信封）、BrowseViewModel（分页/面包屑/排序）、BrowseView（空态/错误/重试/下拉刷新）、列表解码单测 | `Packages/LemonGuangya/Sources/Files/**`、`Features/Browse/**` | ✅ |
| 2026-11-04 00:05 | M2 | 本地搜索（T-207）与安装/回归文档；CI 因 macOS 容量连续排队/取消 | `docs/INSTALL.md`、`docs/qa/REGRESSION.md` | ✅ |
| 2026-11-04 00:10 | M4 | 字幕解析层落地：SRT/VTT/ASS 解析、GB18030/BIG5 编码识别、同名匹配（集号/语言/格式）+ 单测 | `Packages/LemonSubtitle/**` | ✅ |
| 2026-11-04 00:18 | 基建 | **WSL 安装 Swift 6.0.3**，建立本地纯逻辑测试通道（`scripts/wsl-test.sh`），绕开 macOS 队列 | `scripts/wsl-test.sh` | ✅ |
| 2026-11-04 00:22 | 基建 | 本地测试暴露并修复 6 个真实问题：Package.swift BOM 导致 SwiftPM 回退 tools 3.1、`waitsForConnectivity` Linux 不可写、regex lookbehind 不支持、`range(of:)` 误用、UTF-16 BOM 未剥离、zh/tw 语言拆分 | 4 个包源码 | ✅ |
| 2026-11-04 00:25 | 基建 | 4 个纯逻辑包 **36 个测试全绿**（1 skipped），推送 `9553f41`，CI 重新排队 | GitHub | 🟡 |
| 2026-11-04 00:40 | 基建 | CI 架构调整：**单测跑 Linux 容器（41s），macOS 只做 build+archive**；`macos-latest` arm64 队列不可用后切 `macos-26-intel` | `.github/workflows/build.yml` | ✅ |
| 2026-11-04 00:45 | M2 | **CI 全绿**：test 41s + build 5m20s，产出 `LemonPlayer-unsigned-ipa`（168KB） | run `41662857687` | ✅ |
| 2026-11-04 00:50 | M3 | 直链 API 完成：`PlaybackLink`（signedURL→downloadUrl 空串回退、Referer/UA 头）+ 单测 5 个；本地 18 用例通过 | `Packages/LemonGuangya/Sources/Files/PlaybackLink.swift` | ✅ |
| 2026-11-04 00:58 | M3 | `PlaybackEngine` 抽象 + Mock 引擎 + 4 个 Swift Testing 用例；CI 增加 LemonPlayback 包；**CI 全绿**（run 41665500144） | `Packages/LemonPlayback/**` | ✅ |
| 2026-11-04 01:02 | M3 | **MobileVLCKit 3.7.5 接入成功**：Podfile、VLCKitEngine（drawable/状态/轨道）、播放页；CI 修 3 轮（API 形态、@MainActor 工厂、ENABLE_USER_SCRIPT_SANDBOXING）后全绿，IPA 17MB | `Podfile`、`Sources/LemonPlayer/Playback/**` | ✅ |
| 2026-11-04 01:06 | M4 | 外挂字幕自动匹配打通：同目录列字幕 → SubtitleMatcher → 下载 → GBK/UTF-8 识别转码 → 注入 VLCKit；播放页字幕菜单 | `PlayerViewModel`、`PlayerView` | ✅ |
| 2026-11-04 01:09 | M3 | 后台音频（AVAudioSession）+ 锁屏/控制中心（Now Playing + 远程命令）+ 双击 ±10s + 音轨菜单；CI 全绿（run 41670556204） | `NowPlayingController`、`PlayerView` | ✅ |
| 2026-11-04 01:14 | M3/M4 | 断点续播（UserDefaults 进度存储，重进跳转/每 5s 落盘）、字幕延迟 ±0.1s（SRT 重序列化 / ASS 仅改时间戳）、直链失效自动重取（刷新 token + seek 回原位置）；本地 49 用例通过 | `PlaybackProgressStore`、`SubtitleSerializer`、`PlayerViewModel` | ✅ |
| 2026-11-04 01:35 | M4 | **SRT/VTT 自绘字幕 + 样式面板**：字号/颜色/描边/背景/底边距实时生效；副字幕（双语）叠加；按文件记忆主/副字幕与偏移；SubtitleTimeline 二分查询 + 4 个测试；CI 全绿（run 41675119995） | `SubtitleOverlayView`、`SubtitleStyle`、`SubtitlePreferenceStore` | ✅ |
| 2026-11-04 01:50 | M3 | 上下滑亮度（左半屏）/系统音量（右半屏，MPVolumeView）+ HUD；全屏按钮（隐藏导航/状态栏 + iOS 16 锁横屏）；CI 全绿（run 41676751997） | `SystemControls.swift`、`PlayerView` | ✅ |
| 2026-11-04 01:55 | M5 | `MediaNameParser`（字幕组标签/年份/季集/中文季集/分辨率）+ 5 测试；`BangumiClient`（搜索/详情/剧集、可识别 UA、1 req/s 限流）+ 4 解码测试；本地 9 用例通过；CI 全绿（run 41678210911） | `Packages/LemonMedia/**` | ✅ |
| 2026-11-04 02:05 | M5 | 媒体库闭环：`listAllVideos`（全盘聚合）→ `LibraryScraper` 分组/匹配（4 测试）→ JSON 缓存 → 海报墙/详情页/剧集播放；CI 全绿（run 41679904726） | `LibraryScraper`、`LibraryView`、`LibraryStore` | ✅ |
| 2026-11-04 02:12 | M5 | 剧集自动连播：播放器支持队列，`didFinish` 触发下一集；CI 全绿（run 41680910410） | `PlayerView`、`PlayerViewModel` | ✅ |
| 2026-11-04 02:25 | M5/M6 | 继续观看（PlaybackProgress 带文件名/父目录，媒体库首页横向卡片续播）+ 下载状态机（DownloadRecord/StateMachine，5 测试）；修 import 后 CI 全绿（run 41683693270） | `LibraryView`、`LemonDownloads/**` | ✅ |
| 2026-11-04 02:40 | M6 | 下载链路打通：`DownloadManager`（下载/暂停/恢复/取消/删除、resumeData、JSON 持久化、进度流）、下载 Tab 与列表、网盘长按下载、**已下载优先本地播放**；CI 修 3 轮（FoundationNetworking、actor init、闭包捕获）后全绿（run 41687530160） | `LemonDownloads/**`、`Features/Downloads/**` | ✅ |
| 2026-11-04 02:55 | M7 | 设置页（存储容量/清理、字幕样式只读、关于）、许可页、隐私清单、Release 工作流、版本 1.0.0；CI 全绿（run 41688648799） | `Features/Settings/**`、`release.yml` | ✅ |
| 2026-11-04 03:05 | M7 | **Release 流水线实测通过**：打 tag `v1.0.0-rc1` → 构建未签名 IPA（17.3MB）+ SHA256 → GitHub Release（prerelease） | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc1 | ✅ |
| 2026-11-04 03:12 | M7 | 诊断日志（800 条环形缓冲、Bearer/签名参数脱敏、导出分享）+ 字幕样式实时预览；CI 全绿（run 41690872942） | `DiagnosticsCenter`、`DiagnosticsView` | ✅ |
| 2026-11-04 03:20 | M2 | **真机联调 bug**：扫码后显示网络异常、刷新又要求重扫（循环）。根因判断：切到光鸭 App 时本 App 挂起，回来后首个请求因 `waitsForConnectivity=false` 立即失败；设备码仅 120s 有效，过期即需重扫 | — | 🟡 |
| 2026-11-04 03:28 | M2 | 修复：`waitsForConnectivity=true`（Darwin）；轮询网络错误指数退避重试（≥6 次才失败）；设备码过期自动换码（≤3 次）；回前台自动重试；Keychain 写入失败内存兜底；登录全流程写诊断日志 | `LoginViewModel`、`SessionStore`、`HTTPClient` | ✅ |
| 2026-11-04 03:32 | M7 | 发布 `v1.0.0-rc2`（登录循环修复 + 诊断日志 + 字幕预览） | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc2 | ✅ |
| 2026-11-04 03:45 | M2 | 登录兜底与可观测：Token 直登（JWT 校验 + `/user/me` 探测）、轮询次数/重试状态展示、失败页显示最近错误；CI 全绿（run 41695454877） | `Features/Login/**`、`SessionStore` | ✅ |
| 2026-11-04 03:50 | M7 | 发布 `v1.0.0-rc3`（Token 直登 + 轮询可视化） | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc3 | ✅ |
| 2026-11-04 04:00 | M2/M5 | 登录第三通道：设备码可复制 + 「浏览器打开授权页」（扫码不生效时手动授权）；TMDB 客户端（搜索/海报/年份）+ 设置页填 Key + 媒体库兜底匹配；本地 LemonMedia 15 用例通过 | `TMDBClient`、`LoginView`、`LibraryViewModel` | ✅ |
| 2026-11-04 04:10 | M6 | **后台下载**：DownloadManager 改 background URLSession（`sessionSendsLaunchEvents`）；resumeData 持久化（ResumeData 目录）支持重启续传；AppDelegate 接住 `handleEventsForBackgroundURLSession` completionHandler；本地 LemonDownloads 5 用例通过 | `LemonDownloads/**`、`AppDelegate` | ✅ |
| 2026-11-04 04:20 | M7 | 可用性：设置页「测试光鸭 API 连通性」（无效 token 探测 401）、URLCache 海报缓存（64MB/512MB）、播放器无障碍标签、字幕样式面板实时预览 | `SettingsView`、`PlayerView`、`LemonPlayerApp` | ✅ |
| 2026-11-04 04:35 | M7 | 发布 `v1.0.0-rc6`（网络自检/缓存/无障碍）；CI 构建成功、artifact 上传因 GitHub 服务超时重试失败，Release 上传正常 | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc6 | ✅ |
| 2026-11-04 04:45 | M5/M6 | 媒体库匹配缓存（30 天/未命中 7 天，扫描不再重复打 Bangumi）；下载容量上限（2/5/10/20GB）超限自动清理最久未用；本地 Downloads/Media 测试全绿 | `LibraryMatchCache`、`DownloadManager.enforceStorageLimit` | ✅ |
| 2026-11-04 05:00 | M7 | 新增模拟器 UI 冒烟测试（XcodeGen `bundle.ui-testing` + LaunchSmokeTests）；headless Intel runner 模拟器引导不稳定，改为手动 workflow_dispatch 独立 job，常规流水线保持快绿 | `Tests/LemonPlayerUITests/**`、`build.yml` | ✅ |
| 2026-11-04 05:05 | M7 | 发布 `v1.0.0-rc8`（匹配缓存/容量上限/UI 测试工程） | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc8 | ✅ |
| 2026-11-04 05:20 | M7 | 交付文档定稿：`docs/DELIVERY.md`（功能对照/安装/已知限制/验证状态）；ADR-015~017（后台下载/TMDB 兜底/测试分层）；README 与 ARCHITECTURE as-built 更新 | `docs/DELIVERY.md`、`docs/DECISIONS.md`、`README.md` | ✅ |
| 2026-11-04 21:20 | M7 | **双内核播放**：`AVPlayerEngine`（MP4/MOV/M4V→AVPlayer，原生 PiP + AirPlay 路由）；MKV 仍走 VLCKit；协议加 `supportsNativeASS`（AVPlayer 下 ASS 降级自绘）；播放器新增 PiP/AirPlay 控件 | `AVPlayerEngine.swift`、`PlaybackEngineFactory` | ✅ |
| 2026-11-04 21:40 | M7 | 发布 `v1.0.0-rc9`（双内核）；首跑 Release 上传因 api.github.com 超时失败，rerun failed 后成功 | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc9 | ✅ |
| 2026-11-04 22:10 | M4/M7 | **ASS 自定义字体导入**：`SubtitleFontStore` + VLCKit `:sub-fonts-dir`；播放页字幕菜单 fileImporter（ttf/otf 多选），设置页显示/清除；发布 `v1.0.0-rc10` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc10 | ✅ |
| 2026-11-04 22:35 | M5/M7 | 匹配缓存迁入 `LemonMedia`（可测试）：修正"未命中缓存仍重复请求"缺陷（`.miss` 短路）；新增 6 个测试；设置页新增「测试扫码授权接口」；发布 `v1.0.0-rc11` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc11 | ✅ |
| 2026-11-04 22:50 | M5/M7 | 扫描进度（已完成/总数）与取消按钮；字幕 overlay 跟随系统字号（≤1.5x）；发布 `v1.0.0-rc12` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc12 | ✅ |
| 2026-11-04 23:05 | M7 | **演示播放**（无需登录）：Apple HLS 样例 + 内嵌 SRT + AVPlayer 内核，验证播放/字幕/PiP/AirPlay；发布 `v1.0.0-rc13` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc13 | ✅ |
| 2026-11-04 23:20 | M7 | **iPad 媒体库分栏**：`NavigationSplitView`（侧栏继续观看/番剧，右侧详情或播放）；手机保持单栏；发布 `v1.0.0-rc14` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc14 | ✅ |
| 2026-11-04 23:35 | M2 | 登录失败页内嵌自动自检（设备码接口 + API 连通性）+ 一键复制诊断；发布 `v1.0.0-rc15` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc15 | ✅ |
| 2026-11-04 23:50 | M7 | App 图标：1024 柠檬渐变 + 播放三角 + 字幕条，Asset Catalog 接入（IPA 17.7MB）；发布 `v1.0.0-rc16` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc16 | ✅ |
| 2026-11-05 00:10 | M7 | 诊断导出附版本/机型/系统信息 + 「复制诊断摘要」；手动触发 UI 测试 job 仍卡在模拟器引导（headless Intel 限制，已记录）；发布 `v1.0.0-rc17` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc17 | ✅ |
| 2026-11-05 01:15 | M2 | **设备码链路复核（WSL 实测）**：device/code 200（120s/2s）、轮询 400 `authorization_pending`(4050)；发现 account 域名不承载 web 授权页（404）、api 域名 410。登录页新增「改用网页域名打开」兜底；发布 `v1.0.0-rc18` | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0-rc18 | ✅ |
| 2026-11-05 01:40 | M2 | **Token 直登升级**：结果类型化（格式/401/其他原因分别提示）、从剪贴板粘贴、内置取 token 五步说明；发布 `v1.0.0-rc19` | Release `v1.0.0-rc19` | ✅ |
| 2026-11-05 10:30 | M2/M7 | 登录页底部「无需登录，先体验播放器」直达演示播放；失败态并列「改用 Token 登录 / 复制诊断信息」；发布 `v1.0.0-rc20` | Release `v1.0.0-rc20` | ✅ |
| 2026-11-05 19:00 | M2 | **发现并接入账号密码登录**：`POST /v1/auth/signin`（username/password，4022 映射错误）；TokenBundle 宽容解析；登录页新增主入口；LemonGuangya 21 用例；发布 `v1.0.0-rc21` | Release `v1.0.0-rc21` | ✅ |
| 2026-11-05 19:20 | M2 | 登录容错：`/user/me` 探针失败不再阻断（token 仍落库）；signin 成功日志记录 token 长度/refresh 有无；发布 `v1.0.0-rc22` | Release `v1.0.0-rc22` | ✅ |
| 2026-11-05 19:35 | 发布 | 发布前自检：7 包 **86 用例全绿**（1 skipped）；DELIVERY/REGRESSION/README 状态对齐 rc22，准备 v1.0.0 冻结 | `docs/**` | ✅ |
| 2026-11-05 20:05 | 发布 | 后台下载会话冷启动恢复修复；CI 全绿后打 **`v1.0.0` 正式版**（非预发布，IPA 17.7MB + SHA256） | https://github.com/2744317644/LemonPlayer/releases/tag/v1.0.0 | ✅ |
| 2026-11-05 20:40 | 收口 | **目标收口**：v1.0.0 交付完成；安全/隐私审查通过；遗留 P2（MKV PiP/AirPlay）进入 v1.1 候选，不阻塞交付 | `docs/DELIVERY.md` | ✅ |
| 2026-11-05 22:10 | M2 | **登录问题定位**（用户真机反馈）：官网 SDK signIn 必带 `x-captcha-token`（风控验证码），纯 API 密码登录无法通过；官网域名实为 `guangyapan.com`（此前兜底误写 `guangyupan.com` → nginx 404）；真实登录路由为 `/oauth/login` | `docs/api/GUANGYA_API.md` | ✅ |
| 2026-11-05 22:30 | M2/M7 | 新增 **App 内网页登录**：WKWebView 打开 `/oauth/login`，用户完成手机验证码/密码登录后，轮询 localStorage `credentials_*` 自动抓 token；CI 模拟器实测页面加载成功（欢迎登录光鸭云盘 / 获取验证码 / 2 输入框），截图归档 `docs/screenshots/ui/` | `WebLoginView.swift`、`ui-preview.yml` | ✅ |
| 2026-11-05 23:00 | M2 | 按用户反馈**精简登录页**：只保留扫码 / 网页登录 / 账号密码登录；去掉授权页、Token、演示入口与轮询文案；**点击二维码即刷新**；移除失败时自动自检；版本 1.0.2 | `LoginView.swift` | ✅ |
| 2026-11-06 00:05 | M2 | **文件接口路径修正**：官方网页用 `/userres/v1/file/get_file_list` 与 `/userres/v1/get_res_download_url`，旧 `nd.bizuserres.s` 前缀返回非 JSON（用户看到的「响应解析失败」）；新增设置页调试区：复制 access_token + 测试根目录文件接口 | `GuangyaFileService`、`SettingsView` | ✅ |

---

## 4. 关键指标跟踪（每个里程碑结束更新）

| 指标 | 目标 | 当前值 | 上次测量 |
|---|---|---|---|
| 冷启动耗时 | < 2.0s | — | — |
| 1GB MKV 起播 | < 3.0s | — | — |
| seek 响应 | < 1.5s | — | — |
| 单测覆盖率（纯逻辑） | ≥ 80% | — | — |
| IPA 体积 | < 300MB | — | — |
| CI 成功率 | ≥ 95% | — | — |
| P0 需求完成率 | 100% | 0%（M0 文档阶段） | 2026-11-03 |

---

## 5. 决策与变更记录

| 日期 | 编号 | 内容 | 原因 | 影响 |
|---|---|---|---|---|
| 2026-11-03 | CHG-001 | 项目范围由"通用 Swift 播放器"收敛为"iOS 端直连光鸭云盘" | 用户确认平台与接入方式 | 无需 WebDAV 服务端；API 客户端成为核心模块 |
| 2026-11-03 | CHG-002 | 播放内核从"纯 AVPlayer"改为"FFmpeg 系内核（MPVKit/VLCKit）" | 用户要求支持 MKV 全格式 | 引入二进制依赖；ASS 渲染依赖 libass；体积与许可风险上升 |
| 2026-11-03 | CHG-003 | 构建验证改为 GitHub Actions（macos-26 + Xcode 26） | 开发机为 Windows，无 Xcode | CI 成为唯一编译真相源；小步提交策略 |
| 2026-11-03 | CHG-004 | 发布 v1 不含在线字幕搜索 | 用户未选；合规/稳定性风险 | 字幕来源限定本地 + 网盘文件 |

---

## 6. 里程碑复盘

> 每个里程碑结束时填写：做对了什么 / 做错了什么 / 下次怎么改。

### M0（进行中）
- **做对了**：先固定文档与编号体系，再动手写码；并行调研避免串行等待。
- **待观察**：调研结论是否足以支撑架构文档；仓库托管方式尚未确认。

---

## 7. 下一次会话的入口清单

1. 读 `docs/PROGRESS.md`（本文件）第 1、3 节 → 知道现在在哪。
2. 读 `docs/TASKS.md` 的 Doing / Ready 列 → 知道接下来做什么。
3. 读 `docs/GOALS.md` 当前里程碑的验收标准 → 知道做到什么程度算完成。
4. 读 `docs/DECISIONS.md` → 知道哪些方案已定、不要再讨论。

| 2026-11-06 00:20 | M2/M3 | **真实 token 实测通过**：列表 200（根目录 4 项）、子目录 200、直链 200（signedURL，CDN Range 206 可播）；修复两处解码：路径改 `/userres/v1`、成功响应无 `code` 需可选；Referer 改 www.guangyapan.com；图标改为 B 站粉播放电视（白底） | `GuangyaFileService`、`PlaybackLink`、`AppIcon` | ✅ |

| 2026-11-06 18:40 | M2/M5 | 仓库转 **public**（Actions 免费）；媒体库聚合改 `resType:1` + 递归兜底；Referer 域名修正；完成代码 review 并输出 `docs/qa/CODE_REVIEW.md`；全包 89 用例通过 | `docs/qa/CODE_REVIEW.md` | ✅ |

| 2026-11-06 18:55 | M7 | 仓库 public 后免费 runner 生效；v1.0.3 发布（文件接口/Referer/媒体库聚合/登录页精简/新图标/调试入口）；代码 review 归档 | Release `v1.0.3` | ✅ |

| 2026-11-06 22:30 | M3/M4 | 用户反馈修复：播放页隐藏 TabBar/导航栏/状态栏，控制层改 VidHub 风格（顶部标题/返回/投屏，中央播放，底部时间轴+快进快退+倍速/音轨/字幕/样式，3 秒自动隐藏）；字幕下载加 Accept/Range 容错并回传 HTTP 状态；版本 1.0.4 | Release `v1.0.4` | ✅ |

| 2026-11-06 23:50 | M5 | **目录感知刮削**：最底层目录为番剧、Fonts/OP/ED/SPs/季/画质目录向上取父目录、同名合并；TitleMatcher 季数+相似度匹配、非番剧跳过；开发者 API 签名列盘（1163 目录/20 部番剧实测，约会大作战三季精确匹配）；本地演练脚本 + docs/SCRAPING.md；发布 v1.0.5 | Release `v1.0.5` | ✅ |

| 2026-11-06 00:10 | M3/M4 | 播放器交互 7 项修复：默认横屏+退出恢复竖屏、暂停按钮状态/点击失效、左边缘滑动返回、底部按钮居中、续播提示加粗放大并 4 秒消失、退后台自动暂停、VLCKit 字幕热挂（等待可播放+enforce+自动选轨）；发布 v1.0.6 | Release `v1.0.6` | ✅ |

| 2026-11-06 00:50 | M3/M4 | 播放器交互二次重构：菜单改右侧面板、字幕设置仅字号/边距、双击播放暂停、自定义进度条点击/拖动跳转（高优先级手势+seek 防回弹）、永久横屏（回前台重锁）、去字幕状态文案、挂字幕前清理旧轨；发布 v1.0.8 | Release `v1.0.8` | ✅ |

| 2026-11-06 01:20 | M3/M4 | 修复系统「竖屏锁定」下播放器无法横屏（AppDelegate supportedInterfaceOrientationsFor + 单一方向遮罩）；播放器动画/手势 review：单击/双击 ExclusiveGesture、控制层/面板/HUD 统一 ease 动画、面板打开暂停自动隐藏、移除死代码、seek 即时反馈、VLC 字幕选轨重试；发布 v1.0.9 | Release `v1.0.9` | ✅ |

| 2026-11-06 22:05 | M4/M5 | 播放器对齐 VidHub（双击左/中/右、左右滑动、左侧锁屏/选集、暂停才显示中央按钮、标题居中）；刮削排除 NCOP/NCED/OP/ED/SP 文件、接入 Bangumi 中文分集标题（ep 优先）；真实网盘验证 17 部/141 集、附属文件 0；发布 v1.1.0 | Release `v1.1.0` | ✅ |

| 2026-11-07 22:35 | Step1 | 地基 M1-M3：LemonError 统一错误、HTTP 重试/配置/限流/UA、Bangumi 接入 RateLimiter、诊断页筛选、错误日志落点；测试 109+（Core 6/Network 9）；CI 待验证 | — | 🔄 |

| 2026-11-07 22:55 | Step2 | 登录 A2：authorized 401/117 自动刷新重登（浏览/媒体库/播放/设置全接入）、冷启动网络异常可重试、Web 登录重新加载、账号密码风控提示；测试 112（1 skipped）；已发布 v1.2.0（IPA 17,550,614 B） | Release `v1.2.0` | ✅ |

| 2026-11-07 23:40 | Step3 | 网盘浏览：骨架屏/空态/失败重试、同目录视频队列进播放器（选集）、失败写诊断；CI 绿 | — | ✅ |

| 2026-11-08 00:05 | Step4 | 播放内核：PlaybackState 辅助属性、seekSafe 夹取、seek 偏差日志、缓冲转圈、字幕挂载失败诊断；测试 114；已发布 v1.3.0（含 Step3+4，IPA 17,556,284 B） | Release `v1.3.0` | ✅ |

| 2026-11-08 00:40 | Step5 | 播放器 UI：更多面板、双击快进/快退 HUD、中央按钮动画；-playerDemo 直达真实播放器 UI，UI 测试截图更新（控制层/更多面板）；已发布 v1.4.0（IPA 17,563,423 B） | Release `v1.4.0` | ✅ |

| 2026-11-08 01:10 | Step6 | 字幕 A5+M6：语言偏好排序、面板当前字幕/重新匹配/字体数量、字体导入提示、UI 截图字幕设置面板；已发布 v1.5.0（IPA 17,564,735 B） | Release `v1.5.0` | ✅ |

| 2026-11-08 01:55 | Step7 | 刮削/媒体库：清空媒体库+匹配缓存、上次扫描时间、匹配缓存 clear()（+1 测试）；真实脚本验证 NCOP/NCED=0、141 集分集标题；已发布 v1.6.0（IPA 17,572,350 B） | Release `v1.6.0` | ✅ |

| 2026-11-08 02:20 | Step8 | 下载：完成项播放入口、取消竞态修复、重复入队防抖、DownloadStore 持久化测试（+2）；已发布 v1.7.0（IPA 17,577,138 B） | Release `v1.7.0` | ✅ |

| 2026-11-08 02:45 | Step9 | 设置/诊断/稳定性：AppMetrics 启动耗时/内存、诊断概览与复制最近错误、网络缓存大小与清除；已发布 v1.8.0（IPA 17,582,059 B） | Release `v1.8.0` | ✅ |

| 2026-11-08 03:10 | Step10 | 回归/发布：回归清单重写（自动 A-01~A-06 + 真机 J-01~J-06）、DELIVERY v2.0.0、回归发现记录；已发布 v2.0.0（IPA 17,582,055 B） | Release `v2.0.0` | ✅ |

| 2026-11-08 03:15 | Step10 | 最终测试：7 包 122 用例（1 skipped）全绿（Core 11 / Network 9 / Guangya 27 / Media 35 / Subtitle 27 / Playback 6 / Downloads 7） | — | ✅ |

| 2026-11-08 03:40 | Step10 | **v2.0.0 Release 完成**：tag 已推送，Release 附 IPA 17,582,055 B + SHA256；Step 0–10 全部交付 | Release `v2.0.0` | ✅ |

| 2026-11-07 17:25 | 修复 | 用户反馈三项：①文件页骨架黑块→浅灰骨架并去掉 redacted；②点底部按钮视频瞬间放大→视频层禁用隐式动画、面板开合不再 withAnimation；③播放中一直转圈→缓冲状态结合时间推进判断，画面在走就不显示 | 已发布 v2.0.1（IPA 17,582,783 B） | ✅ |

| 2026-12-15 | M5 | **T-505 手动纠错 + T-508 海报磁盘缓存**：`LibraryMatchCache` 新增 `storeOverride/removeOverride/hasOverride`（手动纠正永不过期、不参与淘汰，兼容旧缓存文件）；`LibrarySeries` 新增 `sourceTitle`，`LibraryScraper.applying` 重建系列；详情页「⋯ → 纠正匹配」搜索 Bangumi（防抖 400ms）并应用，可「恢复自动匹配」；新增 `PosterCache` + `PosterImage`（内存→磁盘→网络，200MB 按最旧淘汰）替代 AsyncImage；设置页新增海报缓存大小与清除。测试 +15（LemonMedia 35→50），7 包 137 用例在 Linux Swift 6.0.3 本地全绿 | `Packages/LemonMedia/**`、`Features/Library/**`、`Common/PosterImage.swift` | ✅ 单测通过 · App 构建待 CI |

| 2026-12-15 | UX | **界面与体验打磨（借鉴 Infuse / VidHub / Files）**：登录页增加 App 图标品牌区、二维码卡片与过期遮罩、120 秒有效期倒计时（`LoginViewModel.codeExpiresAt`）；媒体库改为大标题 + 分区标题，海报卡片加阴影与按压缩放，无海报时按标题首字生成渐变占位，继续观看卡片显示剩余时间，扫描改为确定性进度条（`LibraryViewModel.scanProgress`）；网盘列表改为圆角着色文件图标 + 「格式 · 大小 · 时间」元信息，新增右滑下载；下载页增加文件图标、状态圆点与图标化操作按钮；设置页存储/关于分区加图标。UI 测试依赖的文案（登录标题、扫码提示、两个登录按钮）保持不变 | `Features/Login/**`、`Features/Library/**`、`Features/Browse/**`、`Features/Downloads/**`、`Features/Settings/**`、`Common/{AppIcon,FileIconView,PosterPlaceholder,PressScaleButtonStyle}.swift` | ✅ CI 模拟器构建通过 |

| 2026-12-15 | 发布 | 推送 main 并修复 CI 编译错误（`PosterImage` 中 `??` 右侧不能放 async 调用）；提交人改为 GitHub 账号；版本升 **2.1.0（build 20）**，打 tag `v2.1.0` 触发 release 工作流 | Release `v2.1.0`（IPA 17,649,849 B + SHA256，CI 全绿） | ✅ |

| 2026-12-15 | 修复 | **播放页点「字幕」按钮画面放大**：根因是字幕面板高度超过横屏可用高度（屏幕 − 132 底部留白），把 ZStack 撑高、视频层随之放大。改为 `GeometryReader` 限制面板最大高度，`ViewThatFits` 在内容放不下时切换为内部滚动（短面板保持原样）；版本 2.1.1（build 21），tag `v2.1.1` | `Features/Player/PlayerView.swift`、Release `v2.1.1` | ✅ |

| 2026-12-15 | Review | **全盘代码审查**（播放/下载/登录/浏览/媒体库/网络/字幕，5 个方向并行审查后逐条核对）：修复 2 个数据丢失问题和 31 项功能缺陷，详见 `docs/qa/CODE_REVIEW.md`；遗留 8 项待决策。测试 +4（141 用例，Linux 全绿）。App 图标重绘（满铺背景 + 深色/着色变体）；版本 2.1.2（build 22），tag `v2.1.2` | `docs/qa/CODE_REVIEW.md`、Release `v2.1.2`（CI 全绿） | ✅ |

| 2026-12-15 | 修复 | **播放页面板无法关闭**：控制层的全屏渐变背景参与点击，控制层可见时视频区域的单击到不了手势层，而关闭面板的逻辑正在手势层；打开面板又取消了自动隐藏，于是面板一直停留。改为背景不参与点击，并支持再点一次同一按钮收起；版本 2.1.3（build 23），tag `v2.1.3` | `Features/Player/PlayerView.swift`、Release `v2.1.3`（CI 全绿） | ✅ |

| 2026-12-15 | M5 | **媒体库扫描规则与手动隐藏**：① 目录下已有视频时不再进入其子目录（`GuangyaFileService.subfoldersToScan`，+1 测试），避免特典映像被扫成剧集；② 可在详情页/长按海报「从媒体库隐藏」，按分组 key 持久化，重扫后仍隐藏，新增「已隐藏的番剧」列表可恢复（`LibraryViewModel.hide/unhide/unhideAll`、`HiddenSeriesListView`）。版本 2.2.0（build 24），tag `v2.2.0` | `GuangyaFileService.swift`、`Features/Library/**`、Release `v2.2.0`（CI 全绿） | ✅ |

| 2026-12-15 | M5 | 媒体库长按海报直接提供「纠正匹配」「从媒体库隐藏」（iPhone 海报墙与 iPad 侧栏列表），纠正匹配以 `.sheet(item:)` 从列表页直接弹出；版本 2.2.1（build 25），tag `v2.2.1` | `Features/Library/LibraryView.swift`、`LibrarySplitView.swift`、Release `v2.2.1`（CI 全绿） | ✅ |

| 2026-12-15 | 修复 | **媒体库海报大小不一致**：封面长宽比不同时按 `.fit` 渲染会在卡片里留下大小不一的空白。`PosterImage` 的 fill 模式改为「透明底 + 叠加铺满图」，尺寸完全由父视图决定并裁掉溢出；海报墙、详情页、纠正匹配列表、已隐藏列表统一按 2:3 铺满。版本 2.2.2（build 26），tag `v2.2.2` | `Common/PosterImage.swift`、`Features/Library/**`、Release `v2.2.2`（CI 全绿） | ✅ |

| 2026-12-15 | M5 | **媒体库跳转网盘目录**：长按海报与详情页「⋯」菜单新增「在网盘中查看」，`AppNavigator`（Tab 选中 + 目标目录）切到网盘页并由 `BrowseViewModel.navigate` 打开目录（面包屑按「根目录 → 番剧目录」展示）；`LibrarySeries` 新增 `seriesFolderID`（旧缓存回退到第一集所在目录）。版本 2.3.0（build 27），tag `v2.3.0` | `App/RootView.swift`、`Features/Browse/**`、`Features/Library/**`、Release `v2.3.0`（CI 全绿） | ✅ |

| 2026-12-15 | 修复 | **海报墙同一行卡片错位**：标题单行/双行导致卡片高度不同，LazyVGrid 默认垂直居中使海报不在同一水平线上。标题改为固定占两行（`lineLimit(2, reservesSpace: true)`），网格单元顶部对齐；版本 2.3.1（build 28），tag `v2.3.1` | `Features/Library/LibraryView.swift`、Release `v2.3.1`（CI 全绿） | ✅ |

| 2026-12-15 | 修复 | **部分番剧从媒体库消失**：v2.2.0 的扫描规则「目录里已有视频就跳过全部子目录」把放在子目录里的番剧（同一目录下的另一部番剧、第二季、OVA）也跳过了。改为只跳过附属子目录（`isNoiseFolder` / `isQualityFolder` 判断目录名），其他子目录照常扫描（`listAllMedia(isExtrasFolder:)`）；版本 2.3.2（build 29），tag `v2.3.2` | `GuangyaFileService.swift`、`LibraryViewModel.swift`、Release `v2.3.2`（CI 全绿） | ✅ |

| 2026-12-15 | 修复 | **「映像」不再单独作为附属目录依据**：剧场版常以「剧场版 ○○ 映像」命名，之前被 `isNoiseFolder` 判为特典目录而漏扫。改为弱关键词：只有同一名称里还有附属词（OP/ED/特典…）时才算附属目录（`OP映像`、`特典映像` 仍排除）；版本 2.3.3（build 30），tag `v2.3.3` | `SeriesFolderResolver.swift`、Release `v2.3.3`（CI 全绿） | ✅ |

| 2026-12-15 | M5 | **按真实网盘目录校准媒体库规则**（只读列出约 210 个目录/440 个视频，用 App 同一套 Swift 规则离线演练）：① 已有视频的目录下只有发布目录/季目录才扫描（`SeriesFolderResolver.isSeparateRelease`），`谈话`、`吉他英雄之路` 等附属子目录不再成为独立番剧；② 标题候选评分排除「01-12TV全集+OAD+特典映像」这类发行信息；③ 集号支持 `EP.01` 开头与 `[11.5]`。测试 +4（145 用例）；版本 2.4.0（build 31），tag `v2.4.0` | `SeriesFolderResolver.swift`、`MediaNameParser.swift`、Release `v2.4.0`（CI 全绿） | ✅ |

| 2026-12-15 | M5/M2 | **SP 规则与网盘长文件名**：① `isNoiseFile` 不再按文件名里的 SP 排除（特别篇正片），只保留目录名层面的 SP 排除（+1 测试）；② 网盘列表文件名由单行截断改为最多 3 行换行显示。版本 2.4.1（build 32），tag `v2.4.1` | `SeriesFolderResolver.swift`、`BrowseView.swift`、Release `v2.4.1`（CI 全绿） | ✅ |

| 2026-12-15 | A3 | **网盘页三项体验**：① 进入目录时用 `ProgressView` 转圈，替换掉先显示骨架行再刷新的做法（移除 `SkeletonRow`）；② 新增左边缘右滑返回上一级（`swipeBackGesture`，目录切换无页面转场所以系统手势不生效）；③ `.searchable` 改为常驻在列表上方的搜索框（带清除按钮）。版本 2.5.0（build 33），tag `v2.5.0` | `Features/Browse/BrowseView.swift`、Release `v2.5.0`（CI 全绿） | ✅ |

| 2026-12-15 | UX | **同类体验问题清理**：网盘页加入下载/点击不支持的文件类型改为底部提示（原来没有任何反馈，`download` 失败会写诊断日志）；搜索时滚动列表自动收起键盘；媒体库海报墙支持下拉重新扫描 | `Features/Browse/**`、`Features/Library/LibraryView.swift` | ✅ |
| 2026-12-17 | A3/M3/M4/M5/M6 | **处理 v2.5.0 代码评审的全部 80 个条目**（`docs/qa/CODE_REVIEW_2026-12-16.md` 第 7 节逐条对照）：播放（切集重绑渲染视图、连播按集号、倍速与关闭字幕记忆、恢复播放后恢复字幕/音轨/倍速、MP4 音轨与内嵌字幕、AVPlayer 失败回落 VLCKit、加载/失败返回按钮、锁屏 ±10 秒与切集命令、音频中断恢复、播完卡片、进度条预览、亮度恢复）；网盘（面包屑、目录缓存与滚动位置、搜索取完全部分页、断网即时提示、翻页重试）；媒体库（扫描失败不清屏、清除缓存确认并保留纠正、剧集进度、继续观看进入队列、隐藏撤销、含 live 的标题可匹配、扁平目录拆分）；下载（直链过期自动重取、按入队时间排序、入队结果提示、容量上限确认、取消即移除）；登录（退出清网页会话、网页登录进度与失败提示、验证码提示、二维码临界补查）；设置（字幕样式全量可编辑、TMDB Key 可清除、危险操作确认、开发者模式）；数据按账号隔离（`AccountScope`）；包层单测 146 → 189。版本 2.6.0（build 34） | `Packages/**`、`Sources/LemonPlayer/**`、Release `v2.6.0`（CI 全绿） | ✅ |
| 2026-12-17 | A3/M6/M5 | **处理对 v2.6.0 的复核意见**（`CODE_REVIEW_2026-12-16.md` 第 8、9 节）：修复大屏 iPhone 上播放器呈现方式随旋转改变的问题（按设备类型判断，退出时按「是否锁定过横屏」恢复），iPad 默认允许四个方向；内嵌字幕显示语言名并记住选择；备用内核提示可见；AVPlayer 失败先重试再换内核；扫描失败目录可「仍要更新」；看完的记录保留并显示「已看」；换账号时下载记录随之切换，旧版下载只认领一次；无断点续传带上请求头。版本 2.6.1（build 35），单测 189 → 194 | `Packages/LemonDownloads/**`、`Packages/LemonPersistence/**`、`Sources/LemonPlayer/**`、Release `v2.6.1`（CI 全绿） | ✅ |
| 2026-12-17 | UI | **UI 设计评审四批改版**（`docs/design/UI_DESIGN_REVIEW.md`，处理记录见其第 5 节）：v2.7.0 主题（AccentColor 全局 tint、主按钮样式、Toast、三档圆角）；v2.8.0 媒体库（继续观看海报卡片、海报观看状态、缩放转场、排序、详情页大图头/简介/主按钮）；v2.9.0 播放器（按钮分层、下一集与倒计时、标题、缓冲进度、面板、字幕预览、手势、触感）；v2.10.0 其余页面（网盘结构化文件行与海报缩略图、下载状态胶囊与速度、登录页品牌区、设置页整理）。单测 194 → 196 | `Sources/LemonPlayer/**`、`Packages/LemonMedia/**`、`Packages/LemonPlayback/**`、Release `v2.7.0`–`v2.10.0`（CI 全绿） | ✅ |
| 2026-12-18 | UI | **处理第二轮 UI 设计评审**（`docs/design/UI_DESIGN_REVIEW_2026-12-18.md`，处理记录见其第 6 节，v2.11.0）：硬编码颜色全部改走主题色；缩略图统一为两档尺寸、类型图标等高；进度条、等宽数字统一；Tab 栏显示下载数量与扫描进度；网盘集数胶囊、文件夹行底色、搜索框材质；媒体库未看标记改为描边、详情页头部自适应小屏；播放页加载底图、浮层材质、标题自适应；下载空状态按钮；设置页缓存合并为一行。未做的三项（条款链接缺网址、iPad 网盘通栏、播放页工具按钮样式保留参考界面）记录在评审报告第 6 节 |
| 2026-12-18 | UX | **真机反馈与启动页设置**（v2.11.1–v2.12.0）：暂停时的播放按钮改为相对屏幕居中；底部控制区整体下移；去掉网盘文件夹行的淡黄色底色和媒体库海报的黄色描边；设置页新增「启动页」（网盘 / 媒体库，下次启动生效）；网盘「返回上一级」移到导航栏左上角 |
| 2026-12-18 | M3 | **滑动调整进度与播放设置**（v2.13.0）：播放页新增左右拖动调整进度（松手后跳转，拖动时显示秒数与目标时间）；亮度 / 音量的上下滑动扩大到整个画面；设置页新增「播放」一节，可开关自动连播、滑动调整进度、双击快退快进、长按倍速；番剧详情页按真机反馈去掉模糊的海报底图 |
| 2026-12-21 | UI | **番剧详情页头部重新设计**（v2.13.0 → v2.13.1）：先按真机反馈去掉模糊的海报底图，又被反馈太素；改为居中的清晰大海报，背景是从海报取平均色的纯色渐变（新增 `PosterColors.ambientColor`） |
