# 代码 Review（v1.0.3 前，2026-11-06）

> 范围：网络层、光鸭 API 客户端、播放器、字幕、下载、媒体库、登录 UI。
> 方法：静态审查 + 真实接口实测（用户提供 token）+ CI/模拟器验证。
> 结论：**发现并修复 6 个会导致功能失败的问题**；其余为已记录的 P2/风险。

## 一、本次修复（真正影响可用性的）

| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 1 | `GuangyaFileService` | 文件接口用旧路径 `nd.bizuserres.s/v1/...`，服务端返回非 JSON → 「接口错误(-1) 响应解析失败」 | 改为官方网页在用的 `/userres/v1/file/get_file_list` 与 `/userres/v1/get_res_download_url` |
| 2 | `GuangyaFileService` / `PlaybackLink` | 成功响应**没有 `code` 字段**，解析器把 `code` 当必填 | `code: Int?`，缺省视为 0；新增真实响应单测 |
| 3 | `GuangyaFileService.webReferer` / `PlaybackLink.playbackHeaders` | Referer 写成 `www.guangyupan.com`（错误域名） | 改为 `https://www.guangyapan.com/`；CDN Range 实测 206 |
| 4 | `listAllVideos` | `parentId:"*" + fileTypes:[2]` 返回的是目录，媒体库会拿目录当视频 | 增加 `resType:1` 聚合；为空时递归遍历兜底（限 600 目录 / 5000 视频） |
| 5 | `WebLoginView` | 登录页 URL 用 `/login`（实际是营销首页），且 Timer 在 Swift 6 deinit 报错 | 改为真实路由 `/oauth/login`；`nonisolated(unsafe)` 标注 |
| 6 | 登录页 | 授权页域名/路径错误 + 入口过多 | 精简为 扫码 / 网页登录 / 账号密码；二维码点击刷新；授权页兜底域名修正 |

## 二、真实接口实测（用户 token，2026-11-05）

| 接口 | 结果 |
|---|---|
| 根目录列表 | 200，`data.total=4`（番剧/Live/云添加/TOKEN订阅） |
| 子目录列表 | 200，`total=43` |
| `get_res_download_url` | 200，`data.signedURL`（guangyacdn） |
| CDN Range GET | **206**，内容可读 |

## 三、审查通过的部分

- `HTTPClient`：4xx 不短路（轮询依赖 body）；`waitsForConnectivity`；诊断日志不含 header/body
- `SessionStore`：single-flight refresh、Keychain 失败内存兜底、登录态恢复
- `SubtitleTextDecoder`：BOM → UTF-8 → GB18030 → BIG5 → Latin-1 → 宽松 UTF-8
- `PlayerViewModel`：本地优先、直链失效自动重取并 seek 回原位、字幕 overlay/kernel 双通道
- `DownloadManager`：background session + resumeData 持久化 + 容量上限
- `AVPlayerEngine`：PiP/AirPlay 仅在 AVPlayer 内核启用，`supportsNativeASS=false` 时 ASS 走 overlay

## 四、剩余风险 / P2（已记录，不阻塞 v1.0.3）

1. **账号密码 API 登录**受 `x-captcha-token` 风控限制，推荐网页登录（已验证可用）
2. **MKV 的 PiP/AirPlay** 仍不支持（VLCKit 无 AVPlayer 管线，ADR-020）
3. 媒体库递归兜底最多 600 目录/5000 视频，超大账号可能截断（后续换聚合接口/后台索引）
4. 后台下载被系统强制终止后，resumeData 可用性依赖 iOS 版本（已做持久化 + 失败提示）
5. Bangumi 限流 1 req/s，首次扫描慢（已有 30 天匹配缓存）

## 五、验证

- `swift test`：7 包 **89 个用例**（LemonGuangya 24，含真实响应形状）
- CI（public 仓库免费 runner）：build/archive/Release 流水线
- 模拟器 UI：登录页/账号页/网页登录页截图在 `docs/screenshots/ui/`

---

# 全盘代码 Review（v2.1.2 前，2026-12-15）

> 范围：播放器（ViewModel / VLCKit / AVPlayer / 字幕）、下载、登录态、网盘浏览、媒体库、网络层、光鸭/Bangumi 客户端、字幕解析。
> 方法：按模块逐文件审查 + 调用点追踪，每条结论都回到源码核对；纯逻辑包的修复都有单测并在 Linux Swift 6.0.3 跑通（7 包 141 用例）。
> 结论：**修复 1 个数据丢失问题、20 个功能性缺陷**；其余为需要产品决策或影响面较大的遗留项，列在第三节。

