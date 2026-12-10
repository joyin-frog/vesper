<div align="center">
  <img src="PrivateCinema/Resources.xcassets/AppIcon.appiconset/vesper-256.png" width="96" height="96" alt="Vesper App Icon" />
  <h1>Vesper（暮影）</h1>
  <p><strong>原生 macOS Jellyfin 私人影院客户端</strong></p>
  <p>优先原始流直出 · 内置 libmpv / Metal 播放内核 · 为 Mac 桌面体验而生</p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-111318?style=flat-square&logo=apple&logoColor=white" height="20" alt="macOS 14.0+" /> <img src="https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white" height="20" alt="Swift 6" /> <img src="https://img.shields.io/badge/Engine-MPVKit%201.0.0-4A5568?style=flat-square" height="20" alt="MPVKit 1.0.0" /> <img src="https://img.shields.io/badge/Version-0.2.2%20Preview-2563EB?style=flat-square" height="20" alt="Version 0.2.2 Preview" /> <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-22C55E?style=flat-square" height="20" alt="MIT License" /></a>
  </p>

  <p>
    <a href="#核心特性">核心特性</a> ·
    <a href="#界面预览">界面预览</a> ·
    <a href="#快捷键">快捷键</a> ·
    <a href="#安装与构建">安装与构建</a> ·
    <a href="#当前状态">当前状态</a> ·
    <a href="#文档索引">文档索引</a>
  </p>
</div>

<p align="center">
  <img src="docs/assets/screenshot-home.png" alt="Vesper 首页与继续观看" width="100%" />
</p>

**Vesper** 是一款使用 SwiftUI 原生打造的 macOS Jellyfin 客户端。相比在浏览器或 Electron 套壳里播放，Vesper 优先直接拉取服务器原始媒体流，在 Mac 本机通过内置 **MPVKit（libmpv + Metal / MoltenVK）** 完成解码与渲染，同时保持克制、暗场沉浸的 macOS 原生界面。

> 本项目为独立第三方客户端，与 Jellyfin 官方无隶属关系。

## 界面预览

| 电影库与筛选 | 全画幅沉浸播放 |
| :---: | :---: |
| <img src="docs/assets/screenshot-movies.png" alt="Vesper 电影库" width="100%" /> | <img src="docs/assets/screenshot-player.png" alt="Vesper 播放界面" width="100%" /> |

## 核心特性

### 影院级本地播放引擎
- **零外部依赖内置内核**：通过 Swift Package Manager 锁定内置 `MPVKit 1.0.0`，无需手动安装 Homebrew `mpv`。
- **原始流优先**：默认采用 Direct Play 原始流策略，也支持在设置中显式切换 **Remux（流复制封装）** 或 **兼容转码** 模式。
- **硬件加速与缓冲**：默认启用 `VideoToolbox` 硬件解码与软件回退，支持可配置内存播放缓冲（RAM Buffer）与实时播放诊断面板（`I`）。
- **本地视频直放**：除连接 Jellyfin 外，支持 `⌘O` 或系统「打开方式」直接播放本地视频文件，本地记录不上传服务器。

### 顺手的观影与追剧体验
- **剧集记忆与连播**：按剧集记住音轨与字幕偏好，支持章节跳转、片头/片尾一键跳过（`Tab`）以及下集自动倒计时连播。
- **沉浸播控与迷你模式**：视频在主窗口全画幅播放，按 `Esc` 收起为迷你播控条，不中断当前会话。
- **系统媒体集成**：接入 macOS Now Playing 与键盘媒体键，长按 `→` 支持临时 2× 倍速快进。
- **可靠进度同步**：播放检查点按服务器、账户和媒体源隔离保存，支持离线补偿同步。

### 为 macOS 设计的浏览与检索
- **Obsidian Ambient 暗场视觉**：隐藏标题栏、半透明侧边栏、随封面变化的环境色与影片/剧集/合集/演职员详情页。
- **Spotlight 风格全局搜索（`⌘K`）**：支持中文拼音与本地离线片库快速检索，支持隐藏「继续观看」条目。
- **内置预览片库**：未连接服务器时可直接浏览界面交互与播放布局。

### 隐私与连接安全
- **灵活登录**：支持账号密码与 **Quick Connect**，支持配置备用服务器地址并校验同一服务器 ID。
- **凭证与数据隔离**：Token 仅存系统 Keychain（密码不落盘）；搜索历史、隐藏续看与离线目录缓存按「服务器 + 账户」隔离，退出登录自动清理当前账户数据。
- **默认安全边界**：API 与媒体地址强制同源校验，远端播放启用 TLS 证书校验并禁用不安全重定向；诊断日志导出自动遮蔽常见凭证与 Token。详见 [隐私与本地数据](PRIVACY.md)。

## 快捷键

