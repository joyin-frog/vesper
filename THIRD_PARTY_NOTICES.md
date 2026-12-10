# 第三方依赖与素材记录（待完成发行核查）

本项目自有代码和文档采用 [MIT License](LICENSE)，版权署名为 gyro，具体边界见[许可适用范围](LICENSE_SCOPE.md)。此文件记录当前依赖来源，不是完整的二进制发行许可包；第三方组件保留各自许可证，本项目 MIT 不改变其要求。公开前的其余事项见[待决事项](docs/04-release/OPEN_SOURCE_DECISIONS.md)。

## MPVKit

- 直接依赖：[MPVKit 1.0.0](https://github.com/mpvkit/MPVKit/tree/1.0.0)，revision `288527dffbc6d3e63cce147fc7b520c64a791603`。
- 工程选择普通 `MPVKit` product，不是 `MPVKit-GPL`；通过精确版本和 [Package.resolved](PrivateCinema.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)锁定。
- 上游说明普通源码/制品为 LGPLv3，启用 GPL 选项或使用 `-GPL` 制品时改为 GPLv3。以对应版本的[上游声明](https://github.com/mpvkit/MPVKit/blob/1.0.0/README.md)和[许可文本](https://github.com/mpvkit/MPVKit/blob/1.0.0/LICENSE)为核查起点，其他组件仍须分别保留原许可与版权。
- 本地检查确认 libmpv 和 libavcodec 的 macOS 制品是静态 archive；XCFramework 包装不意味着动态链接。发布 app 前需落实对应源码、构建参数、许可文本与重新链接方式。参考 [FFmpeg 合规说明](https://ffmpeg.org/legal.html)。

## 所选 product 涉及的二进制组件

下表由锁定 MPVKit 的 Package.swift 中普通 product 的依赖整理。release tag 是制品发布标签，不必然等于该组所有组件的源码版本；实际源码版本、补丁、版权及各自许可仍待逐项补证。

| 组件 | 制品发布来源 | 状态 |
| --- | --- | --- |
| `Libcrypto` | [3.3.5](https://github.com/mpvkit/openssl-build/releases/tag/3.3.5) | 待核实对应源码与许可 |
| `Libssl` | [3.3.5](https://github.com/mpvkit/openssl-build/releases/tag/3.3.5) | 待核实对应源码与许可 |
| `gmp` | [3.8.11](https://github.com/mpvkit/gnutls-build/releases/tag/3.8.11) | 待核实对应源码与许可 |
| `nettle` | [3.8.11](https://github.com/mpvkit/gnutls-build/releases/tag/3.8.11) | 待核实对应源码与许可 |
| `hogweed` | [3.8.11](https://github.com/mpvkit/gnutls-build/releases/tag/3.8.11) | 待核实对应源码与许可 |
| `gnutls` | [3.8.11](https://github.com/mpvkit/gnutls-build/releases/tag/3.8.11) | 待核实对应源码与许可 |
| `Libunibreak` | [0.17.5](https://github.com/mpvkit/libass-build/releases/tag/0.17.5) | 待核实对应源码与许可 |
| `Libfreetype` | [0.17.5](https://github.com/mpvkit/libass-build/releases/tag/0.17.5) | 待核实对应源码与许可 |
| `Libfribidi` | [0.17.5](https://github.com/mpvkit/libass-build/releases/tag/0.17.5) | 待核实对应源码与许可 |
| `Libharfbuzz` | [0.17.5](https://github.com/mpvkit/libass-build/releases/tag/0.17.5) | 待核实对应源码与许可 |
| `Libass` | [0.17.5](https://github.com/mpvkit/libass-build/releases/tag/0.17.5) | 待核实对应源码与许可 |
| `Libbluray` | [1.4.0](https://github.com/mpvkit/libbluray-build/releases/tag/1.4.0) | 待核实对应源码与许可 |
| `Libuavs3d` | [1.2.1-fix](https://github.com/mpvkit/libuavs3d-build/releases/tag/1.2.1-fix) | 待核实对应源码与许可 |
| `Libdovi` | [3.3.2](https://github.com/mpvkit/libdovi-build/releases/tag/3.3.2) | 待核实对应源码与许可 |
| `MoltenVK` | [1.4.2](https://github.com/mpvkit/moltenvk-build/releases/tag/1.4.2) | 待核实对应源码与许可 |
| `Libshaderc_combined` | [2025.5.0](https://github.com/mpvkit/libshaderc-build/releases/tag/2025.5.0) | 待核实对应源码与许可 |
| `lcms2` | [2.17.0](https://github.com/mpvkit/lcms2-build/releases/tag/2.17.0) | 待核实对应源码与许可 |
| `Libplacebo` | [7.360.1](https://github.com/mpvkit/libplacebo-build/releases/tag/7.360.1) | 待核实对应源码与许可 |
| `Libdav1d` | [1.5.3](https://github.com/mpvkit/libdav1d-build/releases/tag/1.5.3) | 待核实对应源码与许可 |
| `Libavcodec` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libavdevice` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libavformat` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libavfilter` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libavutil` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libswresample` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libswscale` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |
| `Libuchardet` | [0.0.8](https://github.com/mpvkit/libuchardet-build/releases/tag/0.0.8) | 待核实对应源码与许可 |
| `Libluajit` | [2.1.0-fix](https://github.com/mpvkit/libluajit-build/releases/tag/2.1.0-fix) | 待核实对应源码与许可 |
| `Libmpv` | [1.0.0](https://github.com/mpvkit/MPVKit/releases/tag/1.0.0) | 待核实对应源码与许可 |

各 zip 的 SHA-256 位于上游 [Package.swift](https://github.com/mpvkit/MPVKit/blob/1.0.0/Package.swift)，SPM 在下载时校验。完整发行材料还需补充源码归档、编译参数与可复现步骤，不能只依赖上游可变的下载页面。

## 演示与品牌素材

影视海报、剧照、简介、旧评审截图，以及 Vesper/Aurelia/Marquee 品牌图形不纳入本项目 MIT 授权，目前仍未有完整来源与授权记录。目录和内嵌副本的边界见[许可适用范围](LICENSE_SCOPE.md)，待核实清单见[逐项范围](docs/04-release/OPEN_SOURCE_DECISIONS.md)。文档正文沿用 MIT，不意味着其中嵌入的第三方图片和品牌图形也获得 MIT 授权。
