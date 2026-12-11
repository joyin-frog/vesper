# AGENTS.md

Vesper（暮影）是原生 macOS SwiftUI + AppKit Jellyfin 客户端，工程为 `PrivateCinema.xcodeproj`（scheme `PrivateCinema`），播放内核通过 SPM 锁定内置 `MPVKit 1.0.0`（不依赖 Homebrew `mpv`）。架构概览见 [docs/03-engineering/ARCHITECTURE.md](docs/03-engineering/ARCHITECTURE.md)。

## 设计与界面改动

- 修改任何 UI、布局、样式或动效前，**必须先阅读 [DESIGN.md](DESIGN.md)**（Obsidian Ambient Cinema v2）。
- 颜色、圆角、间距等优先复用 `PrivateCinema/DesignSystem/VesperDesign.swift` 中的 `Cinema.*` Token，避免在业务视图硬编码零散数值；机械红线（硬编码 RGB、`.plain` 按钮 `.focusEffectDisabled()`、横向 `ScrollView` 隐藏滚动槽与 `.fixedSize`）由 `tools/check-repository.py` 自动拦截。
- **轻重分层验收**：日常 UI 改动只需自查本次涉及的用户路径接缝（加载/空态/报错、键盘与 `Esc` 退路、`960×620` 窄窗），交互状态机改动同步补单测；仅在大改版或发正式版前再做全量端到端走查。

## 工程红线

- **版本单一来源**：应用版本与构建号只修改 [Config/Version.xcconfig](Config/Version.xcconfig)（`MARKETING_VERSION`、`CURRENT_PROJECT_VERSION`），不要在 `project.pbxproj` 中覆写。
- **依赖锁定**：保持 `project.pbxproj` 的 `exactVersion` 与 [Package.resolved](PrivateCinema.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) 一致；调整第三方依赖时同步更新 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- **安全与隐私**：Token 仅存 Keychain、密码不落盘；搜索历史/隐藏续看/离线目录按服务器与账户隔离；测试必须使用独立 `UserDefaults` suite 与临时目录，禁止写入真实服务器地址、Token 或私人媒体路径。
- **文档校验**：所有 Markdown 相对链接必须有效，禁止写入私人会话链接；提交前确保不泄露个人路径或凭证。

## 本地验证

- **迭代期快速验证**（多轮修改中，避免反复触发双架构 Release 编译与冗长日志）：

```sh
python3 tools/check-repository.py
xcodebuild -project PrivateCinema.xcodeproj -scheme PrivateCinema -derivedDataPath DerivedData \
  -clonedSourcePackagesDirPath DerivedData/SourcePackages -onlyUsePackageVersionsFromResolvedFile \
  -disableAutomaticPackageResolution -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
  -parallel-testing-enabled NO test
```
（定向改动可追加 `-only-testing:PrivateCinemaTests/<TestClass>` 进一步提速；读取超长源文件时优先搜索定位后局部阅读。）

- **提交 / 提 PR 前全量验证**（最后统一执行一次，覆盖全部单测与通用架构 Release 编译）：

```sh
python3 tools/check-repository.py
bash -n tools/ci/verify-macos.sh tools/ci/package-macos-release.sh tools/player-lab/verify-decode.sh
bash tools/ci/verify-macos.sh
```

> `PrivateCinema.xcodeproj` 使用文件夹同步组（`PBXFileSystemSynchronizedRootGroup`），新增 Swift 文件放在对应目录下即可被工程识别。

## 分支与 PR 流程

- `main` 已开启保护，**禁止直接推送 `main` 或强推**；所有改动从最新 `main` 切短期分支（`feat/`、`fix/`、`docs/`、`ci/`、`chore/`）。
- 提交并推送分支后提 PR（`gh pr create --fill`），等待 `Repository checks` 与 `Xcode 27 tests and universal Release build` 两项 CI 绿灯后以 **Squash** 方式合并（`gh pr merge --auto --squash --delete-branch`）。

## 发版步骤

1. 切出 `chore/release-<version>` 分支，在 [Config/Version.xcconfig](Config/Version.xcconfig) 更新 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`，同步更新 [CHANGELOG.md](CHANGELOG.md)。
2. 运行上方验证命令，提 PR 并等 CI 绿灯后合并入 `main`。
3. 切回 `main` 拉取最新提交，打注解标签并推送（tag 基础版本号必须与 `MARKETING_VERSION` 一致；含 `-` 后缀如 `-preview.1` / `-beta.1` 会自动标记为 Pre-release；`v*` 标签受保护，推送后不可删除或覆写）：

```sh
git switch main && git pull
git tag -a v0.2.3 -m "Vesper v0.2.3"
git push origin v0.2.3
```

推送 `v*` tag 后，[.github/workflows/release.yml](.github/workflows/release.yml) 会自动在 `xcode-27` 执行检查、测试、通用 Release 编译，并通过 [tools/ci/package-macos-release.sh](tools/ci/package-macos-release.sh) 打包 `.dmg`、`.zip` 与 `SHA256SUMS.txt` 发布到 GitHub Releases。
