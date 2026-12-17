# 代码 Review 报告（v2.5.0，2026-12-16）— UI / UX / 逻辑缺陷

> 范围：`Sources/LemonPlayer/**`（App 层全部 34 个文件）+ `Packages/Lemon*`（8 个 SPM 包的源码）。
> 方法：逐文件静态审查 + 调用点追踪；**本轮只做审查，没有修改任何代码**。
> 处理结果：全部条目已在 **v2.6.0** 处理，逐条对照见「7. 处理结果」；对 v2.6.0 的独立复核意见见第 8 节，处理结果见「9. 复核意见的处理（v2.6.1）」。
> 未覆盖：`flutter_app/`（Flutter 跨端版，与本次 iOS/SwiftUI 审查无关）、CI 脚本。
> 说明：标注「需真机验证」的条目依赖系统行为推断，建议先在真机上复现再修。

---

## 0. 结论摘要

| 等级 | 数量 | 含义 |
|---|---|---|
| P1 高 | 8 | 影响核心流程（播放、登录、媒体库、下载），建议下个版本前修复 |
| P2 中 | 17 | 明显影响体验或产生错误结果 |
| P3 低 | 49 | 打磨项、边界情况、性能、死代码 |
| 文档不一致 | 6 | README / DELIVERY 的功能描述与实现不符 |

做得好的地方（保持）：排序/翻页用代号防止旧响应串扰；刷新 token 单飞；取消下载与完成回调同时到达的处理；删除任务用渲染快照换算 id；主要按钮都带 `accessibilityLabel`；空态统一用 `ContentUnavailableView`。

---

## 1. P1 — 高优先级

### 1.1 播放器内切换剧集后，新引擎没有绑定到渲染视图（需真机验证，疑似黑屏）
- 位置：`PlayerView.swift:372-387`（`surface`）、`VLCVideoSurface.swift:11-18`、`AVPlayerEngine.swift:161-172`
- 现象：`attachRenderSurface` / `attachPlayerLayer` 只在 `makeUIView` 里调用，`updateUIView` 是空实现。选集或自动连播时 `PlayerView.task(id: index)`（`PlayerView.swift:65-72`）把 `model` 换成新的 `PlayerViewModel`（新引擎），但 `PlayerContent` 与 surface 的视图身份不变，SwiftUI 只会调用 `updateUIView`，不会重新 `makeUIView`。
- 影响：第二个 MKV 只有声音没有画面（新 `VLCMediaPlayer.drawable` 为空）；第二个 MP4 画面停留在旧播放器的黑屏。
- 建议：给 surface 加 `.id(ObjectIdentifier(model.engine))`，或在 `updateUIView` 中比较 engine 并重新绑定。

### 1.2 网盘页的播放队列沿用列表排序，自动连播顺序不对
- 位置：`BrowseView.swift:249-251`、`BrowseViewModel.swift:60`
- 现象：`PlaybackQueue` 由 `model.items.filter(\.isPlayable)` 直接得到，默认排序是「最新优先」。播放器里的「选集」面板和播完自动下一集都按这个顺序。
- 影响：一季 12 集按上传时间倒序时，播第 5 集会自动跳到第 4 集；播第 1 集（列表最后一项）时不会连播。
- 建议：构建队列前按 `MediaNameParser.detectEpisode` 排序（无集号的再按文件名），与媒体库的 `LibraryScraper.build` 保持一致。

### 1.3 媒体库扫描失败时整页报错，遮住已有的缓存内容
- 位置：`LibraryView.swift:102-111`、`LibraryViewModel.swift:173-177`
- 现象：`phase = .failed` 时 `content` 只渲染「扫描失败 / 重试」。已有媒体库的情况下，下拉刷新遇到断网或 token 抖动就会触发。
- 影响：缓存数据还在内存里，但用户只能看到错误页，离线时点「重试」也无效，只能杀进程。
- 建议：`allSeries` 非空时继续展示内容，把错误改成顶部横幅或 toast。

### 1.4 iPad：播放器嵌在分栏的详情列里，并且强制横屏
- 位置：`LibrarySplitView.swift:163-177`、`PlayerView.swift:217-224`、`SystemControls.swift:10`
- 现象：
  - iPad 上 `PlayerView` 被放进 `NavigationSplitView` 的 detail 列（宽度只有屏幕的一部分），而 `OrientationManager.lock(to: .landscape)` 会旋转整个 App，侧栏也被迫横屏。
  - 「继续观看」把 `PlayerView` 作为 detail 列 `NavigationStack` 的根视图，返回按钮和左滑手势调用的 `dismiss()` 对根视图无效，播放器无法关闭，只能在侧栏选别的内容。
- 影响：iPad 上播放画面小、方向被强行改变，部分入口打开的播放器关不掉。
- 建议：regular 宽度下用 `fullScreenCover` 全屏呈现播放器；仅在 compact 宽度下锁定横屏。

### 1.5 退出登录不清除网页登录的会话
- 位置：`SessionStore.swift:114-120`、`WebLoginView.swift:81-82`
- 现象：`logout()` 只清 Keychain；`WKWebView` 用的是 `.default()` 数据存储，cookie 和 localStorage 都保留。全工程没有任何 `WKWebsiteDataStore` 清理代码。
- 影响：退出后再次点「网页登录」，轮询会立刻读到旧的 `credentials_*`，不用任何操作就以旧账号登入；换账号登录也会被旧会话挡住。
- 建议：退出登录时调用 `WKWebsiteDataStore.default().removeData(ofTypes:modifiedSince:)`；或网页登录改用 `.nonPersistent()`。

### 1.6「清除媒体库缓存」没有确认，并且会连同手动纠正一起删除
- 位置：`LibraryView.swift:44-48`、`LibrarySplitView.swift:37-41`、`LibraryMatchCache.swift:104-107`
- 现象：菜单项 `role: .destructive`，一次点击直接执行 `clearAllCaches()`；`matchCache.clear()` 会把 `pinned` 的手动纠正一并清掉。
- 影响：误触一次就丢失全部「纠正匹配」的结果，且无法恢复。
- 建议：加确认弹窗并在文案中说明包含纠正结果；或把「清除匹配缓存」和「清除手动纠正」拆开。

### 1.7 下载暂停/失败后点「继续」不会重新获取直链
- 位置：`DownloadManager.swift:265-286`、`29-42`
- 现象：`resume()` 用持久化的 resumeData 恢复，resumeData 里是入队时的签名 URL；直链过期后 CDN 返回 403，`handleError` 把任务标成 `.failed("HTTP 403")`，再点「继续」仍然是同一个过期 URL。
- 影响：暂停一段时间（或 App 重启）后下载基本无法续传，只能删除后从头下载；提示信息也没有告诉用户该怎么做。
- 建议：403 时把任务置为「需要重新取链」状态，由 App 层用 fileID 换新直链后重新入队（或自行实现基于 `Range` 的续传）。