## 一、已修复

### 数据丢失 / 崩溃
| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 1 | `LibraryViewModel.rematch/restoreAutomaticMatch` | 网络请求期间列表被排序或被新扫描替换后，仍按下标写回，会改错条目甚至数组越界 | `apply` 改为按 id 重新定位 |
| 2 | `DownloadManager.enqueue/remove` | 新建/删除下载记录后不落盘，App 被系统终止后记录丢失，后台已下载完的文件被丢弃 | 两处补 `persist()` |

### 登录态
| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 3 | `SessionStore.refreshAccessToken` / `authorized` | 刷新 token 遇到断网、限流、5xx 一律跳回登录页 | 只有鉴权失败才登出，其余抛回原错误 |
| 4 | `SessionStore.restore` | 「重试」按钮和 `.checking` 分支的 `.task` 会并发跑两次刷新，轮换型 refresh_token 互相顶掉 | 加 `isRestoring` 单飞保护；Keychain 读失败改为可重试的失败态 |
| 5 | `SessionStore.logout` | 退出登录不取消进行中的刷新，稍后旧账号 token 被写回 | 登出和各登录入口先作废刷新任务 |
| 6 | `GuangyaAuthClient.refresh/me` | 刷新接口任何非 2xx（429/5xx）都判为 token 失效 | 仅 401 判失效，其余为 `requestFailed` |
| 7 | `GuangyaAuthClient.refresh` + `HTTPClient` | 刷新请求会被自动重试，响应丢失时重放旧 refresh_token | 刷新请求使用 `.none` 重试策略 |
| 8 | `LoginViewModel.start` | 反复点击二维码会启动多套轮询，旧轮询到期后自动换码顶掉新码 | 用代号让旧轮询自行退出；手动刷新时重置自动换码计数 |

### 下载
| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 9 | `DownloadSessionDelegate.didFinishDownloadingTo` | 直链过期返回 403 时，错误页被当成视频保存并标记「已完成」 | 检查 HTTP 状态码，非 2xx 判失败 |
| 10 | `DownloadManager.handleFinish` | 取消与完成同时到达时，已取消的任务变成「已完成」 | 尊重 `cancelledIDs`，丢弃文件 |
| 11 | `DownloadManager.init` | App 被终止后重启，系统仍在跑的下载没有被重新接管：进度在走但暂停/取消无效 | 启动后调用 `getAllTasks` 重新接管 |
| 12 | `DownloadManager.resume` | 重新下载时仍显示上次的错误信息；无 Content-Length 时文件大小记为 0，导致容量清理误删全部 | 清理错误信息；以落盘文件大小记账 |
| 13 | `DownloadsView.onDelete` | 进度更新会重排列表，按下标删除可能删错任务 | 用渲染时的快照换算 id 再删除 |

### 网盘浏览 / 媒体库
| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 14 | `BrowseViewModel` | 排序切换/刷新期间的旧响应会覆盖新结果，翻页期间触发刷新会跳过第 1 页 | 加载代号 + `phase == .loaded` 才允许翻页 |
| 15 | `SeriesFolderResolver.isNoiseFile` | 字幕组 `[NC-Raws]` 里的 "nc" 被当成附属视频标记，**整部番剧被排除出媒体库** | "nc" 仅在带序号（NC01）或单独成词时命中 |
| 16 | `SeriesFolderResolver.isNoiseFolder` | 中文关键词按子串匹配，「映像研には手を出すな！」含"映像"被整部丢弃 | 去掉关键词后只剩分隔符/序号才算附属目录 |
| 17 | `GuangyaFileService.listAllMedia` | 扫描中的 401/网络错误被吞掉，空结果覆盖已有媒体库 | 鉴权失败和取消上抛；空结果不覆盖已有库 |
| 18 | `LibraryViewModel.autoMatch` | Bangumi 限流（429）被当成「没有匹配」缓存 7 天 | 429 不写缓存 |
| 19 | `LibraryScraper.build` | 两个分组匹配到同一 Bangumi 条目时 id 重复，列表和纠正匹配都会错乱 | id 固定使用分组 key |
| 20 | `MediaNameParser.detectEpisode` | `[2019]` 这类年份方括号被识别为第 2019 集 | 四位数年份不算集数 |
| 21 | `SeriesDetailView` | 纠正匹配后已打开的详情页不刷新，也看不到「恢复自动匹配」 | 详情页改为读取模型里的最新数据 |

