# DESIGN.md

**设计气质：Obsidian Ambient Cinema** —— 无色相暗房、色彩只取自影视海报与剧照、单色 SF Symbols、原生 Apple HIG 极简克制。具体色值、圆角与间距以 [VesperDesign.swift](PrivateCinema/DesignSystem/VesperDesign.swift) 为唯一真相，不在此重复抄写常数。

## 一致性原则

1. **无色相暗房 + 动态环境光**：界面不引入蓝/紫等装饰品牌色；色彩只来自影片封面、剧照与 `AmbientGlowLayer`。
2. **亮暗双模式自适应**：浏览、搜索与设置跟随系统外观，使用 `Cinema.*` 语义 Token（禁止硬编码 `Color(red:)` 或在浅色自适应页面泄漏 `.preferredColorScheme(.dark)`）；仅播放器画布与全出血剧照上的叠加层固定深色。
3. **极简去噪**：不堆叠冗余副标题、解释文案、外部链接或噪音横幅；优先通过留白、排版层级与静默信号（6pt 状态点、2pt 贴边进度线）自解释。
4. **单主按钮与原生优先**：每屏/Hero 最多 1 个主按钮；表单与设置优先用原生 `Toggle`、菜单栏命令与系统键盘焦点环，尊重 `accessibilityReduceMotion`。
5. **双端各自地道**：macOS 遵循原生窗口、菜单栏、快捷键与悬停反馈；iOS/iPadOS 遵循 Dynamic Type、≥ 44pt 触控热区、原生 Sheet 与自适应 Tab / Split 导航。
