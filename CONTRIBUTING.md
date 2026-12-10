# 参与开发

当前仍处于公开前整理阶段，自有代码和文档采用 [MIT License](LICENSE)，版权署名为 gyro。第三方依赖、品牌和演示素材不因本项目采用 MIT 而改为 MIT，详见[许可适用范围](LICENSE_SCOPE.md)；素材授权与发行核查仍有[待决事项](docs/04-release/OPEN_SOURCE_DECISIONS.md)。

贡献自有代码或文档时，应确认你有权按本项目的 MIT 条件提交，并保留第三方内容已有的版权、来源和许可说明。不要把未获许可的品牌、图片或文字混入按 MIT 授权的自有内容。

## 环境与检查

使用 Xcode 27.0 和 Swift 6，打开 `PrivateCinema.xcodeproj`，选择 `PrivateCinema` scheme。首次构建需要联网解析锁定的 MPVKit；不需要 Homebrew mpv。命令与兼容边界见 [README](README.md)。

```sh
python3 tools/check-repository.py
bash -n tools/ci/verify-macos.sh tools/player-lab/verify-decode.sh
bash tools/ci/verify-macos.sh
# 可选：已安装 actionlint 时验证工作流
# actionlint .github/workflows/ci.yml
```

共用脚本依次解析锁定依赖、运行原生架构测试、构建通用 Release。失败时检查输出路径中的日志和 `.xcresult`。独立 FFmpeg 解码脚本仅用于专项测试，不等价于 app 内实际播放验证。

## 修改与审查

- 控制一次修改的范围；安全、账户隔离、进度同步和播放策略变更应增加行为回归测试。
- 使用独立的 UserDefaults suite 与临时缓存做测试，不使用真实 NAS、账户、Token 或私人媒体。
- 提交共享 scheme、Xcode 工程、源码和 `Package.resolved`；不要提交 DerivedData、个人 Xcode 设置、运行日志、签名证书和凭证。
- 文档区分实现、规划和历史验证；更新构建流程或播放内核时同步调整说明。对外截图只使用可再分发素材。
- 提交说明沿用 `feat:`、`fix:`、`docs:`、`test:`、`ci:`、`chore:`，范围写组件名；版本号由发布流程管理，避免把路线图版本当成已发布版本。
- PR 描述说明用户可观察的变化、原因、测试与已知限制；界面修改附适当截图，诊断材料先检查隐私。

## 版本与依赖

应用版本只修改 [Config/Version.xcconfig](Config/Version.xcconfig)。Debug/Release 从该文件生成 Info.plist，请求头从运行中 app 的 Bundle 读取。文档修订号、设计 v2 与配置 JSON 的 schema version 独立管理。当前保留 0.2.2 / Build 3，没有创建公开 tag。

升级依赖时同步工程 exactVersion 与锁文件，核查上游许可、制品校验值和回归范围，更新 [THIRD_PARTY_NOTICES](THIRD_PARTY_NOTICES.md)。当前 CI 固定官方 Actions 的完整 SHA，Dependabot 按月建议更新。工作流只读仓库权限，使用 `pull_request`，不向 PR 注入签名密钥或发布凭证。

## 安全问题

潜在漏洞走 [SECURITY](SECURITY.md) 的私密报告流程。普通 Issue 和 PR 不附认证信息、含凭证 URL 或未经检查的日志。
