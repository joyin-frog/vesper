# Vesper Design System (`DESIGN.md`)

> **适用对象**：人类开发者、UI/UX 设计师与 AI 编程助手。  
> **审计范围**：本仓库为原生 macOS SwiftUI + AppKit 应用（不存在前端 `src/` 目录），本次审计完整扫描了全部生产界面代码 `PrivateCinema/DesignSystem/`、`PrivateCinema/Features/`、`PrivateCinema/App/PrivateCinemaApp.swift`，以及配套交互原型 `docs/02-design/vesper-redesign/prototype/index.html`（Tailwind + CSS 变量 + 内联 SVG）。  
> **设计体系代号**：**Obsidian Ambient Cinema v2**（无色相暗房架构 + 动态影片环境光 + 单色高反差控制层）。

---

## 1. 设计原则与工程红线（AI & 开发者必读）

1. **暗房无色相原则（Achromatic Darkroom）**：界面本身不使用蓝色/紫色等品牌装饰色，视觉色彩只来自影片剧照、海报与 `AmbientGlowLayer`（低饱和度环境光），所有主按钮与激活态采用高反差纯白 `#FFFFFF` / `#F6F7F9`。
2. **单一事实来源（Single Source of Truth）**：所有颜色、圆角、布局常数必须优先引用 `Cinema.*`（位于 `PrivateCinema/DesignSystem/VesperDesign.swift`），禁止在业务视图中随手硬编码新的相近深灰 RGB 或半像素字号。
3. **Swift 6 / macOS 工程约束**：
   - **禁止使用 `@State` 宏**（本项目约定 0 处 `@State`，视图局部状态统一使用 `@StateObject` 或 `State<T>(wrappedValue:)`）；
   - 所有自定义 `.buttonStyle(.plain)` 交互按钮**必须**加 `.focusEffectDisabled()`（防止 macOS 默认直角蓝色焦点框破坏圆角胶囊/卡片）；
   - 所有横向 `ScrollView(.horizontal, showsIndicators: false)` **必须**挂载 `.scrollIndicators(.hidden)` + `.hideHorizontalScrollBar(...)` + `.fixedSize(horizontal: false, vertical: true)`（彻底消除外接鼠标触发的灰色系统滚动槽及纵向高度膨胀）；
   - 所有动效必须读取 `@Environment(\.accessibilityReduceMotion)` 并在开启减弱动态效果时降级为 `.identity` / `nil`。

---

## 2. 标准 Design Tokens（已去重归一）

### 2.1 色彩系统（Color Palette）

> 原则：采用高频生产值为标准 Token；同时给出 SwiftUI 代码、Prototype CSS 变量与等效 Tailwind 类名。

#### 表面与背景（Surfaces）

| Token 名 | 色值 (Hex / Alpha) | SwiftUI (`VesperDesign.swift`) | Prototype CSS 变量 | Tailwind 等效 | 用途 |
|---|---|---|---|---|---|
| `bg.canvas` | `#090A0D` | `Cinema.background` (34×) | `--win-bg` | `bg-[#090A0D]` | 主画布底色、播放器外底、主按钮文字反色 |
| `bg.sidebar` | `#0D0E12` | `Cinema.sidebar` (2×) | `--win-sidebar` | `bg-[#0D0E12]` | 贴边一体式暗房侧边栏底色 |
| `bg.surface` | `#13141A` | `Cinema.surface` (7×) | `--win-surface` | `bg-[#13141A]` | 基础卡片、占位底、连接弹窗底色 |
| `bg.raised` | `#1A1C24` | `Cinema.raised` (4×) | `--win-surface-2` | `bg-[#1A1C24]` | 次级抬升面、占位渐变高点 |
| `bg.toolbarFrosted` | `#0D0F14` @ `0.78` | `Cinema.toolbarFrosted` | — | `bg-[#0D0F14]/78 backdrop-blur-xl` | 滚动后磨砂顶部工具栏底色 |
| `bg.hud` | `#0C0E12` @ `0.84` | `Cinema.hud` | — | `bg-[#0C0E12]/84 backdrop-blur-xl` | 播放器诊断面板 |
| `bg.capsule` | `#101218` @ `0.82` | `Cinema.capsule` | — | `bg-[#101218]/82 backdrop-blur-xl` | 播放器底部播控胶囊、迷你播控条、顶栏搜索胶囊 |
| `bg.popover` | `#14161D` @ `0.95` | `Cinema.popover` | — | `bg-[#14161D]/95 backdrop-blur-xl` | `⌘K` 搜索浮窗、播放器弹窗（音轨/字幕/选集/终幕卡）、连接弹层、批量操作条 |
| `bg.scrim` | `#000000` @ `0.62` | `Color.black.opacity(0.62)` | — | `bg-black/62` | 模态浮窗/弹窗遮罩底幕 |

