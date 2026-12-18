# AGENTS.md

Vesper（暮影）是原生 macOS（14.0+）与 iOS/iPadOS（17.0+）SwiftUI Jellyfin 客户端，工程为 `PrivateCinema.xcodeproj`（scheme `PrivateCinema` / `PrivateCinemaIOS`），播放内核通过 SPM 锁定内置 `MPVKit 1.0.0`（不依赖 Homebrew `mpv`）。架构概览见 [docs/03-engineering/ARCHITECTURE.md](docs/03-engineering/ARCHITECTURE.md)。

## 工程原则与底线

- **先读设计规范**：修改 UI、布局、样式或动效前先读 [DESIGN.md](DESIGN.md)，优先使用 `Cinema.*` / `ObsidianPlayer.*` 语义 Token，保持亮暗双模式自适应与原生极简气质。
- **高内聚与地道 SwiftUI**：按领域与职责自然拆分文件与模块，保持高内聚，不为行数阈值机械搬家；局部临时视图状态直接使用标准 `@State`，复杂或跨视图状态使用 `@Observable` / `@StateObject`。
- **架构边界**：`PrivateCinema/Domain/` 与 `PrivateCinema/Providers/` 保持 100% 平台无关（禁止 `import AppKit` / `import UIKit` 及 `#if os(...)`，通过 `PlatformCapabilities` 注入差异）。
- **版本与依赖**：版本号与构建号单一来源为 [Config/Version.xcconfig](Config/Version.xcconfig)（禁止在 `project.pbxproj` 覆写）；保持 `project.pbxproj` 的 `exactVersion` 与 [Package.resolved](PrivateCinema.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 一致，变更依赖时同步更新 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- **安全与测试隔离**：Token / API Key 仅存系统 Keychain、密码不落盘、配置导出不包含任何密钥；缓存与历史按服务器和账户隔离；单元测试必须使用独立 `UserDefaults` suite 与临时目录，并通过 `XCTestConfigurationFilePath` 跳过真实 Keychain 与网络请求（避免触发系统钥匙串弹窗）。
- **自动守卫（`tools/check-repository.py`）**：只锁定高价值硬底线（Markdown 相对链接、版本单一来源、依赖锁、`Domain`/`Providers` 平台纯净度、无硬编码 RGB / `.preferredColorScheme(.dark)` 泄漏、`.plain` 按钮 `.focusEffectDisabled()`）。
- **轻重分层验收**：日常改动自查加载/空态/报错、键盘与 `Esc` 退路及 `960×620` 窄窗，核心状态机补单测；提 PR 或发版前跑全量验证。

## 本地验证

- **迭代期快速验证**：

```sh
python3 tools/check-repository.py
xcodebuild -project PrivateCinema.xcodeproj -scheme PrivateCinema -derivedDataPath DerivedData \
  -clonedSourcePackagesDirPath DerivedData/SourcePackages -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
  -parallel-testing-enabled NO test
```
（定向验证可追加 `-only-testing:PrivateCinemaTests/<TestClass>`。）

- **提 PR / 发版前全量验证**（全单测 + macOS 通用架构 Release 构建 + iOS Simulator/Device 构建）：

```sh
python3 tools/check-repository.py
bash -n tools/ci/verify-macos.sh tools/ci/verify-ios.sh tools/ci/package-macos-release.sh tools/player-lab/verify-decode.sh
bash tools/ci/verify-macos.sh
bash tools/ci/verify-ios.sh
```

> 工程使用 `PBXFileSystemSynchronizedRootGroup`，新增 Swift 文件放进对应目录即可自动识别。

## 分支、PR 与发版

- `main` 受保护，**禁止直推或强推**；所有改动从最新 `main` 切短期分支（`feat/`、`fix/`、`docs/`、`ci/`、`chore/`），推送后提 PR（`gh pr create --fill`），待 CI 绿灯后以 Squash 合并（`gh pr merge --auto --squash --delete-branch`）。
- **发版**：切 `chore/release-<version>` 更新 [Config/Version.xcconfig](Config/Version.xcconfig) 与 [CHANGELOG.md](CHANGELOG.md)，通过全量验证并合入 `main` 后，在最新 `main` 打注解标签并推送（tag 需与 `MARKETING_VERSION` 一致，含 `-` 后缀自动标为 Pre-release，`v*` 标签推送后不可删改）：

```sh
git switch main && git pull
git tag -a v1.1.1 -m "Vesper v1.1.1"
git push origin v1.1.1
```

推送后 [.github/workflows/release.yml](.github/workflows/release.yml) 自动构建并通过 [tools/ci/package-macos-release.sh](tools/ci/package-macos-release.sh) 发布 `.dmg`、`.zip` 与 `SHA256SUMS.txt` 至 GitHub Releases。