### 播放 / 字幕 / 网络
| # | 位置 | 问题 | 修复 |
|---|---|---|---|
| 22 | `PlayerViewModel.applyResumePosition` | load 后立即 seek，VLC 还在 opening 阶段会丢弃，续播从 0 开始且 5 秒后覆盖真实进度 | 先等内核进入可播放状态（最多 3 秒） |
| 23 | `PlayerViewModel.recoverPlayback` | 每次播放失败都强制刷新 token（网络抖动时导致登出）；恢复次数用尽后无提示；提示不消失 | 走 `authorized`；按时间窗口计数；用尽时给出失败态和重试按钮 |
| 24 | `PlayerViewModel` 进度循环 | `stop()` 之后循环还会多跑一轮，把状态写成「播放结束」，可能误触发下一集 | 取消后立即退出循环 |
| 25 | `PlayerViewModel.refreshOverlayLines` | 主字幕是 ASS 时，副字幕永远不会显示（双语字幕失效） | 副字幕有内容即由 overlay 渲染 |
| 26 | `PlayerView` 场景切换 | 画中画播放中退到后台被暂停，画中画定格 | 画中画激活时不暂停 |
| 27 | `VLCKitEngine.addExternalSubtitle` | 用自造的序号设置字幕轨，选中的不是刚挂上的字幕 | 选择 VLC 报告的最后一条字幕轨 |
| 28 | `VLCKitEngine.refreshTracks` | 音轨列表包含「关闭」(0)，名称只有序号 | 过滤 0，使用 VLC 返回的音轨名称 |
| 29 | `AVPlayerEngine.play` | `AVPlayer.play()` 把倍速重置为 1x | 恢复原倍速 |
| 30 | `RateLimiter.wait` | 并发等待者同时醒来一起放行，超过 Bangumi 1 req/s | 预约时间槽依次排队 |
| 31 | `HTTPClient` | 取消的请求被包装成传输错误，被当作网络失败处理 | 识别 `URLError.cancelled` 并抛出 `CancellationError` |
| 32 | `SubtitleParser` / `SubtitleTimeline` | SRT 的 `<i>` 等标签原样显示；乱序字幕文件导致漏显；重叠超过 10 秒的长字幕被丢弃 | 去标签；解析后按开始时间排序；放宽回扫窗口 |

## 二、验证
- 纯逻辑包：7 包 **141 个用例**全绿（Linux Swift 6.0.3，新增 4 个：NC-Raws、中文关键词、年份集数、限流并发）
- App 层：CI 模拟器构建 + 真机版归档通过；行为仍需真机回归（见 `docs/qa/REGRESSION.md`）

## 三、遗留（需要决策或影响面较大，未在本轮修改）
1. **媒体库分组**：同一目录下放多部番剧（扁平目录）会被合并成一部；`Season 1` / `Season 2` 子目录会被合并成一季。需要先确定按标题拆分的规则。
2. **字幕编码**：GB18030 先于 BIG5 尝试，BIG5 字幕可能显示乱码；缺少 BIG5 样本验证。
3. **字幕匹配**：`SubtitleMatcher` 的集数识别会把 `x265`、`Ma10p` 误当集数；单个数字（`Show 1`）不参与校验。
4. **字幕记忆**：「关闭字幕」不会被记住，重新播放会再次自动挂载；连续快速切换字幕可能被先发的请求覆盖。
5. **下载**：暂停后立即点继续存在竞态；未收到任何数据就暂停的任务没有断点信息，只能重新下载；容量清理按完成时间而非最近播放时间，且不排除正在播放的文件。
6. **Keychain**：保存是先删后加，中间失败会丢失旧凭据；Keychain 写入失败后优先读到了旧 token。
7. **Token 直登**：写死 1 小时有效期且没有 refresh_token，1 小时后必然登出。
8. **其他**：来电等音频中断后不恢复播放；`PosterCache` 每次写入都扫描整个目录；设备码 `slow_down` 应延长轮询而不是判失败；诊断脱敏不覆盖 JSON 形式的 token。
