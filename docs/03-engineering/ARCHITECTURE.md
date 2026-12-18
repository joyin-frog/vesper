# Vesper 当前架构

本文描述当前工作区的内置 MPVKit 实现。构建与测试状态见[验证记录](VALIDATION.md)；早期 Homebrew libmpv 结果保留在[历史记录](validation/2026-12-09-playerlab.md)。

## 目录职责

| 目录 | 职责 |
| --- | --- |
| `PrivateCinema/App/` | macOS/iOS SwiftUI 入口、应用版本、Jellyfin 账户与浏览状态 |
| `PrivateCinema/Jellyfin/` | API、媒体模型、播放协商、HTTPS 路由与目录/图片缓存 |
| `PrivateCinema/Features/` | macOS 桌面端浏览/详情/设置/播放器视图，以及 `Features/iOS/` 原生 iOS/iPadOS 17+ 视图与手势播控 |
| `PrivateCinema/Playback/` | MPVKit/Metal 跨平台桥接、单播放会话、iOS 音频会话、轨道选择、检查点、进度补偿与诊断 |
| `PrivateCinema/DesignSystem/` | `PlatformSupport.swift` 跨平台抽象、视觉令牌、通用组件、环境色与显式启用的预览数据 |
| `PrivateCinemaTests/` | 逻辑、缓存、配置、账户隐私、跨平台支撑与版本回归测试 |
| `Config/Version.xcconfig` | macOS 与 iOS 的 Debug/Release 共同应用版本、构建号 |
| `Config/iOS-Info.plist` | iOS/iPadOS 权限文案、ATS 本地网络/自建服务器策略、后台音频、屏幕方向与本地视频文档类型 |
| `tools/ci/` | 与 GitHub Actions 共用的 macOS（`verify-macos.sh`）与 iOS/iPadOS（`verify-ios.sh`）验证脚本 |

工程包含两个共享 `PrivateCinema` 源码同步目录与锁定 `MPVKit 1.0.0` 依赖的应用 target，产品名称均为 Vesper：
- `PrivateCinema`（scheme `PrivateCinema`，标识 `local.privatecinema.macos`，部署目标 macOS 14.0+）：标识暂不改名，避免影响既有设置和 Keychain。
- `PrivateCinemaIOS`（scheme `PrivateCinemaIOS`，标识 `local.privatecinema.ios`，部署目标 iOS/iPadOS 17.0+，Universal iPhone/iPad）：复用统一 `Version.xcconfig` 与 `AppIcon`（1024×1024 universal 入口），并合并 `Config/iOS-Info.plist`。

## 播放与渲染

- 使用 SPM 精确依赖 MPVKit 1.0.0，提交 `Package.resolved` 固定 revision。不读取 Homebrew libmpv。
- `MPVMetalSurface.swift`（macOS `NSView`）与 `MPVMetalSurface+iOS.swift`（iOS `UIView`）中的 `VesperMetalLayer`（`CAMetalLayer`）通过 `wid` 连接 `vo=gpu-next`、Vulkan/MoltenVK；iOS 端采用固定尺寸 Metal 子层配合 `CATransform3D` 适配旋转与分屏，并在退到后台时挂起/恢复 `vid`、由 `IOSAudioSessionController` 管理 `AVAudioSession` 与防息屏。mpv 命令、事件和属性读取由 `MPVEngine.swift` 放在后台串行队列。
- 默认配置 `hwdec=videotoolbox` 与软件回退；HDR 相关参数在初始化时设置。EDR、HDR10 与 Dolby Vision 的实际显示正确性仍需对应设备和片源验收，配置参数不等于支持承诺。
- 视频占主窗口播放，收起后由迷你播控继续控制同一会话；停止时保存进度并释放播放资源。
- 原始流、流复制封装和兼容转码通过显式播放策略协商；返回的媒体地址检查同源。进度检查点按服务器、用户、影片和媒体源隔离，补偿前检查远端状态。

