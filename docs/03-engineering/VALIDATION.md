# 验证与兼容边界

记录日期：2026-12-10。应用基线 0.2.2 / Build 3，尚未发布公开版本。这里区分自动化验证与实机播放验收，不把配置值当作输出正确性的证据。

## 本轮验证

环境：Apple Silicon、macOS 27.0、Xcode 27.0（27A266a）、Swift 6。

| 检查 | 结果与边界 |
| --- | --- |
| 原生 Debug 构建与 XCTest | 54 个测试通过，0 失败；覆盖核心请求、播放控制、音频路由、账户隐私与版本请求头 |
| 通用 Release 构建 | arm64 + x86_64 通用二进制通过 `verify-macos.sh` 构建；使用 ad-hoc 签名 |
| 干净源码副本 | 早期 159 文件副本曾通过 46 项测试与通用 Release 构建，Debug/Release 的 Info.plist 均为 0.2.2 / Build 3；最终提交后仍需在干净克隆中验证首次联网解析 |
| 账户隔离 | 验证同服不同用户、同名用户不同服务器、重建状态后的持久化、退出清理及不删除其他账户记录 |
| 升级与预览 | 验证旧全局数据清除，预览/未登录操作不写入账户记录 |
| 版本 | Debug/Release 从 Version.xcconfig 读取，Jellyfin 请求头与构建 Info.plist 一致 |
| 仓库检查 | 本地 Markdown 文件链接、私人聊天链接、唯一版本配置和精确依赖锁定检查 |
| CI 静态检查 | actionlint 与 Bash 语法检查通过；尚未在 GitHub 远端执行 |

执行入口为 `python3 tools/check-repository.py` 和 `bash tools/ci/verify-macos.sh`。后者输出环境、解析、测试、Release 日志及 `.xcresult`，默认放在 `DerivedData/CI/run.*/`。这些本机生成材料不提交仓库。

本机和干净源码副本验证复用已下载的 MPVKit 制品，没有复用副本外的 app 编译产物；这不代表从最终 Git 提交全新克隆及首次联网下载已经验收。GitHub CI 在新的工作区解析锁定依赖，远端首次通过应在公开前另行确认。

## 当前警告

- `MPVMetalSurface.swift` 的 `nonisolated(unsafe)` 出现编译器冗余提示；直接移除会触发 region isolation 的数据竞争诊断，因此暂保留原桥接方式，后续与线程模型一起审查。
- 无 AppIntents 依赖时的元数据提取跳过提示不影响本次测试与构建。
- 本机测试宿主可能输出系统服务连接提示；本轮 XCTest 结果为全部通过。

## 尚未验收

- macOS 14 最低部署目标的运行兼容性，以及 Intel 实机播放。
- 当前 MPVKit 渲染路线上的真实 NAS、高码率 REMUX、两小时长片、网络中断恢复和同步冲突。
- HDR10 / Dolby Vision 在 SDR、XDR 与外接 HDR 显示器上的实际色彩输出；不能因启用 mpv 参数就宣称完整支持。
- TrueHD / DTS-HD、复杂 ASS、PGS、外挂字幕和多轨切换的完整样本矩阵。
- Developer ID 签名、公证、独立机器安装，以及第三方静态链接的完整重建交付。

2026-12-09 的旧路线实验结果见[PlayerLab 历史记录](validation/2026-12-09-playerlab.md)，不用于勾选当前新内核的验收门槛。

## CI 环境依据

工作流采用官方 `xcode-27` arm64 hosted runner，并选择 Xcode 27.0。标签与安装路径核对于 [runner-images 可用镜像](https://github.com/actions/runner-images#available-images)和 [Xcode 27 镜像软件清单](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)。镜像会更新；上游移除工具链时应显式更新 CI 与此记录。
