# 公开前需要维护者决定的事项

状态：自有代码和文档已正式采用 **MIT**，版权署名为 `Copyright (c) 2026 gyro`，见[LICENSE](../../LICENSE)和[许可适用范围](../../LICENSE_SCOPE.md)。品牌具体授权、影视素材与发行事项仍待确认；添加 LICENSE 不意味着当前应用已完成公开或发行准备。

## 1. 自有代码与文档许可证

维护者确认自有代码和自有文档正文采用 MIT，版权署名为 gyro，正式标准文本已添加。MPVKit、FFmpeg 等第三方内容保留原许可；品牌图形和授权未明的影视素材不纳入本次 MIT 授权。

| 事项 | 当前结论 | 仍需处理 |
| --- | --- | --- |
| 自有代码许可证 | MIT；`Copyright (c) 2026 gyro` | 正式 LICENSE 已添加 |
| 自有文档是否沿用代码许可 | 沿用 MIT | 正文与嵌入的第三方内容、品牌图形分开说明 |
| Vesper 名称、Logo、App Icon | 品牌单独管理，不纳入本次 MIT 授权 | 具体使用许可与权利归属仍待确认；本次不授予商标或官方背书权 |

MIT 条件见[许可说明](https://choosealicense.com/licenses/mit/)。第三方依赖保留各自的许可和合规要求，见[第三方记录](../../THIRD_PARTY_NOTICES.md)。

## 2. 素材来源与处置

下列内容目前未在仓库中找到足够的来源/授权证明，需要确认作者、获取渠道、许可版本、是否允许再分发以及署名要求。保留文件不等于完成授权。

| 范围 | 内容 | 需要决定 |
| --- | --- | --- |
| `PrivateCinema/Resources.xcassets/art-demo-*.imageset/` | 影视海报、横幅剧照，逐项清单见下方 | 提供授权记录，或替换为原创/明确可再分发素材 |
| `PrivateCinema/DesignSystem/vesper-demo.json` | 影片名、剧情简介和示例评分等 | 确认文案来源；必要时改为自写的虚构内容 |
| `docs/02-design/review/assets/` | 旧评审使用的图片 | 保留并说明来源，或替换/移除 |
| `docs/02-design/review/frames/` | 可能嵌有第三方图片的截图 | 随原图片一并核查，不能仅删除原图 |
| `docs/02-design/vesper-redesign/prototype/` | 原型中的演示内容 | 与应用演示数据使用一致的授权策略 |
| `PrivateCinema/Resources.xcassets/BrandMark.imageset/`、`AppIcon.appiconset/`、`docs/02-design/vesper-redesign/brand/assets/` | 产品图标和 Vesper/Aurelia/Marquee 品牌方案 | 确认创作来源、权利归属及允许复用的范围 |

若选择移除不可公开素材，还需核查 Git 历史；不要默认只删除工作区文件即可。任何历史重写需另行安排，本轮没有执行。

### 演示图像清单

- `art-demo-andor-wide.imageset`：来源与授权待确认。
- `art-demo-andor.imageset`：来源与授权待确认。
- `art-demo-arrival-wide.imageset`：来源与授权待确认。
- `art-demo-arrival.imageset`：来源与授权待确认。
- `art-demo-blossoms-wide.imageset`：来源与授权待确认。
- `art-demo-blossoms.imageset`：来源与授权待确认。
- `art-demo-br2049-wide.imageset`：来源与授权待确认。
- `art-demo-br2049.imageset`：来源与授权待确认。
- `art-demo-dune-wide.imageset`：来源与授权待确认。
- `art-demo-dune.imageset`：来源与授权待确认。
- `art-demo-fall-wide.imageset`：来源与授权待确认。
- `art-demo-fall.imageset`：来源与授权待确认。
- `art-demo-interstellar-wide.imageset`：来源与授权待确认。
- `art-demo-interstellar.imageset`：来源与授权待确认。
- `art-demo-oppenheimer-wide.imageset`：来源与授权待确认。
- `art-demo-oppenheimer.imageset`：来源与授权待确认。
- `art-demo-pastlives-wide.imageset`：来源与授权待确认。
- `art-demo-pastlives.imageset`：来源与授权待确认。
- `art-demo-poorthings-wide.imageset`：来源与授权待确认。
- `art-demo-poorthings.imageset`：来源与授权待确认。
- `art-demo-severance-wide.imageset`：来源与授权待确认。
- `art-demo-severance.imageset`：来源与授权待确认。
- `art-demo-threebody-wide.imageset`：来源与授权待确认。
- `art-demo-threebody.imageset`：来源与授权待确认。

## 3. 第三方二进制与发行策略

当前选择普通 MPVKit 1.0.0，未选择 MPVKit-GPL。上游声明普通制品为 LGPLv3；本地 libmpv/FFmpeg macOS 制品是静态 archive。详见[依赖记录](../../THIRD_PARTY_NOTICES.md)。

需要决定首轮只公开源码，还是同时分发应用。若分发二进制，需准备对应源码、构建参数、许可文本和静态链接重新组合安排；完整流程应验证后再提供下载。

## 4. 维护与公开身份

- 版权署名已确认使用 `gyro`；公开仓库初始提交已改用 `gyro` 与 GitHub noreply 邮箱（如需关联个人 GitHub 主页，推送前可按账号设置中的精确 noreply 邮箱修正）。
- 安全问题采用 GitHub 私密漏洞报告还是专用邮箱；没有真实入口前不填写占位地址。
- 首个公开 Alpha 版本的范围、长期 Bundle ID，以及是否保留旧数据迁移。

本轮保持应用基线 0.2.2 / Build 3，不创建版本标签。维护者决定以上事项后，再完成[发布检查表](RELEASE_CHECKLIST.md)。