### 1.8 播放中断自动恢复后，字幕、音轨和倍速丢失
- 位置：`PlayerViewModel.swift:233-265`
- 现象：`recoverPlayback()` 调用 `engine.load` 重新加载媒体，之后没有重新挂载字幕、恢复音轨选择和倍速。
- 影响：内核渲染的 ASS 字幕消失但面板仍显示「当前：xxx」；用户选的音轨和倍速被重置。
- 建议：恢复后按当前 `kernelSubtitleFile` / `attachedSubtitleName` 重新 `attach`，并重新应用 `rate`。

---

## 2. P2 — 中优先级

### 2.1 下载列表按 `updatedAt` 排序，下载过程中行会来回跳
- 位置：`DownloadManager.swift:143-145`、`317-324`
- 现象：`snapshot()` 按 `updatedAt` 倒序，而 `handleProgress` 每次进度回调都刷新 `updatedAt`。
- 影响：多个任务同时下载时行位置不断互换；任务一完成就跳到最上面。
- 建议：增加 `createdAt` 字段并按它排序。

### 2.2「已加入下载队列」提示在重复点击时误导
- 位置：`BrowseView.swift:258-263`、`BrowseViewModel.swift:166-186`、`DownloadManager.swift:224-231`
- 现象：`enqueue` 对已完成 / 下载中 / 已暂停的记录直接 `return`，但 `download()` 仍返回 `true`。
- 影响：已暂停的任务再点「下载」什么都没发生，却提示已加入队列；已下载的文件也提示已加入队列。
- 建议：`enqueue` 返回结果枚举（已入队 / 已存在 / 已完成 / 已恢复），分别提示；已暂停的可以直接恢复。

### 2.3 标题含「live」的番剧被判定为非番剧，不再匹配
- 位置：`TitleMatcher.swift:5-13`、`LibraryViewModel.swift:198-201`
- 现象：`looksLikeNonAnime` 用子串匹配，`"love live!"`、`"school-live!"` 都命中 `"live"`，直接写入未命中缓存并返回，连 TMDB 兜底也不走。
- 影响：Love Live 系列、学园孤岛等永远没有海报和分集标题。
- 建议：英文关键词改为整词匹配（`\blive\b`），并把「非番剧」判断放到 TMDB 之后。

### 2.4 分集标题请求失败时，空标题被缓存 30 天
- 位置：`LibraryViewModel.swift:245-263`、`219-222`、`328-338`
- 现象：`fetchEpisodeTitles` 用 `try?` 吞掉所有错误（限流 429、网络错误、取消），返回 `[:]`，随后 `cache.store(match)` 把没有分集标题的匹配结果缓存下来。
- 影响：Bangumi 限流时匹配到的番剧长期只显示「第 N 话」，纠正匹配同样会写入空标题。
- 建议：分集标题请求失败时不要写入缓存（或单独缓存），纠正匹配失败时给出提示。

### 2.5 扫描中个别目录请求失败被静默吞掉，用不完整的结果覆盖媒体库
- 位置：`GuangyaFileService.swift:122-124`、`LibraryViewModel.swift:161-163`
- 现象：`listAllMedia` 对非鉴权错误 `catch { break }`，该目录按空处理；`performScan` 只在结果完全为空时才保留旧库。
- 影响：一次网络抖动就让若干番剧从媒体库消失，直到下次成功扫描。
- 建议：统计失败目录数，大于 0 时不覆盖现有媒体库并提示「N 个目录扫描失败」。

### 2.6 重新扫描时整页替换成进度页
- 位置：`LibraryView.swift:84-100`、`172`；`LibrarySplitView.swift:78-90`
- 现象：`phase == .scanning` 时不渲染海报墙，只显示进度条和「取消扫描」。下拉刷新也会触发。
- 影响：首次扫描受 Bangumi 限流可能持续数分钟，期间无法浏览已有媒体库；下拉刷新后内容突然消失也比较突兀。
- 建议：已有内容时保留海报墙，用顶部细进度条或工具栏转圈表示扫描中。

### 2.7 离线时请求最长要等 120 秒 × 3 次才报错
- 位置：`HTTPClient.swift:124-127`、`HTTPPolicy.swift:65`
- 现象：`waitsForConnectivity = true` 加上 `resourceTimeout = 120`，无网络时单次请求最多等 120 秒；超时属于传输错误，会被默认策略重试两次。
- 影响：断网打开网盘页或点播放，会转圈数分钟才出现错误，期间没有取消入口。
- 建议：缩短 `timeoutIntervalForResource`（15–20 秒），或在页面上用 `NWPathMonitor` 先判断无网络并立即提示。

### 2.8 切换剧集后倍速重置为 1x
- 位置：`PlayerViewModel.swift:36`、`112`，`PlaybackEngineFactory.swift:12-22`
- 现象：每一集都新建引擎，`rate = engine.rate` 取到的是默认值 1。
- 影响：用 1.5x 追番时每集都要重新设置。
- 建议：把倍速保存到 `UserDefaults`，进入播放器时恢复。

### 2.9「关闭字幕」不会被记住
- 位置：`PlayerViewModel.swift:320-337`
- 现象：`disableSubtitles()` 保存了 `primaryFileName = nil` 的偏好，但下次播放时偏好里没有主字幕就走到自动匹配并重新挂载。
- 影响：对某个文件关掉字幕后，重新播放字幕又出现。
- 建议：偏好里增加 `subtitlesDisabled` 标记，为真时跳过自动匹配。

### 2.10「继续观看」包含已经看完的条目
- 位置：`PlaybackProgressStore.swift:69-74`、`LibraryView.swift:241-246`
- 现象：`recent()` 不按进度过滤；播放结束时保存的进度约等于时长，卡片显示「即将看完」。
- 影响：看完的剧集一直留在继续观看里，点开从头播放。
- 建议：自然播完时删除进度（或标记为已看），`recent()` 过滤掉剩余不足 1% 的条目。

### 2.11 MP4 走 AVPlayer 内核的功能缺口
- 位置：`AVPlayerEngine.swift:56-57`、`PlaybackEngineFactory.swift:10-16`、`PlayerView.swift:807-819`
- 现象：
  - `audioTracks` 恒为空，双语音轨的 MP4 无法切换音轨，面板显示「无音轨信息」。
  - 内嵌字幕轨（`engine.subtitleTracks`）在界面中没有任何入口，只能选外挂字幕。
  - AVPlayer 加载失败后不会回落到 VLCKit，只能反复重试同一个内核。
- 影响：MP4 是第二大常见格式，这三点都会被用户直接感知。
- 建议：AVPlayer 用 `AVMediaSelectionGroup` 补齐音轨和字幕轨；加载失败且 VLCKit 可用时自动切换内核；字幕面板增加内嵌字幕列表。

### 2.12 网盘搜索只过滤已加载的分页
- 位置：`BrowseViewModel.swift:82-84`、`BrowseView.swift:206-210`、`233-239`
- 现象：`visibleItems` 只在 `items` 上过滤；搜索时最后一项往往被过滤掉，`loadMore` 不会再触发。
- 影响：目录超过 100 项时，搜索后面分页的文件会显示「没有匹配的文件」。
- 建议：搜索时显示「仅搜索已加载的 N 项」并自动加载剩余分页，或提示继续滑动加载。