播放器会话按装载、选轨、进度、快照、上报和播控拆成 `Playback*.swift`；`PlaybackControls` 是可测试的值状态机。字幕延迟与本集片头/片尾跳过记录按影片复位（收起为迷你播控条时不清空），音频延迟保留到退出 App。

`SubtitleTranscoder` 复用 MPVKit 内置 uchardet，将所有文本字幕入口统一转为 UTF-8；`OpenSubtitlesClient` 使用无持久 Cookie 的临时会话并严格校验重定向，仅需从独立 Keychain 服务读取单条 API Key，开启并配置 Key 后由播放栏字幕弹窗打开居中 `PlayerSubtitleSearchModal` 触发。`SubtitleCache` 以服务器、用户、媒体或本地 moviehash 的哈希分区复用下载文件。API 行为依据 [OpenSubtitles 官方接口](https://ai.opensubtitles.com/api-docs)。截图通过快捷键 `S` 触发，由 mpv 的无字幕原始帧配合 `MPVScreenshot` 中的系统 ImageIO 编码输出 PNG；内置 FFmpeg 不含 PNG 编码器，不能使用 `screenshot-to-file` 直接编码。`TrickplayLoader` 按当前媒体源自动检测 Jellyfin 10.9+ Trickplay 雪碧图元数据，并在进度条悬停/拖拽时按需切片展示（受限内存 LRU 缓存，退出播放释放，无数据时静默回退为纯时间胶囊）。

## 账户与数据

- Token 仅写 Keychain；Keychain 写入失败时保留内存会话并提示，下次启动需要重登。密码不持久化。
- 非敏感会话元数据与播放配置写 UserDefaults。搜索历史、隐藏续看列表、按片库独立的排序与筛选偏好（`CatalogPreference`）按服务器和用户组合隔离；退出登录清除当前账户的这三类记录并清空界面状态，其他账户记录保留隔离。
- 升级时清除无法确认归属的旧全局搜索/隐藏记录。未登录和预览模式只在内存记录这些浏览操作；进出预览时切换回对应账户状态。
- 离线目录、`MetadataCache` 与全库本地搜索索引（`LibrarySearchIndex`，预计算简繁与拼音键，支持 `⌘K` 零延迟混合搜索与首页「今晚看什么」随机抽片）均按服务器和用户隔离；退出时异步删除当前账户目录并清理图片缓存。年度观影回顾（`YearReviewLogic` / `YearReviewExporter`）直接按年份读取 Jellyfin 真实已看记录，经 `ImageRenderer` 导出暗房高清 PNG。播放检查点、待同步进度和本地文件历史不因搜索历史清理而删除，具体边界见[隐私说明](../../PRIVACY.md)。

## 网络与诊断

API 使用 ephemeral URLSession 并拒绝自动重定向。播放启用 TLS 校验、禁用 HTTP 重定向和外部 ytdl。非标准 HTTPS 端口的多 IPv4 路由可以通过仅绑定回环、只允许预定 CONNECT 目标的本机代理转发，保留原始 HTTPS 主机名与证书校验。

运行日志限制大小并遮蔽常见认证头、Token、密码和含凭证 URL。脱敏不等于匿名化；导出仍可能包含媒体标题、服务器信息或本地路径。验证日志也可能包含构建机器路径。

## 构建与发行

本地与 CI 使用 `bash tools/ci/verify-macos.sh` 与 `bash tools/ci/verify-ios.sh`：macOS 测试在宿主原生架构执行，Release 显式构建 arm64 + x86_64；iOS/iPadOS 侧无签名验证 `generic/platform=iOS Simulator`（Debug）与 `generic/platform=iOS`（Release arm64），面向个人签名自签/TestFlight 分发。CI 只保留日志，不发布应用。

当前应用使用 ad-hoc 签名；MPVKit 中的 libmpv/FFmpeg 制品包含静态库。第三方许可、对应源码与重新链接安排，以及签名公证均需在二进制发行前完成，见[第三方记录](../../THIRD_PARTY_NOTICES.md)和[发布检查表](../04-release/RELEASE_CHECKLIST.md)。