#### 文字与前景（Foreground & Text）

| Token 名 | 色值 (Hex / Alpha) | SwiftUI | Prototype CSS / Tailwind | 用途 |
|---|---|---|---|---|
| `text.primary` | `#F6F7F9` | `Cinema.text` (44×) | `--win-text` / `text-[#F6F7F9]` | 主标题、正文、激活导航 |
| `text.secondary` | `#A0A5B1` | `Cinema.secondary` (15×) | `--win-text-2` / `text-[#A0A5B1]` | 元数据、副标题、片名下说明 |
| `text.muted` | `#686E7D` | `Cinema.muted` (9×) | `--win-text-3` / `text-[#686E7D]` | 侧栏分组头、禁用态、弱提示 |
| `text.onPrimary` | `#090A0D` | `Cinema.background` | `--primary-foreground` / `text-[#090A0D]` | 白色主按钮上的深色文字/图标 |

#### 语义与状态色（Semantic & Accent）

| Token 名 | 色值 (Hex) | SwiftUI | Prototype / Tailwind | 用途 |
|---|---|---|---|---|
| `accent.primary` | `#FFFFFF` | `Color.white` | `--primary` / `bg-white` | 主 CTA 胶囊、播放键、选中状态胶囊 |
| `accent.focus` | `#D6E4FF` | `Cinema.focusRing` / `Cinema.accent` | `--win-focus` / `ring-[#D6E4FF]` | 键盘焦点环、批量选中高亮边框 |
| `status.online` | `#34D399` | `Cinema.online` | `bg-emerald-400` | 服务器在线状态指示点与在线文案 |
| `status.warning` | `#FBC46D` | `Cinema.amber` (14×) | `text-[#FBC46D]` | 兼容转码警示、离线缓存提示、凭证异常、待同步状态 |
| `status.danger` | `Color.red` @ `0.90` / `0.12` | `Color.red.opacity(...)` | `text-red-400 bg-red-500/12` | 断开服务器连接等破坏性操作 |

#### 标准透明白色阶（Alpha Scale — 推荐归一为 6 级）

| 层级 | 标准值 | SwiftUI Token | 用途 |
|---|---|---|---|
| `alpha.subtle` | `white @ 0.06` | `Cinema.tonalFill` | 静态卡片/默认按钮底、分割线（`Cinema.sidebarDivider` = `0.065`） |
| `alpha.border` | `white @ 0.08` | `Cinema.specularHighlight` (`0.075`) | 顶部 1px 高光描边、轻胶囊底 |
| `alpha.hover` | `white @ 0.12` | `Cinema.tonalFillHover` (`0.11`) | 导航激活底、次按钮 hover、选中列表项 |
| `alpha.strongBorder` | `white @ 0.16` | `Color.white.opacity(0.16)` | 进度槽底、按下态、浮层强化描边 |
| `alpha.mutedText` | `white @ 0.55` | `Color.white.opacity(0.55)` | 辅助提示文字、未激活图标、章节次文 |
| `alpha.bodyText` | `white @ 0.78` | `Color.white.opacity(0.78)` | 简介正文、弹窗选项文字、未高亮控件图标 |

