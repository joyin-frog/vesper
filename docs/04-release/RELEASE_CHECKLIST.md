# 公开与发布检查表

当前准备公开源码基线；未创建 tag、GitHub Release 或应用分发。不把构建成功等同于完成下列门槛。

## 公开源码前

- [x] 自有代码和文档采用 MIT，添加版权署名 `Copyright (c) 2026 gyro` 的正式 LICENSE。
- [x] 独立说明许可范围，排除第三方依赖、品牌图形与授权未明的影视演示素材。
- [ ] 核实品牌图形的权利归属并决定具体授权；当前未另外授予品牌图形使用许可。
- [ ] 演示图片、文案、原型截图的来源与再分发依据明确；替换或删除无法确认的内容，并评估历史残留。
- [x] 完整纳入播放器迁移源码、旧文件删除、工程配置、共享 scheme、版本配置、测试和 Package.resolved。
- [x] 运行仓库检查、`verify-macos.sh`（54 项测试全通）及 arm64 + x86_64 通用 Release 构建（复用本地已下载的依赖制品缓存）。
- [ ] 从 Git 干净克隆验证首次联网下载与构建。
- [x] 对当前文件与 Git 历史运行秘密扫描，并整理为使用 `gyro` noreply 身份的干净初始提交。
- [x] 在远端首次执行 CI 并确认通过（`ubuntu-24.04` 仓库检查与 `xcode-27` 测试/通用 Release 构建均绿），已为 `main` 与 `v*` tag 配置必需检查与保护规则。
- [x] 配置 GitHub 私密漏洞报告入口，同步更新 SECURITY.md。

## 创建公开版本前

- [ ] 根据验收范围决定首个 Alpha/预发布版本；不从历史提交标题推导版本。
- [ ] 只在 Config/Version.xcconfig 更新应用版本和构建号，同步 CHANGELOG 与发行说明。
- [ ] 记录系统、架构、Xcode、MPVKit revision 和验证结果；未验收能力明确列为限制。
- [ ] 新内核完成真实 NAS 高码率/长片、网络中断、进度冲突、字幕/音轨与 HDR 输出回归。
- [ ] 明确 macOS 最低版本、Intel 运行支持及已知问题；通用编译成功不代表运行已验收。

## 分发应用二进制前

- [ ] 核实每个内置组件的许可证、版权、对应源码版本和构建参数，提供需要的许可文本与源码交付方式。
- [ ] 完成静态链接依赖的重新链接安排及可复现验证；更新 THIRD_PARTY_NOTICES 和 app 内致谢。
- [ ] 确定长期 Bundle ID 与现有 UserDefaults/Keychain 的迁移方案。
- [ ] 完成 Developer ID 签名、公证、staple 与独立机器安装/启动检查。
- [ ] 生成并校验安装包校验值，验证包中没有私人配置、凭证或开发日志。

CI 工作流只上传日志；推送 `v*` tag 时由 `.github/workflows/release.yml` 自动打包通用 `.dmg`/`.zip` 及 `SHA256SUMS.txt` 并发布 GitHub Release（含 `-` 后缀的 tag 自动标记为 Pre-release）。许可证与素材待决事项见[决策表](OPEN_SOURCE_DECISIONS.md)。