### 2.13 播放页加载中和失败时没有可见的返回按钮
- 位置：`PlayerView.swift:144-163`、`165`
- 现象：控制层（含返回按钮）只在 `phase == .ready` 时渲染；`.loading` 只有转圈，`.failed` 只有「重试」。
- 影响：取直链慢或失败时，用户只能靠左缘滑动退出，很难发现。
- 建议：加载态和失败态都显示左上角返回按钮。

### 2.14 锁屏 / 耳机控制与音频中断
- 位置：`PlayerViewModel.swift:613-619`、`NowPlayingController.swift:15-45`
- 现象：
  - `NowPlayingController.update` 每 300 毫秒写一次 `nowPlayingInfo`。
  - 没有注册 `skipForward` / `skipBackward` / `nextTrack` 等命令，锁屏没有 ±10 秒按钮，耳机切换曲目手势无效。
  - 全工程没有 `AVAudioSession.interruptionNotification` 处理，来电或 Siri 结束后播放不会恢复。
- 建议：仅在标题、时长、倍速、播放状态变化或 seek 时更新锁屏信息；补齐远程命令；监听中断通知并在结束后恢复播放。

### 2.15 剧集列表没有观看进度
- 位置：`LibraryView.swift:331-345`
- 现象：`PlaybackProgressStore` 已经按 fileID 记录了进度，但剧集行没有展示。
- 影响：看到第几集只能靠记忆，「继续观看」也只能定位到最近的一个文件。
- 建议：在剧集行显示进度条或「已看 / 看到一半」标记，并把默认高亮项定位到下一集。

### 2.16 设置页的几处逻辑问题
- 位置：`SettingsView.swift:117-137`、`178-192`
- 现象：
  - TMDB Key 一旦保存就无法清除（输入框清空后「保存 Key」被禁用）。
  - 编辑 Key 后「已保存」标签仍然显示。
  - 「复制 access_token」把完整凭据写入剪贴板且没有警告，文案还建议发给开发者。
- 建议：增加「清除 Key」；编辑时重置 `tmdbSaved`；调试功能放到需要连续点击版本号才显示的开发者模式里。

### 2.17 调低容量上限会立即删除已下载视频
- 位置：`SettingsView.swift:73-90`、`DownloadManager.swift:173-192`
- 现象：`onChange` 直接调用 `enforceStorageLimit`，被删除的记录从列表中消失，没有任何提示。
- 建议：先提示「将删除 N 个已下载视频」并确认。

---

## 3. P3 — 低优先级 / 打磨

### 播放
1. **ASS 字幕每调一次延迟就新增一条外部字幕轨**（`PlayerViewModel.swift:495-516`、`VLCKitEngine.swift:138-142`）：`removeExternalSubtitles` 只是把字幕索引设为 -1，VLC 内部的 slave 并不会移除，调 30 次就有 30 条字幕被 VLC 解析，临时文件也越积越多。建议改用 VLC 的字幕延迟属性，或只在重新挂载时替换文件。
2. **缓冲期间锁屏暂停无效**（`PlayerViewModel.swift:557-560`）：`onPause` 要求 `engine.state == .playing`，缓冲时状态是 `.buffering`，暂停被丢弃。改为判断本地 `isPlaying`。
3. **`start()` 不响应取消**（`PlayerViewModel.swift:81-121`）：在 `engine.load` 期间退出，旧模型会在 `stop()` 之后重新启动进度循环并改写锁屏信息，与新集互相覆盖。每个 `await` 之后检查取消标记。
4. **切集时停用音频会话**（`PlayerViewModel.swift:123-130`）：`setActive(false, .notifyOthersOnDeactivation)` 会通知其他 App 恢复播放，两集之间可能听到音乐闪一下。切集时不要停用会话。
5. **亮度不恢复**（`SystemControls.swift:61-68`、`PlayerView.swift:222-224`）：在播放页调低亮度后，返回其他页面仍然保持低亮度。进入播放页时记录原值，退出时恢复。
6. **进度条体验**（`PlayerView.swift:916-962`、`904-911`）：拖动时没有目标时间预览；控制层 3 秒自动隐藏的计时器在拖动中仍会触发，可能让控制层在手指下消失。拖动开始时取消 `hideTask`。
7. **面板缺少当前选中标记**（`PlayerView.swift:757-829`）：倍速、音轨面板都没有勾选当前项；字幕延迟只能一次 ±0.1 秒，调 2 秒要点 20 次。
8. **时间标签宽度固定 44pt**（`PlayerView.swift:565-583`，需真机验证）：超过 1 小时的影片显示 `H:MM:SS`，可能被截断。改成按内容自适应宽度。
9. **播放结束停在第最后一帧**（`PlayerView.swift:421-423`）：最后一集播完没有「重播 / 选集」界面。增加结束卡片。
10. **AVPlayer 的续播与缓冲**（`AVPlayerEngine.swift:59-82`、`105-108`，需真机验证）：`load` 返回时条目可能还没准备好就执行续播 seek；网络卡顿时没有转圈；seek 使用零容差，拖动较慢。
11. **`VLCKitEngine.play()` 在准备阶段直接返回**（`VLCKitEngine.swift:82-85`）：刚进入播放页就快速点暂停再点播放，播放会被丢弃，界面短暂显示错误状态。
12. **字幕在续播之后才挂载**（`PlayerViewModel.swift:114-117`）：开头的 1–3 秒没有字幕；同目录字幕只取第一页 200 个文件（`301-310`）。
13. **快速切换字幕存在竞态**（`PlayerViewModel.swift:367-437`）：多个 `attach` 并发时，最后完成的请求获胜，不一定是用户最后点的那个。加请求代号。

### 网盘浏览
14. **返回上一级会清空并重新加载**（`BrowseViewModel.swift:137-156`）：父目录没有缓存，返回后要重新请求并回到顶部。可以缓存每个目录的列表和滚动位置。
15. **面包屑没有界面**（`BrowseViewModel.swift:11-14`、`151-156`）：`crumbs` 和 `jump(to:)` 都有，但 `BrowseView` 没有使用，深层目录只能逐级返回。
16. **请求被取消时显示「已取消」错误**（`BrowseViewModel.swift:103-108`）：下拉刷新时切换 Tab，`.task` 被取消，回来会看到红色的「已取消」和重试按钮。捕获 `CancellationError` 后恢复原状态。
17. **加载更多失败后静默停止翻页**（`BrowseViewModel.swift:124-128`）：没有重试入口。
18. **`enter` 没有重入保护**（`BrowseViewModel.swift:137-142`）：快速连点文件夹可能把同一级压入两次。

### 媒体库
19. **分集列表只有标题没有集号**（`LibraryScraper.swift:44-49`）：有 Bangumi 标题时显示「旅程的开始」而不是「第 1 话 旅程的开始」，不便按集数查找。
20. **TMDB 兜底直接取第一个结果**（`LibraryViewModel.swift:227-228`）：`search/multi` 可能返回人物，并把结果缓存 30 天。按 `media_type` 过滤。
21. **继续观看卡片显示原始文件名**（`LibraryView.swift:230`）：没有番剧名和集数，从卡片进入是单文件播放，不会连播。
22. **「从媒体库隐藏」立即生效且直接关闭详情页**（`LibraryView.swift:369-372`）：没有撤销提示。
23. **Bangumi 分集只取前 100 条**（`BangumiClient.swift:76-94`）：长篇番剧后面的集数没有标题。