---

### 2.2 字体与字号层级（Typography）

- **主字体族**：macOS 系统无衬线体 `.system(size:weight:design: .default)`（SF Pro + PingFang SC）；原型：`Inter, -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", sans-serif`。
- **等宽数字与技术数据**：`.system(size:weight:design: .monospaced)` + `.monospacedDigit()`（强制用于：播放时间、剩余时长、倍速、码率/帧率诊断、快捷键徽章 `⌘K` / `ESC`、评分/年份元数据）。

| 层级 | 标准字号 | 字重 | 行高/行数约束 | 出现频次 | 典型场景 |
|---|---|---|---|---|---|
| `display.hero` | `34pt` | `.bold` | 单行固定 `42pt` 槽位 | 2× (`34pt`) | 首页舞台标题、详情页主标题 |
| `heading.page` | `26pt` | `.bold` | 单行 | 1× | 设置页/媒体库大页标题（空态欢迎标题 `30pt`） |
| `heading.section` | `17pt` | `.semibold` | 单行 | 2× | 首页各媒体库海报货架标题（如“最近添加 · 电影”） |
| `heading.subsection` | `15pt` | `.semibold` | 单行 | 4× | 详情页区块标题（演职员、相似推荐、季与剧集） |
| `title.bar` | `14pt` | `.semibold` | 单行 | 10× | 顶栏页面标题、播放器顶部片名、继续观看标题 |
| `body.default` | `13pt` | `.regular` / `.medium` / `.semibold` | 简介 `lineSpacing(3)`、最多 2 行 | 28× | 侧栏导航项、主/次按钮文案、卡片片名、简介正文 |
| `body.compact` | `12pt` | `.regular` / `.medium` | 单行或 2 行 | 34× | 弹窗选项行、设置项标题、卡片标题、搜索结果行 |
| `caption` | `11pt` | `.regular` / `.medium` | 单行 | 51×（最高频） | 卡片年份/类型副标、设置项说明、侧栏分组名、播控时间、诊断 HUD |
| `micro` | `10pt` | `.medium` / `.semibold` | 单行 | 11× | 快捷键胶囊 (`ESC`)、角标计数、微徽章 |

---

### 2.3 间距、布局尺寸与圆角（Spacing, Layout & Radius）

#### 核心布局常数（`Cinema`）
- **最小窗口尺寸**：`960 × 620pt`；**默认窗口尺寸**：`1240 × 820pt`。
- **统一顶栏轴线**：`Cinema.toolbarHeight = 52pt`（垂直中轴 **`26pt`**，红绿灯 `(20, 26)`、侧栏 Logo、右侧工具栏、播放器顶栏严格共线）。
- **自适应侧栏宽度**：`Cinema.sidebarWidth(for:)` = `clamp(windowWidth × 0.175, 212pt, 264pt)`。
- **主内容水平安全边距**：`Cinema.sidePadding = 28pt`。
- **首页舞台总高**：`500pt`（Hero 顶距 `76pt`、固定 0 跳动槽位、底部紧贴 16:9 继续观看条带）。
- **播放器底部胶囊最大宽度**：`ObsidianPlayer.capsuleMaxWidth = 680pt`，距底边 `14pt`。

#### 标准间距网格（基于 `4pt` 倍数，局部紧凑元素用 `2pt` / `6pt`）
- **高频实测间距**：`spacing = 6 (22×)`、`8 (22×)`、`10 (21×)`、`12 (14×)`、`14 (13×)`、`16 (5×)`、`18 (6×)`；
- **高频实测内边距**：`4 (20×)`、`6 (17×)`、`8 (22×)`、`10 (18×)`、`12 (14×)`、`14 (20×)`、`16 (10×)`、`20 (6×)`、`28 (Cinema.sidePadding)`。

