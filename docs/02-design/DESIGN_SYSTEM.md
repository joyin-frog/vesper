# Vesper 当前设计系统

当前视觉参考为 **Obsidian Ambient v2**；v2 表示设计代次，不是应用版本。旧 Cinema Graphite 的冰蓝强调色与布局已归档到[历史设计系统](archive/DESIGN_SYSTEM_GRAPHITE.md)。

## 实现与参考

| 来源 | 职责 |
| --- | --- |
| [VesperDesign.swift](../../PrivateCinema/DesignSystem/VesperDesign.swift) | 生产颜色、排版、组件与图片视图 |
| [AmbientColor.swift](../../PrivateCinema/DesignSystem/AmbientColor.swift) | 图片环境色提取和缓存 |
| [原型](vesper-redesign/prototype/index.html) | 页面构图、导航与交互参考 |
| [设计令牌](vesper-redesign/vesper-tokens.json) | 原型设计参数；不是自动生成 Swift 的源文件 |

采用黑曜石与石墨底色、中性白主要动作和随媒体图片变化的环境光。主窗口整窗播放可收起为迷你播控；详情使用导航页面栈；设置使用当前应用提供的设置界面。生产行为以代码与验证结果为准，原型按钮不代表功能已交付。

新增界面优先复用生产令牌和组件。修改视觉时同步检查原型差异；亮场播放器、键盘焦点、降低透明度和窗口缩放仍需实机视觉回归。

品牌与演示素材的授权状态见[待决事项](../04-release/OPEN_SOURCE_DECISIONS.md)，尚不能将所有图像视为按代码许可证授权。