### 下载
24. **已取消的任务留在列表里**（`DownloadManager.swift:288-299`、`DownloadsView.swift:119-121`）：只有「删除」可点；「取消」按钮只对 `.queued` 显示，但入队即下载，这个状态从未出现。
25. **下载文件名没有截断**（`DownloadManager.swift:333-334`、`420-423`）：文件 ID 加长发布名可能超过 255 字节，`moveItem` 失败。保留扩展名并限制长度。
26. **「已下载」统计包含未完成任务**（`DownloadManager.swift:147-149`）：与旁边的「N 个」口径不一致。
27. **容量清理不排除正在播放的文件，也不按最近播放时间排序**（`DownloadManager.swift:173-192`）：`localURL(for:)` 被调用时不更新 `updatedAt`。

### 登录
28. **网页登录没有加载进度和失败提示**（`WebLoginView.swift:80-93`）：加载失败时是白屏。
29. **二维码临界点自动换码**（`LoginViewModel.swift:83-88`、`137`）：在第 119 秒扫码、第 121 秒回到 App，会直接换新码，刚扫的作废；点击二维码刷新也会让刚扫的码失效。
30. **`slow_down` 被当作失败**（`DevicePollResult.swift:49-60`）：应延长轮询间隔而不是累计失败次数。

### 设置 / 诊断
31. **「字幕样式」页只读且显示十六进制颜色**（`SettingsView.swift:317-333`）：`SubtitleStyle` 有 6 个字段，播放页只能调字号和边距，颜色、描边、背景哪里都改不了。
32. **危险操作没有确认**：退出登录（`SettingsView.swift:38-40`）、清除字体（`106-110`）、清空日志（`DiagnosticsView.swift:102-108`）。
33. **诊断日志单条不能展开或复制**（`DiagnosticsView.swift:71-74`）：超过 3 行被截断。

### 账号与数据
34. **数据没有按账号隔离**（`LibraryViewModel.swift:48-55` 及各 Store）：切换账号后媒体库、播放进度、字幕记忆、下载记录仍是上一个账号的。
35. **登录态失效时没有清理 Keychain**（`SessionStore.swift:88-90`、`329-331`）：每次启动都会用失效的 refresh_token 再请求一次。

### 性能
36. **海报在主线程解码**（`PosterImage.swift:81-88`、`111-117`）：下载后为了校验解码一次，赋值时又解码一次。放到后台线程解码。
37. **`PosterCache.store` 每次写入都扫描整个目录**（`PosterCache.swift:36-39`、`60-70`）。
38. **`SubtitleFontStore.count` 每次渲染都列目录**（`PlayerView.swift:798`、`SubtitleFontStore.swift:16-18`）：字幕面板打开期间每 300 毫秒执行一次。
39. **播放进度每 5 秒整表编码写回 UserDefaults**（`PlaybackProgressStore.swift:45-53`）。
40. **`DownloadManager.shared` 在启动时同步初始化**（`AppDelegate.swift:16-23`）：读取全部记录和断点文件都发生在主线程。

### 健壮性 / 细节
41. **`parentId` 只按字符串解析**（`FileModels.swift:67`）：`fileId` 同时兼容了数字，`parentId` 没有；返回数字时字幕匹配会去根目录找。
42. **文件类型只信服务端 `fileType`**（`FileModels.swift:14-28`）：服务端未分类的 MKV 会显示「暂不支持打开」。
43. **账号密码登录的错误映射**（`GuangyaAuthClient.swift:110-116`）：验证码校验失败也提示「账号或密码错误」。
44. **`MediaNameParser.detectYear` 会把 `1920x1080` 中的 1920 当作年份**（`MediaNameParser.swift:84-89`）。
45. **刷新任务清理不区分身份**（`SessionStore.swift:321-333`）：`refreshTask = nil` 没有判断是否已被新任务替换，极端情况下会失去单飞保护。
46. **音量滑动起点可能为 0**（`SystemControls.swift:38-40`）：系统音量滑杆尚未创建时，第一次滑动会从 0 开始计算。
47. **`PosterPlaceholder` 的颜色每次启动都会变**（`PosterPlaceholder.swift:17`）：`hashValue` 每次进程启动随机化。
48. **`UIScreen.main` 已弃用**（`SystemControls.swift:63-67`）。

### 死代码
49. `SessionStore.loginWithAccessToken`（Token 直登入口已移除）、`SessionStore.currentAccessToken`、`LibraryViewModel.clearCache`、`BrowseViewModel.jump(to:)`、`BrowseViewModel.message(for:)`、`DownloadStateMachine`（管理器直接改状态，没有使用）、`BangumiEpisode.displayName`、`ParsedMediaName.isMovie`。

---

## 4. 文档与实现不一致

| 文档描述 | 实际情况 |
|---|---|
| README：「目录浏览、面包屑」 | 面包屑数据存在，但没有界面，只能逐级「返回上一级」 |
| README / DELIVERY：「后台音频 / 锁屏控制」 | 退到后台会立即暂停（`PlayerViewModel.pauseForBackground`），只有 MP4 开启画中画时才继续出声 |
| DELIVERY：「倍速 0.25~4x」 | 面板只有 0.5 / 0.75 / 1 / 1.25 / 1.5 / 2 六档 |
| DELIVERY：「音轨 / 字幕轨」 | MP4 无法切换音轨；内嵌字幕轨没有选择入口 |
| README / DELIVERY：「Token 直登」 | 登录页已没有入口，对应方法未被调用 |
| DELIVERY：「字号 / 颜色 / 描边 / 背景实时生效」 | 只有字号和底部边距可调 |

---

## 5. 上一轮（v2.1.2）遗留项现状

| 遗留项 | 状态 |
|---|---|
| 字幕记忆：「关闭字幕」不会被记住 | 仍然存在（见 2.9） |
| 字幕记忆：快速切换字幕可能被先发的请求覆盖 | 仍然存在（见 P3 第 13 条） |
| 下载：暂停后立即点继续的竞态；未收到数据就暂停没有断点 | 仍然存在 |
| 下载：容量清理按完成时间、不排除正在播放的文件 | 仍然存在（见 P3 第 27 条） |
| Keychain：先删后加；写入失败后优先读到旧 token | 仍然存在（`KeychainStore.swift:25-37`、`SessionStore.swift:245-253`） |
| 来电等音频中断后不恢复播放 | 仍然存在（见 2.14） |
| `PosterCache` 每次写入扫描整个目录 | 仍然存在（见 P3 第 37 条） |
| 设备码 `slow_down` 应延长轮询 | 仍然存在（见 P3 第 30 条） |
| 诊断脱敏不覆盖 JSON 形式的 token | 仍然存在（`Diagnostics.swift:100-115` 只处理 Bearer 和 `key=value`） |
| 字幕匹配把 `x265` 当集数 | 仍然存在（`SubtitleMatcher.swift:172-177`） |
| 媒体库分组：扁平目录多部番剧合并 | 仍然存在（`LibraryScraper.swift:143-184`） |
| Token 直登 1 小时后必然登出 | 入口已移除，用户无法再触发 |