#### 标准圆角规范（Consolidation Target）

| Token 名 | 标准半径 | SwiftUI | Prototype Tailwind | 适用组件 |
|---|---|---|---|---|
| `radius.xs` | `6pt` | `RoundedRectangle(cornerRadius: 6, style: .continuous)` | `rounded-[6px]` | 微型媒体规格徽章（4K/HDR）、搜索行小缩略图 |
| `radius.sm` | `9pt` | `Cinema.episodeStillRadius` (8×) | `rounded-[9px]` | 侧栏导航行、迷你播控缩略图、详情分集剧照、弹窗选项行 |
| `radius.md` | `12pt` | `Cinema.cardRadius` (13×) | `rounded-[12px]` | 海报卡（2:3）、继续观看卡（16:9）、相似推荐卡（2:3） |
| `radius.lg` | `14pt` | `RoundedRectangle(cornerRadius: 14, style: .continuous)` | `rounded-[14px]` | 设置分组卡片、字幕预览框、详情规格面板 |
| `radius.xl` | `16pt` | `RoundedRectangle(cornerRadius: 16, style: .continuous)` | `rounded-[16px]` | 播放器诊断卡片、音轨/字幕/倍速/选集弹窗 |
| `radius.overlay` | `18–20pt` | `18pt` (`⌘K` 搜索) / `19pt` (播控胶囊) / `22pt` (终幕卡) | `rounded-[18px]` / `rounded-[22px]` | 顶层浮窗与播放器主胶囊 |
| `radius.pill` | `∞` | `Capsule()` / `Circle()` | `rounded-full` (90×) | 所有 CTA 按钮、搜索框、图标圆钮、进度条、开关 |

---

### 2.4 边框、高光与阴影层级（Borders & Elevation）

#### 边框与高光描边（Specular Hairline）
- **标准描边宽度**：常规卡片/胶囊 **`0.75pt`** (14×)，浮层/弹窗/分割线 **`1pt`** (14×)，焦点/选中高亮 **`2pt`** (3×)。
- **顶部高光法则（`TonalPanel` / `specularBorder`）**：暗色面板不画四面生硬灰框，统一用从上到下的 `LinearGradient(colors: [.white.opacity(0.075~0.15), .clear], startPoint: .top, endPoint: .bottom)` 模拟顶光反射。
- **侧栏分界线**：右侧单边 `1pt` 竖线 `Cinema.sidebarDivider`（`white @ 0.065`）。

#### 阴影层级（收敛为 3 级标准）

| 层级 | 参数 | 使用场景 |
|---|---|---|
| `elevation.card` | `color: .black.opacity(0.35), radius: 10, y: 6`（hover 升至 `0.55, radius: 18, y: 10`） | 海报卡、继续观看卡、主 CTA 按钮 |
| `elevation.floating` | `color: .black.opacity(0.55), radius: 16, y: 6` | 边缘翻页圆钮、跳过片头胶囊、迷你播控、诊断卡 |
| `elevation.modal` | `color: .black.opacity(0.75), radius: 30, y: 14` | 播放器主胶囊、音轨/字幕/选集弹窗、`⌘K` 搜索浮窗、终幕卡 |

---

### 2.5 图标规范（Iconography）
- **品牌标志**：`BrandMark`（`PrivateCinema/Resources.xcassets/BrandMark.imageset/vesper.png`，16–17pt 侧栏、46pt 连接页、72pt 欢迎空态；原型中使用内联渐变双层播放三角 SVG）。
- **UI 图标**：100% 使用 Apple **SF Symbols**（`regular` / `medium` / `semibold` 与相邻字重保持一致），已盘点核心高频图标：`play.fill`、`pause.fill`、`gobackward.15`、`goforward.15`、`backward.end.fill`、`forward.end.fill`、`headphones`（音轨，**禁止退回 waveform**）、`captions.bubble(.fill)`（字幕）、`list.bullet`（剧集列表）、`speaker.slash` / `speaker.wave.1` / `speaker.wave.2`、`waveform.path.ecg`（播放诊断）、`arrow.up.left.and.arrow.down.right`（全屏）、`sidebar.left`、`magnifyingglass`、`heart(.fill)`、`checkmark`、`chevron.left/right`、`xmark`。