| 场景 | 快捷键 | 功能 |
| --- | --- | --- |
| 全局 | `⌘K` | 打开 Spotlight 全局搜索 |
| 全局 | `⌘O` | 打开本地视频文件 |
| 全局 | `⌘,` | 打开设置 |
| 全局 | `⌘R` | 刷新当前页面 |
| 全局 | `⌃⌘S` | 切换侧边栏 |
| 播放器 | `Space` / `K` | 播放 / 暂停 |
| 播放器 | `←` / `→` | 后退 / 快进 10 秒（**长按 `→` 临时 2× 倍速**） |
| 播放器 | `⇧←` / `⇧→` | 后退 / 快进 30 秒 |
| 播放器 | `J` / `L` | 后退 / 快进 15 秒 |
| 播放器 | `↑` / `↓` / `M` | 调节音量 / 静音 |
| 播放器 | `Tab` | 跳过当前片头 / 片尾 |
| 播放器 | `E` / `[` / `]` | 选集列表 / 上一集 / 下一集 |
| 播放器 | `F` / `I` / `Esc` | 全屏 / 播放诊断 / 收起浮层或最小化到迷你播控 |

## 安装与构建

### 下载预览版

前往 [GitHub Releases](https://github.com/joyin-frog/vesper/releases) 下载 `Vesper-*-macos-universal.dmg`（或 `.zip`）并拖入 `Applications`。

> 当前预览构建采用 ad-hoc 签名，尚未完成 Apple Developer ID 签名与公证。首次打开若被 macOS Gatekeeper 拦截，可在终端执行 `xattr -dr com.apple.quarantine /Applications/Vesper.app`，或在「系统设置 → 隐私与安全性」点击「仍要打开」。

### 从源码构建

#### 环境要求
- **当前验证环境**：macOS 27.0（Apple Silicon）、Xcode 27.0、Swift 6
- **工程部署目标**：macOS 14.0+（Release 支持构建 `arm64 + x86_64` 通用二进制）
- **网络要求**：首次构建需联网由 SPM 下载锁定版本的 `MPVKit 1.0.0` XCFramework（体积较大）

#### 使用 Xcode 运行

```sh
git clone https://github.com/joyin-frog/vesper.git
cd vesper
open PrivateCinema.xcodeproj
```

选择 `PrivateCinema` scheme 和 `My Mac`，按 `⌘R` 即可编译运行。

<details>
<summary><strong>命令行构建与本地验证命令</strong></summary>

构建通用 Release 版本：

```sh
xcodebuild -resolvePackageDependencies \
  -project PrivateCinema.xcodeproj -scheme PrivateCinema \
  -derivedDataPath DerivedData -onlyUsePackageVersionsFromResolvedFile

xcodebuild -project PrivateCinema.xcodeproj -scheme PrivateCinema \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath DerivedData -disableAutomaticPackageResolution \
  -onlyUsePackageVersionsFromResolvedFile 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO build

open DerivedData/Build/Products/Release/Vesper.app
```

运行与 CI 一致的仓库检查、单元测试和通用构建验证：

```sh
python3 tools/check-repository.py
bash tools/ci/verify-macos.sh
```

> 默认验证产物与日志输出在 `DerivedData/CI/`，可通过 `VESPER_DERIVED_DATA_PATH`、`VESPER_PACKAGES_PATH` 和 `VESPER_REPORTS_PATH` 自定义路径。`tools/player-lab/verify-decode.sh` 为独立 FFmpeg / VideoToolbox 解码实验脚本，需本机安装 `ffmpeg` / `ffprobe`。

</details>

## 当前状态

- **开发预览阶段**：当前代码基线为 **0.2.2 / Build 3**（由 [Config/Version.xcconfig](Config/Version.xcconfig) 统一管理），GitHub Releases 提供 CI 自动打包的 ad-hoc 签名通用预览构建（尚未完成 Developer ID 签名与公证）。
- **兼容与实机验收边界**：54 项自动化测试与 `arm64 + x86_64` 通用构建已通过；macOS 14 低版本、Intel 实机、真实高码率 NAS 长片与 HDR10 / Dolby Vision 色彩输出仍在实机验证中，详见 [验证与兼容边界](docs/03-engineering/VALIDATION.md)。
- **演示素材说明**：「预览片库」中的演示数据与部分历史评审素材的再分发核查仍在进行，详见 [公开前待决事项](docs/04-release/OPEN_SOURCE_DECISIONS.md)。

## 文档索引

| 文档 | 内容 |
| --- | --- |
| [架构说明](docs/03-engineering/ARCHITECTURE.md) | 目录职责、MPVKit/Metal 渲染管线、账户隔离与网络策略 |
| [验证与兼容边界](docs/03-engineering/VALIDATION.md) | 已通过验证、已知警告与待实机验收矩阵 |
| [设计系统](docs/02-design/DESIGN_SYSTEM.md) | Obsidian Ambient v2 视觉规范与原型入口 |
| [产品需求](docs/01-product/PRD.md) · [路线图](docs/01-product/ROADMAP.md) | 产品定位与后续版本规划 |
| [变更记录](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) | 版本基线、开发约定与 PR 规范 |
| [隐私说明](PRIVACY.md) · [安全报告](SECURITY.md) | 本地数据存储位置、清理范围与漏洞反馈指引 |
| [完整文档目录](docs/README.md) | 区分当前实现、规划与历史设计资料的总索引 |

## 许可证与声明

- 本项目由 gyro 创作的自有源代码与文档采用 [MIT License](LICENSE)。
- 第三方依赖（如 MPVKit、libmpv、FFmpeg 等）保留各自原许可证，品牌图形及演示素材的许可边界详见 [许可适用范围](LICENSE_SCOPE.md) 与 [第三方依赖记录](THIRD_PARTY_NOTICES.md)。