---

## 6. 建议的修复顺序

1. 先在真机验证 1.1（切集黑屏）和 2.7（离线等待时长），这两项影响最大且依赖系统行为。
2. 修 1.2、1.8、2.8、2.9、2.10：都在播放器和进度存储内，改动小，收益直接。
3. 修 1.3、1.5、1.6、2.2、2.5、2.6：媒体库和登录态的数据安全问题。
4. 修 1.7、2.1、2.17：下载模块。
5. 1.4（iPad）需要先决定全屏呈现方案，可以单独排期。
6. P3 和文档更新可以合并到日常迭代。

---

## 7. 处理结果（v2.6.0，2026-12-17）

> 全部 80 个条目（P1 8 / P2 17 / P3 49 / 文档 6）均已处理。验证方式分三类：
> - **单测**：在包层补了回归用例，本地（Linux，Swift 6.0.3）与 CI 的 Linux 测试任务都会跑；
> - **构建**：App 层改动通过 CI 的 iOS 模拟器构建（App 层依赖 iOS SDK，本地无法编译）；
> - **真机**：依赖设备/系统行为，需要装机确认的条目单独列出。
>
> 包层单测从 146 个增加到 189 个（另含 LemonPlayback 的 6 个 Swift Testing 用例），新增用例如下表「验证」列所示。

### 7.1 P1

| 编号 | 处理 | 验证 |
|---|---|---|
| 1.1 切集后渲染视图未重绑 | 渲染视图加 `.id(ObjectIdentifier(model.engine))`，引擎变化即重建视图；两个 Surface 的 `updateUIView` 里也补了「播放器变了就重新绑定」 | 构建 + **真机**（连续切两集，第二集有画面） |
| 1.2 播放队列顺序 | 网盘页入队前按 `MediaNameParser.sortedForPlayback` 排序（集号升序，无集号的排最后）；顺带修复了 `Show - 01.mkv` 这种「集号后紧跟扩展名」识别不出集号的问题 | 单测 `testPlaybackOrderByEpisode`、`testEpisodeOnlyDash` |
| 1.3 扫描失败遮住内容 | 已有媒体库时扫描失败不再切到错误页：保留海报墙，顶部横幅显示原因和「重试」 | 构建 |
| 1.4 iPad 播放器 | 新增 `playerPresentation`：compact 宽度推入导航栈，regular 宽度用 `fullScreenCover` 全屏呈现；横屏锁定只在 compact 宽度生效；「继续观看」不再把播放器放进详情列 | 构建 + **真机（iPad）** |
| 1.5 退出登录不清网页会话 | 退出登录时清除 `WKWebsiteDataStore.default()` 的全部站点数据；网页登录改用 `.nonPersistent()` 存储 | 构建 + **真机**（退出后重新网页登录需要重新输入账号） |
| 1.6 清除缓存无确认 | 改为确认对话框，默认保留「纠正匹配」结果，可另选一并清除；`LibraryMatchCache.clear(keepingOverrides:)` | 单测 `testClearKeepsOverridesByDefault`、`testClearRemovesOverridesWhenAsked` |
| 1.7 续传用过期直链 | CDN 返回 403/410 时任务标记 `needsNewURL`；下载页自动（每个任务最多 2 次）或点「继续」时用 fileID 重新取链并从头下载；没有断点数据时带上入队时的 Referer / User-Agent 用原直链重新下载，不再报「断点失效」（v2.6.1 补上请求头） | 单测 `testExpiredLinkRequiresRestart`、`testResumeWithoutResumeDataRestartsFromSourceURL` |
| 1.8 恢复后字幕/音轨/倍速丢失 | `recoverPlayback` 重新加载后恢复倍速、重新挂载内核字幕，并在轨道列表出来后重新选中用户选的音轨/字幕轨 | 构建 |

### 7.2 P2

| 编号 | 处理 | 验证 |
|---|---|---|
| 2.1 下载行来回跳 | 记录新增 `createdAt`（旧记录回退到 `updatedAt`），列表按它排序 | 单测 `testSnapshotOrderedByCreationNotProgress` |
| 2.2 「已加入队列」误导 | `enqueue` 返回 `enqueued / resumed / alreadyDownloading / alreadyCompleted`，分别提示；已暂停的会直接继续 | 单测 `testEnqueueReportsExistingStates`、`testEnqueueWhenCompletedDoesNothing` |
| 2.3 含 live 的番剧不匹配 | 英文关键词整词匹配；`live` 只有在标题里同时出现序号/年份或 tour、concert 等词时才算非番剧，带季标记的不算 | 单测 `testLoveLiveIsStillMatched`、`testNonAnimeTitles` |
| 2.4 空分集标题被缓存 | 分集标题请求失败时返回匹配结果但不写缓存，下次扫描补全；匹配编排移到 `LibraryAutoMatcher` | 单测 `testEpisodeTitleFailureIsNotCached` |
| 2.5 失败目录被吞掉 | `listAllMedia` 统计失败目录数；已有媒体库且存在失败目录时不覆盖，提示上可选「仍要更新」使用不完整的结果（v2.6.1） | 单测 `testFailedFolderIsCountedAndScanContinues`、`testAuthFailureStillThrows` |
| 2.6 重扫整页变成进度页 | 已有内容时保留海报墙，顶部显示细进度条和「取消」 | 构建 |
| 2.7 离线等待过长 | 单次请求总超时 120s → 20s；确定无网络时不重试；新增 `NetworkMonitor`，断网时网盘页立即提示 | 单测 `testDefaultResourceTimeoutIsShort`、`testRetryPolicyDoesNotRetryWhenDefinitelyOffline`；等待时长需**真机**确认 |
| 2.8 切集倍速重置 | 倍速写入 `PlaybackRateStore`，每次开始播放时恢复 | 单测 `testRateStoreRoundTrip` |
| 2.9 「关闭字幕」不记忆 | 偏好新增 `subtitlesDisabled`，为真时跳过自动匹配 | 单测 `testSubtitleDisabledIsRemembered`、`testLegacySubtitlePreferenceDecodes` |
| 2.10 继续观看含已看完 | 进度记录保留，`recent()` 过滤掉已看完（剩余不足 1%）的记录（v2.6.1 起不再删除记录：退出播放页时还会保存一次进度，删了又会被写回） | 单测 `testRecentExcludesFinishedItems` |
| 2.11 MP4 内核功能缺口 | AVPlayer 通过 `AVMediaSelectionGroup` 提供音轨与字幕轨切换；字幕面板新增「内嵌字幕」列表；AVPlayer 加载失败时自动改用 VLCKit（只兜底一次） | 构建 + **真机**（多音轨 MP4、带字幕的 HLS） |
| 2.12 搜索只覆盖已加载分页 | 输入搜索词时自动取完剩余分页，期间显示「正在搜索全部文件…」 | 构建 |
| 2.13 加载/失败时没有返回按钮 | 加载中和失败态都显示左上角返回按钮 | 构建 |
| 2.14 锁屏控制与音频中断 | 锁屏信息只在状态变化/跳转时更新（每 30 秒对齐一次）；注册 ±10 秒、上一集/下一集命令；监听音频中断，结束后恢复播放 | 构建 + **真机**（锁屏按钮、来电后恢复） |
| 2.15 剧集列表没有进度 | 剧集行显示进度条与「已看 / 看到 N%」，并标出「下一集」 | 构建 |
| 2.16 设置页逻辑 | TMDB Key 可清除，修改后「已保存」标记消失；「复制 access_token」「测试文件接口」移到连续点击版本号 7 次才出现的开发者模式，并加了凭据警告 | 构建 |
| 2.17 调低容量上限直接删文件 | 先预览会删除的数量，确认后才执行；取消则恢复原上限 | 构建；清理逻辑单测 `testEvictionRemovesLeastRecentlyPlayedFirst` |