---

## 3. 核心组件清点与使用约束（Component Inventory）

### 3.1 Button（按钮体系）

| 组件 / Style | 位置 | Props / 签名 | 变体（Variants） | 支持状态（States） |
|---|---|---|---|---|
| `CinemaButtonStyle` | `VesperDesign.swift:597` | `primary: Bool = false`, `iconOnly: Bool = false` | **Primary**（纯白胶囊 `white @ 0.98` + 深字 `#090A0D`）<br>**Secondary**（半透暗胶囊 `white @ 0.09` + 顶部 `0.75pt` 高光描边）<br>**IconOnly**（`34×34` 圆形次按钮） | Default / Pressed（Primary `0.80`；Secondary `0.16`）/ Disabled（外层 `.opacity(0.35)`） |
| `ObsidianCircleButtonStyle` | `PlayerView.swift:1729` | `active: Bool = false` | **Default**（`white @ 0.08` 圆形）<br>**Active**（纯白 `white @ 1.0` + 深色图标） | Default / Active / Pressed（`scaleEffect(0.94)`） / Disabled |
| `ObsidianPrimaryPlayButtonStyle` | `PlayerView.swift:1744` | 无参（包 `36×36` 纯白圆播放键） | **Primary Play** | Default / Pressed（`scaleEffect(0.93)`, `opacity(0.88)`） |
| `ObsidianMiniPillButtonStyle` | `PlayerView.swift:1752` | 无参 | **Ghost Mini Pill**（`10.5pt` 胶囊） | Default / Pressed（`white @ 0.20`） |
| `ShelfAllLink` | `VesperDesign.swift:257` | `action: () -> Void` | **Ghost Text Link**（`全部 ›`） | Default（`white @ 0.56`）/ Hover（`white @ 0.92`） |
| `ShelfEdgeChevronButton` | `VesperDesign.swift:342` | `direction: CGFloat`, `size: CGFloat`, `visible: Bool`, `action` | **Floating Glass Circle**（`34/38/40pt` 磨砂暗玻璃圆钮） | Hidden（`opacity: 0`, `allowsHitTesting(false)`）/ Shelf-Hover Reveal / Button-Hover（`scale: 1.07`） |

**按钮使用约束（Must / Must not）**：
- **MUST**：每个页面首屏 / Hero 操作区**最多只能有 1 个 `primary: true` 白色主按钮**（如“继续观看”/“立即播放”），其余操作统一用 Secondary 或 IconOnly。
- **MUST**：所有按钮必须附加 `.focusEffectDisabled()` 与 `.accessibilityLabel(...)`。
- **MUST NOT**：禁止在播控栏和工具栏图标按钮上叠加长文字标签（纯图标 + `.help()` 提示 + 弹出卡片）。

---

### 3.2 Card & Surface（卡片与面板）

