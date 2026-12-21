# 架构概览

## 分层与目录

依赖严格自上而下：`App -> Features (macOS / iOS) -> Providers & Playback -> Domain`。

| 目录 | 职责 |
| --- | --- |
| `PrivateCinema/Domain/` | 平台无关契约（Provider 协议、健康/错误模型、`PlatformCapabilities`） |
| `PrivateCinema/Providers/` | 平台无关外部服务封装、多源字幕调度（`SubtitleAggregator`）与 AI 翻译引擎/缓存 |
| `PrivateCinema/Playback/` | MPVKit/Metal 跨平台播放引擎、会话状态机、智能双语与时间轴对齐 |
| `PrivateCinema/Jellyfin/` / `Enrichment/` / `Ratings/` | Jellyfin API、本地缓存索引、TMDB 元数据与外部评分 |
| `PrivateCinema/DesignSystem/` | 跨平台颜色/组件 Token（`VesperDesign.swift`）与原生窗口壳 |
| `PrivateCinema/Features/` | macOS 视图与 `Features/iOS/` 原生 iOS/iPadOS 视图 |
| `PrivateCinema/App/` | 应用入口、菜单栏、`VesperStore` 与平台能力注入 |

## 非显式约束（读单文件不易察觉的决策）

- **Bundle ID 保持稳定**：macOS 为 `local.privatecinema.macos`、iOS 为 `local.privatecinema.ios`，避免改动导致既有用户 Keychain 与偏好丢失。
- **内置 MPVKit 1.0.0**：静态链接 libmpv/FFmpeg，不依赖 Homebrew `mpv`；内置 FFmpeg 不含 PNG 编码器，截图走系统 ImageIO。
- **安全与隔离**：所有凭证仅存 Keychain，导出配置剥离全部密钥；缓存、搜索索引、字幕与轨道记忆按服务器和账户隔离，具体边界见 [PRIVACY.md](../../PRIVACY.md)。
- **构建矩阵**：`tools/ci/verify-macos.sh` 跑全单测与 `arm64 + x86_64` Release；`tools/ci/verify-ios.sh` 无签名验证 iOS Simulator Debug 与 iOS Device arm64 Release。