### 7.3 P3

| 编号 | 处理 | 验证 |
|---|---|---|
| 播放 1 ASS 调延迟叠加字幕轨 | 内核字幕改为停手 500ms 后只重新挂载一次，旧临时文件随即删除 | 构建 |
| 播放 2 缓冲期锁屏暂停无效 | `onPause` 以播放器自己的 `isPlaying` 为准 | 构建 |
| 播放 3 `start()` 不响应取消 | 每次开始/恢复播放有代号，每个 `await` 之后校验；`stop()` 后旧流程不会再启动进度循环或改锁屏信息 | 构建 |
| 播放 4 切集停用音频会话 | `stop(deactivatingAudioSession:)`，切集时保持会话激活，只在退出播放页时停用 | 构建 |
| 播放 5 亮度不恢复 | 进入播放页记录原亮度，退出时恢复 | 构建 + **真机** |
| 播放 6 进度条体验 | 拖动时显示目标时间；拖动期间控制层不自动隐藏 | 构建 |
| 播放 7 面板无选中标记 | 倍速、音轨、字幕面板对当前项打勾；字幕延迟增加 ±0.5s 按钮 | 构建 |
| 播放 8 时间标签被截断 | 标签按内容自适应宽度 | 构建 |
| 播放 9 播完停在最后一帧 | 最后一集播完显示「已播完」卡片：重新播放 / 选集 | 构建 |
| 播放 10 AVPlayer 续播与缓冲 | 条目就绪前保持「准备中」，失败即报告；网络卡顿时显示转圈；seek 使用系统默认时间容差 | 构建 + **真机** |
| 播放 11 `VLCKitEngine.play()` 丢播放 | 准备阶段调用 `play()` 不再直接返回 | 构建 |
| 播放 12 字幕在续播之后才挂载 | 续播与字幕挂载并行；同目录字幕翻页取全（最多 1000 个） | 构建 |
| 播放 13 快速切换字幕竞态 | 每次挂载有请求代号，过期的结果直接丢弃 | 构建 |
| 网盘 14 返回上一级重新加载 | 缓存最近 30 个目录的列表，返回/面包屑跳转直接复用并恢复滚动位置 | 构建 |
| 网盘 15 面包屑没有界面 | 搜索框下方显示面包屑，可一步跳回任意上级 | 构建 |
| 网盘 16 取消显示「已取消」 | 请求被取消时恢复原状态，不显示错误 | 构建 |
| 网盘 17 翻页失败静默停止 | 保留「加载更多失败，点击重试」入口 | 构建 |
| 网盘 18 `enter` 无重入保护 | 进入目录期间忽略重复点击 | 构建 |
| 媒体库 19 分集没有集号 | 有分集标题时显示「第 N 话 标题」 | 单测 `testBuildUsesBangumiEpisodeTitles` |
| 媒体库 20 TMDB 取到人物 | `search/multi` 结果只保留 movie / tv | 单测 `testTMDBIgnoresPeople`、`testTMDBResultIsUsedWhenBangumiMisses` |
| 媒体库 21 继续观看显示文件名 | 卡片显示番剧名与集数，点开进入这部番的播放队列（可连播） | 构建 |
| 媒体库 22 隐藏立即生效无撤销 | 隐藏后底部显示「撤销」提示（4 秒） | 构建 |
| 媒体库 23 分集只取前 100 条 | `/v0/episodes` 翻页取全（最多 10 页） | 构建 |
| 下载 24 已取消任务留在列表 | 「取消」即移除任务，不再产生「已取消」的行 | 单测 `testCancelRemovesRecord` |
| 下载 25 文件名没有截断 | 落盘文件名限制在 200 字节内并保留扩展名 | 单测 `testDestinationFileNameKeepsExtensionAndLimit`、`testHandleFinishUsesSafeFileName` |
| 下载 26 「已下载」统计口径 | 只统计已完成的任务 | 单测 `testEnqueueWhenCompletedDoesNothing`、`testEvictionRemovesLeastRecentlyPlayedFirst` |
| 下载 27 容量清理不排除播放中 | 播放中的文件不清理；按最近播放时间排序（`lastPlayedAt`） | 单测 `testPlaybackStartedProtectsRecordAndRecordsTime` |
| 登录 28 网页登录无进度/失败提示 | 顶部进度条；加载失败显示原因和「重新加载」 | 构建 |
| 登录 29 二维码临界点换码 | 到期后先补查一次授权结果再换码 | 构建 + **真机** |
| 登录 30 `slow_down` 当失败 | 新增 `.slowDown`，延长轮询间隔 | 单测 `testSlowDownPoll` |
| 设置 31 字幕样式只读 | 设置页与播放页共用同一套编辑控件：字号、边距、描边、背景不透明度、文字/描边颜色 | 构建 |
| 设置 32 危险操作无确认 | 退出登录、清除字体、清空日志都加了确认 | 构建 |
| 设置 33 日志不能展开/复制 | 点一下展开全文，长按可复制单条 | 构建 |
| 账号 34 数据未按账号隔离 | 新增 `AccountScope`：媒体库缓存、匹配缓存、播放进度、字幕记忆、倍速、隐藏列表、TMDB Key、下载记录与文件都按账号隔离；旧数据首次访问时自动沿用/搬迁。v2.6.1：同一次运行里换账号登录时下载记录随之切换；旧版下载只被第一个登录的账号认领一次 | 单测 `AccountScopeTests`、`testSubtitlePreferencesAreIsolatedPerAccount`、`testProgressStoreRoundTripAcrossInstances`、`testAdoptLegacyDownloads` |
| 账号 35 登录态失效不清 Keychain | 刷新遇到鉴权失败时清除 Keychain 里的旧 token | 构建 |
| 性能 36 海报主线程解码 | 读取、下载、解码都在后台线程 | 构建 |
| 性能 37 `PosterCache.store` 扫描目录 | 增量维护总字节数，超过上限才扫描 | 单测 `PosterCacheTests` |
| 性能 38 字体计数每次列目录 | 计数缓存，导入/清除时失效 | 构建 |
| 性能 39 进度整表写回 | 内存里维护整表，按 10 秒节流落盘，退出播放时立即写 | 单测 `testProgressSaveIsThrottledUntilFlush` |
| 性能 40 下载管理器启动时同步初始化 | 初始化只建立会话，记录与断点文件在第一次访问时（actor 上）读取 | 构建 |
| 细节 41 `parentId` 数字 | 与 `fileId` 一样兼容数字 | 单测 `testNumericParentIDAndExtFallback` |
| 细节 42 文件类型只信服务端 | 服务端未分类时按扩展名推断 | 单测 `testFileTypeFromExtension` |
| 细节 43 登录错误映射 | 验证码校验失败单独提示「需要安全验证，请改用网页登录」 | 单测 `testSigninErrorMapping` |
| 细节 44 `1920x1080` 当年份 | 年份前后紧邻数字或 x 时不计入 | 单测 `testResolutionIsNotYear` |
| 细节 45 刷新任务清理不区分身份 | 用代号判断「是否还是最新那个任务」 | 构建 |
| 细节 46 音量滑动起点为 0 | 取不到系统音量时从中等音量起算；音量视图尺寸不为 0 | 构建 |
| 细节 47 占位色每次启动都变 | 改用固定哈希 | 构建 |
| 细节 48 `UIScreen.main` 弃用 | 从当前窗口场景取屏幕 | 构建 |
| 死代码 49 | 删除 `loginWithAccessToken`、`currentAccessToken`、`LibraryViewModel.clearCache`、`BrowseViewModel.message(for:)`、`DownloadStateMachine`、`BangumiEpisode.displayName`、`ParsedMediaName.isMovie`；`jump(to:)` 已被面包屑使用，不再是死代码 | 构建 |