| 组件 / Modifier | 位置 | Props / 签名 | 变体与比例 | 支持状态 |
|---|---|---|---|---|
| `TonalPanel` | `VesperDesign.swift:631` | `radius: CGFloat`, `color: Color` | 暗色面板 + 顶部 `1pt` 高光渐变描边 | 静态容器 |
| `PosterCard` | `MediaPages.swift:648` | `item`, `client`, `wide: Bool = false`, `selecting: Bool = false`, `selected: Bool = false`, `show`, `play`, `mark`, `hideFromContinueWatching?`, `onCommandSelect?`, `onStartSelect?` | **Vertical Poster**（`2:3`，宽 `152pt`）<br>**Wide Card**（`16:9`）<br>**Selecting Mode**（多选勾选态） | Default / Hover（暗渐变 + 居中白圆播放键 + 顶部轻微高光，**卡片位移仅用 `.offset(y: -4)`，禁止 ZStack 兄弟节点改变高度**）/ Focused（`Cinema.focusRing`）/ Watched（右上已看圆勾）/ Partial Progress（底部 `3pt` 进度条）/ ContextMenu |
| `StageFilmstripCard` | `MediaPages.swift:349` | `item`, `client`, `isActive`, `onActivate`, `show`, `play`, `mark`, `hideFromContinueWatching?` | **16:9 Filmstrip**（宽 `224pt`，高 `126pt` 图 + `22pt` 单行底标） | Inactive（图 `opacity: 0.80`）/ Active（白边 `1.5pt` + 强化阴影）/ Hover（居中 `36pt` 白圆直播键） |
| `SimilarPosterCard` | `DetailPage.swift:947` | `item`, `client`, `onSelect`, `onPlay` | **Compact 2:3 Poster**（宽 `146pt`） | Default / Hover（上浮 `-4pt` + 居中 `38pt` 播放键）/ Watched |
| `MediaArtwork` | `VesperDesign.swift:653` | `item`, `client?`, `wide: Bool = false`, `onImageLoaded?` | 自动按 `wide` 选择 Backdrop (`1400w`) 或 Primary (`360w`)，内置磁盘+内存二级缓存 | Loading Placeholder / Loaded / Demo Asset |
| `AmbientGlowLayer` | `AmbientColor.swift:223` | `tint: AmbientTint`, `intensity: Double = 1.0` | 双径向渐变环境光 | Full-bleed (`1.0`) / Sub-page (`0.35`) / 播放全屏时**必须卸载**（防拖动蓝线残影） |

**卡片使用约束（Must / Must not）**：
- **MUST**：Hover 浮层、进度条、已看徽章、焦点环**必须**写在 `.overlay { ... }` 内并加 `.allowsHitTesting(false)`（除播放按钮外），禁止作为 `ZStack` 无界兄弟节点导致卡片下移。
- **MUST**：横向货架 `ScrollView` **必须**配合 `.fixedSize(horizontal: false, vertical: true)` + `.shelfEdgeControls(...)` 使用，且用 `buttonOffsetY` 扣除底部文字高度，使 `<` `>` 严格居中在图片区域。
- **MUST NOT**：禁止在卡片上堆砌多余技术标签（如分辨率/HDR 彩色药丸），媒体规格统一收纳到详情页「规格」弹窗和播放器「诊断」面板。

---

### 3.3 Overlay, Modal & Input（浮窗、弹窗与表单输入）

| 组件 | 位置 | Props / 签名 | 变体与尺寸 | 支持状态与关闭规则 |
|---|---|---|---|---|
| `CommandSearchOverlay` | `CommandSearchOverlay.swift:3` | `store`, `dismiss`, `select` | 居中 Spotlight 浮窗（最大宽 `576pt`，顶距 `84pt`，半径 `18pt`） | Empty + 最近搜索历史 / Loading (`ProgressView`) / Error (`Cinema.amber`) / Results（键盘 `↑/↓` + `Enter` + 悬停高亮）；点击遮罩或 `ESC` 立即关闭 |
| `osdPopoverPanel` | `PlayerView.swift:720` | `kind: .speed \| .audio \| .subtitles \| .episodes` | 倍速 `168pt` / 音轨与字幕 `272pt` / 选集列表 `364pt`；半径 `16pt` | Loading（切季加载）/ Empty / Selected（`white @ 0.13` + 对勾）；**点击外部任意位置、其他控制钮或 `Esc` 必须一键收回** |
| `ObsidianProgressBar` | `PlayerView.swift:1504` | `playedFraction`, `bufferedFraction`, `duration`, `chapters`, `isSeeking`, `reduceMotion`, `formatTime`, `onScrubChanged`, `onScrubEnded`, `onAdjustByStep` | 3 段进度条（已播白 / 缓冲 `0.30` / 轨道 `0.15`）+ 章节刻度点 + 悬停时间预览气泡 | Default（轨高 `4pt`）/ Hover & Scrubbing（轨高平滑展宽 + 圆形拖拽点 + 实时悬停时间） |
| `ObsidianVerticalVolumeSlider` | `PlayerView.swift:1642` | `level`, `reduceMotion`, `onDraggingChanged`, `onChange` | 悬停音量钮上方弹出的垂直胶囊滑块（带无缝隐形 hover 桥接区） | Hover / Dragging；点击音量图标直接静音/恢复 |
| `ConnectionView` | `ConnectionView.swift:3` | `store` | Obsidian 暗玻璃 Sheet（宽 `490pt`，`Cinema.popover` 底 + `Cinema.tonalFill` 圆角输入框 + `CinemaButtonStyle`） | Default / Loading（表单 `.disabled(true)` + 小菊花）/ Quick Connect Code 卡片 / Error (`Cinema.amber`) |

