# Vesper Design System (`DESIGN.md`)

**设计体系**：**Obsidian Ambient Cinema v2** —— 无色相暗房、动态影片环境光、单色高反差控制层，以及原生 macOS 极简克制。所有设计常数单一来源为 [VesperDesign.swift](PrivateCinema/DesignSystem/VesperDesign.swift) 中的 `Cinema.*` 与 `ObsidianPlayer.*`。

---

## 1. 核心设计原则

1. **无色相暗房（Achromatic Darkroom）**：界面本身不使用蓝/紫等品牌装饰色；色彩只来自海报、剧照与 `AmbientGlowLayer`。主动作与激活态统一使用高反差纯白/高反差主色。
2. **极简去噪（Cut the Slop）**：不堆叠副标题、解释文案、外部文档链接、只读参数行或噪音保存横幅。界面应靠布局、留白与静默视觉信号（6pt 绿/红/琥珀状态点、贴边进度线、液位按钮）自解释。
3. **亮暗双模式自适应**：浏览页、搜索浮窗与设置页跟随系统浅/深色切换，必须使用 `Cinema.ink`、`Cinema.cardBorder`、`Cinema.secondary` 等语义 Token；仅播放器画布与全出血剧照上方的叠加内容固定暗房深色。
4. **单主按钮纪律**：每个页面首屏 / Hero 操作区最多 **1 个**主按钮（`CinemaButtonStyle(primary: true)` 或 `CinemaResumeButtonStyle`），其余动作统一用次按钮或图标圆钮。

---

## 2. 工程与 UI 硬红线（`tools/check-repository.py` 自动拦截）

- **色彩**：`PrivateCinema/Features/` 内禁止硬编码 `Color(red:)` / `NSColor(red:)`；浅色自适应视图内禁止 `.preferredColorScheme(.dark)` 与硬编码 `.white.opacity(...)`。
- **状态与字号**：`Features/` 内禁止使用 `@State` 宏（统一用 `@StateObject` 或 `State<T>(wrappedValue:)`）；禁止 `.5pt` 半像素字号；单个 Swift 源文件 `≤ 800` 行。
- **按钮焦点**：所有 `.buttonStyle(.plain)` 必须附加 `.focusEffectDisabled()` 与 `.accessibilityLabel(...)`。
- **滚动条**：
  - 纵向 `ScrollView { ... }` 必须挂载 `.overlayVerticalScrollBar()`（保留可拖拽浮动条，消除 `.legacy` 15pt 灰色滚动槽与背景）；
  - 横向 `ScrollView(.horizontal, showsIndicators: false)` 必须挂载 `.scrollIndicators(.hidden)` + `.hideHorizontalScrollBar(...)` + `.fixedSize(horizontal: false, vertical: true)`。
- **减弱动态效果**：所有动效读取 `@Environment(\.accessibilityReduceMotion)`，开启时降级为 `.identity` / `nil`。

---

## 3. Design Tokens 速查

### 3.1 表面、文字与语义色（`Cinema.*`）

| 用途 | Token | 说明 |
|---|---|---|
| 画布 / 侧栏 / 卡片 / 抬升面 | `Cinema.background` / `sidebar` / `surface` / `raised` | 自适应深浅色基础层级 |
| 磨砂顶栏 / 浮窗 / 胶囊 / HUD | `Cinema.toolbarFrosted` / `popover` / `capsule` / `hud` | 配合 `.ultraThinMaterial` 与顶部 1px 高光描边 |
| 文字三级 | `Cinema.text` / `Cinema.secondary` / `Cinema.muted` | 主文 / 元数据 / 弱信息 |
| 状态色 | `Cinema.online` / `Cinema.amber` / `Color.red` | 在线与校验通过 / 警告与待同步 / 失效与断开 |
| 焦点与分割线 | `Cinema.focusRing` / `Cinema.sidebarDivider` / `Cinema.tonalFill` | 键盘焦点环、1px 侧栏边界、轻底填充 |