### 7.4 文档与实现不一致

| 文档描述 | 处理 |
|---|---|
| README「目录浏览、面包屑」 | 已有面包屑界面，描述成立 |
| README / DELIVERY「后台音频 / 锁屏控制」 | 文档改为实际情况：退到后台暂停（MP4 画中画时继续播放）；锁屏与耳机控制、音频中断后恢复 |
| DELIVERY「倍速 0.25~4x」 | 面板档位为 0.5 / 0.75 / 1 / 1.25 / 1.5 / 2 / 3，文档改为 0.5~3x |
| DELIVERY「音轨 / 字幕轨」 | MP4 现可切换多音轨；内嵌字幕可在字幕面板选择，描述成立 |
| README / DELIVERY「Token 直登」 | 入口与方法均已删除，文档同步删除（「浏览器授权页兜底」同样已无入口，一并删除） |
| DELIVERY「字号 / 颜色 / 描边 / 背景实时生效」 | 设置页与播放页都可编辑，描述成立 |

### 7.5 上一轮遗留项

| 遗留项 | 处理 |
|---|---|
| 关闭字幕不被记住 / 快速切换字幕被覆盖 | 已修（2.9、播放 13） |
| 暂停后立即点继续的竞态 / 未收到数据就暂停没有断点 | 已修（1.7：等待断点数据、无断点时用原直链重下） |
| 容量清理不排除播放中、不按最近播放排序 | 已修（下载 27） |
| Keychain 先删后加、写入失败后优先读到旧 token | `save` 改为存在即更新、不存在才新增；读凭据时优先用内存里的最新值 |
| 音频中断后不恢复 | 已修（2.14） |
| `PosterCache` 每次写入扫描目录 | 已修（性能 37） |
| `slow_down` 应延长轮询 | 已修（登录 30） |
| 诊断脱敏不覆盖 JSON 形式的 token | 已修，单测 `testRedactionMasksJSONTokens` |
| 字幕匹配把 `x265` 当集数 | 已修，单测 `testCodecNumbersAreNotEpisodes` |
| 媒体库分组：扁平目录多部番剧合并 | 同一目录下按文件名里的标题拆分；全部带集号时要求每部至少 2 个文件，避免把命名不一致的一季拆散。单测 `testFlatFolderSplitsByFileTitle`、`testFlatFolderKeepsInconsistentSingleShow`、`testFlatFolderOfMoviesSplits` |
| Token 直登 1 小时后必然登出 | 入口已移除 |

### 7.6 需要真机确认的条目

以下改动依赖设备或系统行为，自动化只能保证能构建，请在 v2.6.0 上重点验证：

1. 连续切换两集 MKV，第二集有画面（1.1）；切换后锁屏信息不残留上一集（播放 3）。
2. 多音轨 MP4 的音轨切换、带字幕的 HLS 的内嵌字幕选择；AVPlayer 打不开的文件能自动改用 VLCKit 播放（2.11）。
3. 锁屏上的 ±10 秒与上一集/下一集按钮；来电结束后恢复播放（2.14）。
4. 断网时打开网盘页是否立即出现「无网络连接」（2.7）。
5. 退出登录后重新网页登录，需要重新输入账号（1.5）。
6. 暂停一个下载较久后再点「继续」，能自动重新取链（1.7）。
7. iPad 上播放器全屏呈现、可以关闭，App 不被强制横屏（1.4）。
8. 二维码临近过期时扫码仍能登录成功（登录 29）；播放页调低亮度后退出，亮度恢复（播放 5）。

---

## 8. 复核结果（对 v2.6.0 修复的独立检查，2026-12-17）

> 方法：逐文件重读提交 `d915ea8` 之后的源码（App 层全部文件 + 各包的改动）。
> 限制：本机没有 Swift 工具链和 Xcode，**包层单测和 iOS 构建都没有在本机运行**；「189 个单测通过」沿用提交说明，未独立确认。
> 结论：80 个条目中 75 个已按第 7 节的描述落实。有 1 个修复引入了新的回归风险（8.1），另有 1 个新功能有缺陷（8.2），其余是只落实了一部分的条目。

### 8.1 需要先处理：大屏 iPhone 上播放器的呈现方式会随旋转改变（新引入，需真机验证）

- 位置：`PlayerPresentation.swift:35-47`、`PlayerView.swift:249`、`258`、`277`
- 现象：是否全屏呈现、是否锁定横屏，都是按水平 size class 判断的。Plus / Max 机型竖屏时是 compact，横屏时是 regular。
- 推演：竖屏点视频 → 走 `navigationDestination` 推入播放页 → `onAppear` 锁定横屏 → 旋转后 size class 变成 regular → `PlayerPresentationModifier` 切换到 `fullScreenCover` 分支。此时 `navigationDestination` 被移除，推入的播放页会被弹出，再以模态方式重新呈现（重新取直链、重新加载）；或者两个播放器叠在一起。退出时 `onDisappear` 判断为 regular，不恢复竖屏，App 可能一直停在横屏。
- 建议：用 `UIDevice.current.userInterfaceIdiom == .pad` 判断是否 iPad；播放页用 `@State` 记下「是否锁定过横屏」，退出时据此恢复，不再依赖当下的 size class。
- 验证：在任意 Max 机型上竖屏点一个视频，观察是否出现两次转场、是否重新加载，退出后能否转回竖屏。

### 8.2 新功能的缺陷