**浮窗与输入约束（Must / Must not）**：
- **MUST**：偏好设置页已整合为右侧主路由（`.settings`，最大宽 `780pt`），**禁止**再使用独立的 macOS `Settings` 灰框窗口。
- **MUST**：播放器内字幕字号控件必须依据 `PlaybackSession.subtitleSizeCapability` 动态展示（文本/ASS 显示「小/标准/大」，PGS/VobSub/DVB 位图字幕显示只读提示，未选字幕时隐藏）。
- **MUST NOT**：播放页监听全局键盘快捷键时，必须检查 `NSApp.keyWindow?.firstResponder` 非 `NSTextView`/`NSTextField`，避免吞掉输入框按键。

---

## 4. 样式偏差清理记录与剩余项（Style Drift Audit）

### 已完成清理（2026-12-10）
- **颜色 Token 统一（Features/ 内 0 处硬编码 RGB）**：`Cinema` 新增 `hud` / `capsule` / `popover` / `online` 与标准圆角/线宽常量；`ObsidianPlayer`、`BrowseView`、`CommandSearchOverlay`、`MediaPages`、`VesperSettings` 全部收拢至 `Cinema.*`，消除 8 个近邻深灰与重复硬编码。
- **字号与圆角归整（0 处 `.5pt` 半像素字号）**：`DetailPage`、`PlayerView`、`BrowseView`、`CommandSearchOverlay`、`MediaPages`、`VesperSettings`、`VesperDesign` 中全部 `8.5 / 9.5 / 10.5 / 11.5 / 12.5 / 13.5pt` 已对齐标准整数字阶；`r=5/7/8/10/11/19` 统一映射至 `Cinema.radiusXS (6) / radiusSM (9) / radiusMD (12) / radiusLG (14) / radiusXL (16) / radiusOverlay (18) / radiusModal (22)`。
- **组件结构债清零**：
  - `ConnectionView.swift` 已全面迁移至 Obsidian Ambient v2（深色圆角输入框 + `CinemaButtonStyle` + Quick Connect 暗玻璃卡片）；
  - 3 份重复 `HoverState`（`ShelfHoverState` / `MediaPages.HoverState` / `DetailHoverState`）已合并为 `VesperDesign.swift` 共享 `HoverState`；
  - 遗留未引用的 `HeroView`（120 行）已移除。

### 后续可渐进优化项（非阻塞）
1. **半透明白色阶细粒度收拢**：业务视图中少量局部 `white.opacity(...)` 可在后续新增组件时继续向第 2.1 节 6 级 Alpha Token 收敛。
2. **HTML 原型 Tailwind 类名同步**：`docs/02-design/vesper-redesign/prototype/index.html` 中历史 `rounded-lg` 与 `rounded-[8px]` 可在下次原型改版时一并整理。
