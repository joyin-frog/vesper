# 许可适用范围

本项目由 gyro 创作并有权授权的源代码和文档采用 [MIT License](LICENSE)，版权署名为 `Copyright (c) 2026 gyro`。以下说明区分不同内容的许可归属，不修改 MIT 标准文本，也不对 MIT 覆盖的代码和文档增加使用限制。

## 自有代码和文档：MIT

除另有明确声明或属于下述例外外，MIT 适用于本项目自有的：

- `PrivateCinema/` 中的应用源代码、`PrivateCinemaTests/` 中的测试代码。
- `tools/` 脚本、`Config/` 与 `.github/` 中的自有配置及工作流。
- Xcode 工程配置、自有设计令牌，以及原型中的自有 HTML、CSS 和 JavaScript 代码。
- 根目录文档（包括 `README.md`、`DESIGN.md`、贡献、安全、隐私等说明）与 `docs/` 中的自有文档正文。

可以按 MIT 条件使用、修改、分发或商业使用这些内容，分发时保留要求的版权和许可声明。文档、原型或源码中嵌入的第三方内容和品牌图形仍适用以下边界；它们不会因所在文件采用 MIT 而自动获得相同授权。

## 第三方依赖和引用：保留原许可

MPVKit、libmpv、FFmpeg 及其传递依赖保留各自的版权和许可证，本项目的 MIT 不将它们重新许可为 MIT。经 Swift Package Manager 下载的源码、XCFramework、构建缓存，以及原型从远端加载的第三方脚本，同样适用各自条款。

文档中引用的第三方文字、代码片段和图片，如有单独声明，遵循对应权利人的许可；本项目只对有权授权的自有部分授予 MIT。

依赖版本、来源和仍待完成的发行核查见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。分发包含这些组件的应用二进制时，仍须分别满足适用的声明、源码提供、重新链接等要求。添加本项目 LICENSE 不代表第三方二进制的发行核查已经完成。

## 品牌名称、Logo 与图标：不纳入本次 MIT 授权

Vesper（暮影）及历史候选 Aurelia、Marquee 的品牌名称、Logo、App Icon 和菜单栏标志作为品牌标识单独管理。本次 MIT 授权不授予商标或官方背书权，也不另行授予这些品牌图形的复制、修改或再分发许可；其来源、权利归属和具体授权仍待确认。

品牌图形的范围包括以下目录中的 PNG、SVG 等图形，以及它们在原型、截图和源代码中的内嵌副本：

- `PrivateCinema/Resources.xcassets/BrandMark.imageset/`
- `PrivateCinema/Resources.xcassets/AppIcon.appiconset/`
- `docs/02-design/vesper-redesign/brand/assets/`

用于布局或绘制界面的自有组件代码仍按 MIT 授权；这不自动授予所呈现品牌图形的使用权。需要复用品牌素材时，应另行取得适当授权，或在衍生产品中替换为自己的品牌。

## 影视演示素材：授权待核实，不纳入本次 MIT 授权

以下内容尚未完成来源及再分发依据核查，不能把它们视为 MIT 素材：

- `PrivateCinema/Resources.xcassets/art-demo-*.imageset/` 中的海报和剧照。
- `PrivateCinema/DesignSystem/vesper-demo.json` 中待核实来源的影视简介、评分等演示内容。
- `docs/02-design/review/assets/` 的图片、`review/frames/` 中包含这些内容的截图。
- 其他原型、品牌画板或文档中嵌入的上述影视内容。

这些素材的权利由相应权利人持有；文件保留在仓库中不构成再分发授权。公开仓库或分发应用前，应完成核查，或替换、移除无法确认授权的内容。具体清单见[公开前待决事项](docs/04-release/OPEN_SOURCE_DECISIONS.md)。