| 位置 | 问题 | 建议 |
|---|---|---|
| `VLCKitEngine.swift:161-165`、`PlayerView.swift:938-940` | 内嵌字幕列表显示「字幕 1 / 字幕 2」，没有语言名；id 为 -1 的「关闭字幕」轨也出现在列表里，点它会让字幕按钮显示成已开启 | 像 `audioTrackNames` 一样用 `videoSubTitlesNames` 取名称；过滤掉 index < 0 的轨 |
| `PlayerViewModel.swift:286` | `playbackNotice`（「已切换到备用播放内核」）没有任何视图读取，提示不会出现 | 在 `bottomBar` 里和 `resumeNotice` 一起显示 |
| `PlayerViewModel.swift:493-511`、`SubtitlePreferenceStore.swift` | 内嵌字幕轨的选择不会被记住，下次播放会重新自动匹配外挂字幕 | 偏好里增加内嵌字幕轨 id |
| `PlayerViewModel.swift:418-425` | AVPlayer 因网络原因失败时直接切到 VLCKit，本次播放不再有画中画和 AirPlay | 先用新的 `AVPlayerItem` 重试一次，仍然失败再切换 |

### 8.3 只落实了一部分的条目

| 条目 | 现状 | 建议 |
|---|---|---|
| 账号 34（按账号隔离） | `DownloadManager.shared` 在启动时按当时的账号创建 `DownloadStore`。同一次运行里退出再换账号登录，下载记录和目录仍是上一个账号的，重启后才切换。另外两个账号会各自认领同一批旧版下载 | 给 `DownloadManager` 增加切换账号的方法：保存当前状态后重新加载。场景少见，优先级低 |
| 2.15（剧集进度） | 自然播完时删除进度记录，而详情页用「没有记录」判断没看过。之后 `stop()` 又会把进度存回去，最终显示取决于内核结束时上报的时间（需真机确认） | 不删除记录，直接依赖 `isFinished`（`recent()` 已经按它过滤） |
| 2.5（失败目录不覆盖） | 已有媒体库时只要有一个目录失败就放弃整次扫描。如果某个目录一直失败，媒体库就再也无法刷新 | 横幅上增加「仍要更新」 |
| 1.7（续传重新取链） | 没有断点数据时用原直链重新下载，但没有带 Referer / User-Agent（`DownloadManager.swift:450-453`）。CDN 若校验请求头会先得到一次 403，再走重新取链 | 记录入队时的请求头，或在这种情况直接标记 `needsNewURL` |

### 8.4 已确认落实的条目

- 播放器：1.1（渲染视图按引擎身份重建，两个 Surface 的 `updateUIView` 也会重新绑定）、1.2、1.8、2.8、2.9、2.13、2.14、2.11 中的 AVPlayer 音轨切换与失败回落，以及 P3 的 1–13。
- 网盘：面包屑、目录缓存与滚动位置恢复、搜索取完全部分页、断网提示、取消不报错、翻页重试、进入目录防重入、下载结果分情况提示。
- 媒体库：1.3、1.6、2.3、2.4、2.6、2.15 的界面部分、隐藏可撤销、分集带集号、TMDB 过滤人物、分集标题翻页、扁平目录拆分。
- 下载：2.1、2.2、2.17、取消即移除、文件名截断、统计口径、清理排除播放中的文件。
- 登录与设置：1.5、网页登录进度与失败提示、验证码提示、二维码临界点补查、`slow_down`、字幕样式全量可编辑、TMDB Key 可清除、危险操作确认、开发者模式。
- 数据与性能：请求总超时 20 秒、海报后台解码、进度写入节流、Keychain 改为更新式、刷新任务按代号清理、日志脱敏补全。

---

## 9. 复核意见的处理（v2.6.1，2026-12-17）

> 第 8 节指出的 1 个回归风险、4 个新功能缺陷和 4 个只落实了一部分的条目均已处理。
> 验证方式同第 7 节：包层改动有单测（本地与 CI 的 Linux 测试任务都会运行），App 层改动通过 CI 的 iOS 模拟器构建。

### 9.1 播放器的呈现方式随旋转改变（8.1）

- 是否全屏呈现、是否锁定横屏改为按设备类型判断（`DeviceClass.isPad`），不再使用水平 size class：Plus / Max 机型旋转时 size class 会变，按它判断会让已经推入的播放页在旋转后被换成模态、退出后也不恢复竖屏。
- 播放页用状态记下「本次是否锁定过横屏」，退出和回到前台时据此处理，不再依赖当下的 size class。
- 顺带：iPad 上整个 App 原来被锁在竖屏（`OrientationManager` 的默认方向只有竖屏），现在 iPad 默认允许四个方向，iPhone 仍是竖屏、进播放页横屏。
- 仍需真机确认：在 Max 机型上竖屏点开视频 → 自动转横屏，只有一次转场、不重新加载；退出后回到竖屏。

### 9.2 新功能的缺陷（8.2）

| 问题 | 处理 | 验证 |
|---|---|---|
| 内嵌字幕显示「字幕 1 / 2」，且列出了「关闭字幕」占位轨 | 名称改用 VLC 的 `videoSubTitlesNames`；序号为负的占位轨不再出现在列表里 | 构建 + **真机**（MKV 内封字幕的语言名） |
| 「已切换到备用播放内核」提示不显示 | 播放页底部与「已跳转到上次位置」一起显示 | 构建 |
| 内嵌字幕轨的选择不会被记住 | 字幕偏好新增 `embeddedSubtitleID`；下次播放等内核报出轨道列表后自动选中，不再重新匹配外挂字幕 | 单测 `testEmbeddedSubtitleChoiceIsRemembered` |
| AVPlayer 因网络原因失败时直接换内核，丢失画中画 / AirPlay | 失败后先用新的直链和条目重试一次（加载阶段与播放中途各一次），仍失败才换 VLCKit | 构建 + **真机** |

### 9.3 只落实了一部分的条目（8.3）

| 条目 | 处理 | 验证 |
|---|---|---|
| 账号 34：换账号后下载仍是上一个账号的；两个账号各自认领同一批旧下载 | 登录、退出、启动恢复时调用 `DownloadManager.useAccount` 切换下载目录；旧版下载记录在第一个账号认领后改名存档，不会再被其他账号认领 | 单测 `testUseAccountSwitchesRecords`、`testLegacyDownloadsAreAdoptedOnlyOnce` |
| 2.15：自然播完删除进度，退出时又被写回 | 不再删除记录；进度接近结尾时 `isFinished` 为真，「继续观看」据此过滤，详情页显示「已看」 | 单测 `testRecentExcludesFinishedItems` |
| 2.5：某个目录一直失败时媒体库无法刷新 | 保留那次不完整的扫描结果，提示上增加「仍要更新（使用不完整的结果）」 | 构建 |
| 1.7：没有断点数据时用原直链重下，但没带请求头 | 记录入队时保存 Referer / User-Agent，重下时带上；旧版本记录没有请求头的直接标记为需要重新取链 | 单测 `testRestartFromSourceURLKeepsRequestHeaders`、`testLegacyRecordWithoutHeadersNeedsNewURL` |

### 9.4 关于「单测未独立确认」

第 8 节提到复核环境无法运行单测。v2.6.0 的 189 个用例可在 GitHub Actions 上查看：`build` 工作流的 `test` 任务（Linux）在提交 `d915ea8` 上全部通过。v2.6.1 在此基础上增加 5 个用例，共 194 个。

