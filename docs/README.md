# 文档索引

本仓库同时保留当前实现、产品规划和历史评审资料。**当前开发基线是 0.2.2 / Build 3，未发布；需求/路线图的文档修订号和设计代次 v2 均不是应用版本。**

## 当前实现与维护入口

| 文档 | 用途 |
| --- | --- |
| [README](../README.md) | 构建、运行和快捷键 |
| [架构](03-engineering/ARCHITECTURE.md) | 目录职责、MPVKit 渲染和账户数据 |
| [验证记录](03-engineering/VALIDATION.md) | 已执行验证、仍待验证的兼容性 |
| [设计系统](02-design/DESIGN_SYSTEM.md) | Obsidian Ambient v2 参考与生产实现入口 |
| [贡献说明](../CONTRIBUTING.md) | 本地检查、提交和 PR 约定 |
| [MIT License](../LICENSE) · [许可适用范围](../LICENSE_SCOPE.md) | 自有代码和文档授权，第三方依赖与品牌/演示素材边界 |
| [发布准备](04-release/RELEASE_CHECKLIST.md) | 公开源码与分发二进制的不同门槛 |
| [待决事项](04-release/OPEN_SOURCE_DECISIONS.md) | 已完成的 MIT 决策，以及素材、品牌与发行待决事项 |

## 产品规划

[PRD](01-product/PRD.md)与[路线图](01-product/ROADMAP.md)中的版本列表示计划范围，不是完成清单。路线图修订 2.0.0 保留桌面端不做视频下载、双字幕延后、观影档案纳入 v1.0 的安排；已有 v0.5 实现仍需逐项验收；代码和验证记录优先用于判断当前能力。

## 历史设计与验证

- [旧信息架构](02-design/INFORMATION_ARCHITECTURE.md)、[旧用户流程](02-design/USER_FLOW.md)、[旧 UI 规范](02-design/UI_SPEC.md)：保留早期 MVP 的交互背景，独立播放器等描述不再代表当前行为。
- [Cinema Graphite](02-design/archive/DESIGN_SYSTEM_GRAPHITE.md)、[最早设计草案](02-design/source/DESIGN_SYSTEM_DRAFT.md)、`02-design/design-tokens.json`、`02-design/review/`：旧设计资料；不用于新增界面的视觉决策。
- [Vesper v2 原型与品牌画板](02-design/vesper-redesign/README.md)：当前视觉参考，原型含演示内容及历史品牌候选，功能支持以应用实现为准。
- [2026-12-09 PlayerLab](03-engineering/validation/2026-12-09-playerlab.md)：旧 Homebrew libmpv 路线的验证，不能替代当前 MPVKit 的播放回归。

仓库内决策应写入文档或变更日志，避免依赖外部读者无法访问的私人聊天链接。