### 3.2 字体层级（SF Pro + PingFang SC）

- **主标题**：Hero / 详情页 `34pt bold`；页面大标题 `26pt bold`；货架标题 `17pt semibold`；区块标题 `15pt semibold`；顶栏/播放器标题 `14pt semibold`。
- **正文与次文**：默认正文/导航/按钮 `13pt`；紧凑行/弹窗选项 `12pt`；年份/时长/字幕说明 `11pt`；角标/快捷键 `10pt`。
- **数字**：所有时间、年份、评分、计数与码率必须加 `.monospacedDigit()`（技术参数用 `.monospaced`）。

### 3.3 布局与圆角

- **窗口与安全距**：最小 `960 × 620pt`、默认 `1240 × 820pt`；顶栏统一高 `Cinema.toolbarHeight = 52pt`（红绿灯、侧栏 Logo、工具栏、播放器顶栏共线中轴 `26pt`）；主内容水平边距 `Cinema.sidePadding = 28pt`。
- **圆角标准**：`radiusXS (6)` 徽章/小缩略图、`radiusSM (9)` 导航行/分集剧照/弹窗行、`cardRadius (12)` 海报与续看卡、`radiusLG (14)` 设置卡片、`radiusXL (16)` 播放器弹窗、`radiusOverlay (18)` `⌘K` 搜索、`radiusModal (22)` 终幕卡片、`Capsule()` 主按钮与胶囊。
- **阴影**：卡片统一调用 `Cinema.cardShadow(isLight:hovered:)`，确保浅色模式柔和且不超出货架上下安全内边距。

---

## 4. 核心组件与交互约定

- **导航与图标**：100% 使用单色 Apple **SF Symbols**；侧栏顶部为固定入口（`首页`、`收藏`，选中切实心 `.fill`），下方为无图标纯文字「媒体库」分组头与 `LibraryIconResolver` 自动语义图标片库（`film` / `play.tv` / `paintpalette` / `video` 等，保持 `.regular` 轻描边不发毛）；侧栏底部合并为单入口「设置 + 6pt 状态点」；设置页整合为右侧 5-Tab 路由（`常规 ｜ 媒体 ｜ 播放 ｜ 字幕 ｜ 快捷键`，内容最大宽 `780pt`），不用独立灰框窗口。
- **海报卡与续看卡**：
  - 进度统一采用 `CardEdgeProgressBar`（卡片底边 2pt 贴边发光白线，零轨道噪音）；
  - 卡片副标题只显示年份（分集显示 `S1 E4`，合集显示 `合集`），不拼接多余「电影 / 剧集」或技术标签；
  - Hover 上浮（`.offset(y: -4)`）写在按钮内部，`.contentShape(Rectangle())` 挂在静止外框上，避免卡片边缘抖动或难点击；
  - 货架边缘翻页钮 `ShelfEdgeChevronButton` 仅在显示时挂载，不拦截首卡左侧鼠标事件。
- **详情页**：Hero 支持 Logo 缺失回退大字标题，续看主钮使用 `CinemaResumeButtonStyle`（液位式双层反色进度）；分区顺序固定为 `剧情简介 → 演职员 → 分季与分集 → 相似推荐`。
- **播放器与终幕**：
  - 全窗集成在主窗口内，最小化时通过 `.overlay(alignment: .bottom)` 呈现 `MiniPlayer`；播放全屏时卸载 `AmbientGlowLayer`；
  - 电影、本地文件与剧集终集播完后自动关闭会话并返回浏览页（不残留迷你窗或黑屏重播弹窗）；追剧有下一集时呈现下一集倒计时衔接卡片；
  - 音轨/字幕弹窗使用自适应高度列表（不留死白空白）；监听全局键盘快捷键前需排除 `NSTextView` / `NSTextField` 焦点。
