# AGENTS.md

Vesper（暮影）：原生 macOS 14+ / iOS & iPadOS 17+ SwiftUI Jellyfin 客户端，工程 `PrivateCinema.xcodeproj`（scheme `PrivateCinema` / `PrivateCinemaIOS`，`PBXFileSystemSynchronizedRootGroup` 新增文件自动识别），播放内核通过 SPM 锁定内置 `MPVKit 1.0.0`。高层分层见 [ARCHITECTURE.md](docs/03-engineering/ARCHITECTURE.md)。

## 底线（仅锁不可逆边界）

- **视觉一致**：改 UI 前先看 [DESIGN.md](DESIGN.md)，优先用 `VesperDesign.swift` 的语义 Token 与原生 SwiftUI / HIG 控件。
- **平台纯净**：`PrivateCinema/Domain/` 与 `PrivateCinema/Providers/` 严禁 `import AppKit` / `import UIKit` 及 `#if os(...)`（平台差异由 `PlatformCapabilities` 注入）。
- **版本与依赖**：版本号单一来源为 [Config/Version.xcconfig](Config/Version.xcconfig)（禁改 `project.pbxproj`）；`exactVersion` 与 [Package.resolved](PrivateCinema.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 保持一致，改依赖同步 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- **安全与测试隔离**：密钥仅存系统 Keychain、密码不落盘、配置导出零密钥；缓存按账户隔离；单测用独立 `UserDefaults` suite / 临时目录，并凭 `XCTestConfigurationFilePath` 跳过真实 Keychain 与网络。
- **分支与发版**：`main` 受保护（禁直推/强推），切短期分支提 PR（`gh pr create`）待 CI 绿灯 Squash 合并。发版在 `chore/release-<ver>` 更新 `Version.xcconfig` 与 [CHANGELOG.md](CHANGELOG.md)，合入后在 `main` 推 `v<ver>` 注解标签触发 [.github/workflows/release.yml](.github/workflows/release.yml)。

## 验证命令

```sh
# 迭代期快速验证（可追加 -only-testing:PrivateCinemaTests/<TestClass>）
python3 tools/check-repository.py
xcodebuild -project PrivateCinema.xcodeproj -scheme PrivateCinema -derivedDataPath DerivedData \
  -clonedSourcePackagesDirPath DerivedData/SourcePackages -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
  -parallel-testing-enabled NO test

# 提 PR / 发版前全量验证
python3 tools/check-repository.py && bash tools/ci/verify-macos.sh && bash tools/ci/verify-ios.sh
```
