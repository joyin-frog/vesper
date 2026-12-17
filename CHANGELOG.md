# 变更记录

## v1.1.0 (2026-12-16)

当前开发版本：**1.1.0 / Build 8**，来自 [Version.xcconfig](Config/Version.xcconfig)。完整设计规格见 [v1.1.md](docs/specs/v1.1.md)。

### 全站界面极致减法与去噪

- **设置页极简 5 标签（`常规 ｜ 媒体 ｜ 播放 ｜ 字幕 ｜ 快捷键`）**：将 Jellyfin 服务器（单行 `修改` + `⋯` 菜单）、TMDB 封面补齐与 OpenSubtitles / 伪射手双源字幕收拢至「媒体」标签；去掉外链与文字弹窗，保存 Key 自动校验并以静默绿/红/琥珀圆点反馈；砍掉全部解释性副文案、只读技术行与低频工程开关，「字幕」页回归纯粹外观。
- **首页、详情、侧栏与顶栏结构级减法**：
  - 顶栏去掉常驻 `210pt` 搜索胶囊与 `⌘K` 键帽，改为极简无框搜索/本地文件图标；侧栏去分组小标题，将重复的「设置」与底部账号栏合并为单行静音 `设置 + 6pt 状态点`；
  - 首页 Hero 去掉大写英文眉标、2 行截断简介与冗余「详情」钮并移除底部年度回顾推广横幅；详情页 Hero 去掉 Logo 下重复片名、斜体标语、重复简介、重复导演行与方框分级徽章，大幅释放剧照呼吸感；
  - 竖版海报悬停去掉居中大白播放圆钮与右上 `⋯` 钮（右键菜单保留全部操作），片库顶栏移除常驻「多选」胶囊，分集卡缩略图统一升级为 A1 贴底微光细线，彻底删除遗留未启用浮窗 `TonightPickerOverlay`，并清零欢迎页、登录窗、年度回顾、影人页、`⌘K` 搜索与播放器浮层的全部多余说明文字。

### TMDB 本地自动补齐缺失封面与元数据

- **零侵入纯本地兜底**：在「设置 → 媒体」新增「自动补齐封面与简介」开关与 Keychain 凭证管理（同时兼容 TMDB v3 API Key 与 v4 Read Access Token，不写入配置导出与日志）；仅在本机账户隔离缓存补全 Jellyfin 缺失的海报、横版剧照、透明 Logo、演职员头像及中文简介/类型/评分，绝不覆盖或改动服务端数据。
- **三段式精准匹配与双轨调度**：优先使用 Jellyfin `providerIds["Tmdb"]` / `Imdb` 直查，无外部 ID 时自动清洗原始文件名噪声与年份搜索 TMDB 择优匹配；前景浏览到无图卡片或打开详情页立刻高优补齐，后台空闲低并发静默扫库（播放自动让路，含 7 天未命中负缓存、进度展示与一键扫描/清缓存）；补齐图片复用 `ArtworkCache` 离线可见。

### 双源全库自动补齐缺失字幕（OpenSubtitles + 伪射手 Assrt）

- **伪射手（Assrt）官方源接入**：新增 [AssrtClient.swift](PrivateCinema/Playback/AssrtClient.swift) 与独立 Keychain Token 管理，与现有 OpenSubtitles 双源互补，提升中文电影与剧集字幕命中率；原生支持纯字幕与 `.zip` 字幕包安全提取（UTF-8 `bsdtar` 保留中文文件名、防路径穿越、严控大小上限），经 `SubtitleTranscoder` 统一转 UTF-8 落盘 `SubtitleCache`。
- **全库优先级自动字幕队列**：在「设置 → 媒体」新增「自动下载缺失字幕」开关，按「正在播放 ＞ 继续观看 ＞ 最近新增 ＞ 其余片库」顺序扫描；先校验 Jellyfin `MediaStreams` 与本地 `SubtitleCache` 跳过已有首选语言字幕的条目；起播缺字幕影片立即插队下载并实时挂载；单源触达 `406/429` 配额上限自动切到另一源，双源均满额时自动休眠至次日续跑。

## v1.0.1 (2026-12-16)

当前正式版本：**1.0.1 / Build 7**，来自 [Version.xcconfig](Config/Version.xcconfig)。聚焦播放核心体验四大维度：**起播快、拖动不卡、画面不偏紫、字幕好看**。

### 起播更快（核心预热与网络快路径）

- **播放引擎预热与 GPU 着色器磁盘缓存**：应用窗口就绪后在后台异步预热 `libmpv` / MoltenVK / `libplacebo` 上下文，并开启持久化 `gpu-shader-cache` 与 `icc-cache`，消除首次起播 SPIR-V → Metal 着色器冷编译延迟。
- **解复用探测与高码率起播调优**：`stream-lavf-o` 保持同源安全（`max_redirects=0`）与瞬时错误自动重连（兼容本机 `HTTPSRoute` 代理与反向代理），配合 `256KiB` 流读缓冲、`probesize=1MiB` / `analyzeduration=1.0s`、`cache-pause-initial=no`，起播默认 `hr-seek=no` 并在远端流关闭 `demuxer-mkv-subtitle-preroll`（本地文件保持开启），彻底消除 85–92 Mbps 4K PGS 原盘断点续播的多秒预拉延迟。
- **消除详情到起播的重复协商**：新增按服务器/账户/策略隔离的短时 `PlaybackInfoCache`（TTL 45s），从详情页点击播放或终幕自动衔接下一集直接命中缓存；本机 `HTTPSRoute` 代理启用 `TCP_NODELAY` 并将转发块提升至 `256 KiB`；`remux` / `compatible` 码率上限放宽至 500 Mbps，避免高码率 4K Remux 误触发服务端转码。
- **事件驱动首帧即现与原生类型读取**：在 `VIDEO_RECONFIG` / `PLAYBACK_RESTART` 即时评估首帧就绪并回调掀幕（起播阶段 33ms 轮询），`MPVEngine` 热路径改为原生 `MPV_FORMAT_DOUBLE/INT64/FLAG` 读取。

### 拖动更顺（智能定位与防积压合并）

- **内存缓存感知智能 Seek（`PlaybackTuning`）**：目标时间落在内存缓存窗口内或本地文件/跳过片头片尾/章节跳转时走帧精确 `absolute+exact`；远端跳出缓存区走极速 `absolute+keyframes` 直达关键帧，彻底消除 4K HEVC/AV1 跨 GOP 解码卡顿。
- **异步非阻塞合并与进度条防回弹**：`seek` 改为 `mpv_command_async` + 最新目标优先（latest-wins）合并队列，连按 `←`/`→` 自动合并为单次绝对定位，拖动/跳转期间依据引擎真实 `seeking` 与 `seekRevision` 锁定时间轴不回弹；本地文件拖动支持节流关键帧实时预览；前向预读拉升至 180 秒并启用 `demuxer-donate-buffer=yes`，让回看与邻近跳转直接命中内存。

### 画面不偏紫（杜比视界与 HDR 色彩管线）

- **显示器 EDR 感知与防 SDR 强推直出**：`ColorPipeline` 实时感知窗口所在屏幕的 `maximumPotentialExtendedDynamicRangeColorComponentValue`（并监听跨屏切换通知）；仅在 XDR / HDR 屏幕上启用 `target-colorspace-hint=yes`（`source-dynamic` + `strict=yes`），SDR 屏幕自动关闭直出并交由 `libplacebo` 精确映射，避免 SDR 显示器收到 PQ 交换链导致偏色发灰。
- **抗偏紫/抗高光裁切色域映射**：显式启用 `tone-mapping=spline`、`gamut-mapping-mode=perceptual`、`hdr-compute-peak=yes`（`99.995` 百分位 + `0.30` 对比度恢复）、`dither-depth=auto` 与 `inverse-tone-mapping=no`，根治 BT.2020 亮部裁切偏品红与暗部色带。
- **杜比视界 Profile 5 自动保护与诊断增强**：在「设置 → 播放」新增「杜比视界与 HDR 色彩保护」（默认「自动保护」），在起播前依据 Jellyfin 元数据并在运行时二次检测 `dolby-vision-profile=5` / `colormatrix=dolbyvision`，自动切至 `videotoolbox-copy` 让 `libplacebo + libdovi` 完整重塑 IPT-PQ-C2 色彩，彻底告别 DV5 偏紫/偏绿；诊断 HUD（`I`）同步展示 DV Profile、色彩矩阵与重塑保护状态。

### 字幕更好看（影院级排版与护眼渲染）

- **四大影院字幕排版预设（`SubtitleStylePreset`）**：告别 mpv 原生粗黑边，默认启用「影院描边」（柔白 `#F4F5F7`、44pt 均衡字号、微柔化细描边 + 轻投影、充裕底边距与行距、HarfBuzz 复杂塑形与时间轴去闪烁），并提供「柔影无框」「暗底衬托」「经典暖黄」一键切换，新增「冬青黑体」「楷体」字体支持。
- **HDR 柔光护眼白（`sub-hdr-peak=203`）**：默认遵循 ITU-R BT.2408 203 nit 参照白，暗房在 XDR / HDR 屏幕上观看高动态影片时字幕清晰不刺眼（可在设置中关闭）。
- **播放内快捷调控与明暗双景实时预览**：播放栏字幕弹窗依据 `subtitleSizeCapability` 为文本字幕提供单行紧凑「小/标准/大 + 样式切换」，图片字幕给出只读提示；设置页字幕预览升级为暗场 + 亮光斑双景画布，完整反映预设、描边、底衬与位置。

### 界面空间与视觉打磨

- **继续观看与海报卡贴底微光进度细线**：移除悬空灰色长条，改为紧贴卡片底边随圆角自然裁切的 `2pt` 纯白微光进度细线（`CardEdgeProgressBar`），层级置于悬停暗幕之上，悬停永不发灰且不再切割剧照构图。
- **详情页「继续观看」双层推进填充主按钮（`CinemaResumeButtonStyle`）**：移除生硬的 `继续观看 (42%)` 括号百分比文本，改为双层反色水箱推进胶囊（已看区域纯白填充 + 深黑字、未看区域暗磨砂玻璃 + 纯白字，文字在进度边界处依然保持 AAA 对比度），并在电影与剧集详情统一内嵌 `剩 XX 分钟` 提示与悬停精确百分比。
- **全站主页面悬浮无底槽纵向滚动条（`.overlayVerticalScrollBar()`）**：针对外接鼠标或系统「始终显示滚动条」触发的 macOS 传统右侧灰槽，`OverlayVerticalScrollProbeView` 强制锁定 `.overlay` 悬浮滚动条并移除滚动底色背景，同时监听系统样式变更；主页面 100% 铺满释放右侧空间，滚动或悬停右缘仍浮出可拖动的细长半透明滚动条。

## v1.0.0 (2026-12-14)

当前正式版本：**1.0.0 / Build 6**，来自 [Version.xcconfig](Config/Version.xcconfig)。设计规格见 [v1.0.md](docs/specs/v1.0.md)。

### 发现、搜索与浏览体验

- **全库后台索引与 `⌘K` 零延迟混合搜索**：新增按服务器/账号隔离的本地轻量片库索引（`LibrarySearchIndex`），`⌘K` 键入即刻返回本地全库匹配（支持片名、原名、演职员、类型、年份），并与服务端远端结果自动去重合并。
- **Infuse 风格折叠筛选栏与分片库记忆**：每个媒体库独立记忆排序与筛选状态（`CatalogPreferences`）；顶部栏收拢为统一 `30pt` 的「筛选 / 排序 / 多选」操作与可一键移除的激活条件标签，点击「筛选」展开「全部 / 未看 / 已看」、类型、年份与仅 4K 组合条件。
- **详情页元数据探索与年度观影回顾**：详情页的年份、类型、导演均可点击跳转对应发现片单或影人作品页；首页底部与「设置 → 常规」新增「年度回顾」海报墙入口，支持按年份回看观影统计，并导出 2× 高清长图与 16:9 桌面壁纸 PNG。
- **外观模式与 Apple TV 风格高清舞台**：新增「跟随系统 / 日间 / 夜间」三态主题切换（默认夜间，延续 macOS 磨砂透视），日间与夜间均采用统一的 `500pt` 一体式清晰剧照舞台与自适应对比度 Token；合集为空时自动隐藏侧栏入口，「我的收藏」精简为「收藏」，并统一设置页五标签内容宽度消除切页左移抖动。

### 播放内核与交互打磨

- **Jellyfin 10.9+ Trickplay 进度条缩略图预览**：悬停或拖动播放进度条时自动读取 Jellyfin Trickplay 雪碧图并按需裁切渲染精准预览帧，支持全宽边界防溢出保护。
- **Apple TV+ 风格磨砂暗玻璃播控栏与紧凑弹窗**：重构底部播控胶囊为通透中性暗玻璃与无框悬浮光晕图标，进度条采用行内 SF Pro 等宽时间与排版减号 `−`；音轨/字幕弹窗改为自适应高度（消除短列表底部大片空白），裸 ISO 语言码自动转友好名称（`zh` → `中文`、`en` → `English`），字幕底部「本地字幕 / 在线搜索」合并为紧凑双键栏；OpenSubtitles API Key 说明补充官网指引与申请直链。
- **沉浸式红绿灯自动隐藏**：非全屏播放时窗口左上角红绿灯随顶部播控栏同步显隐，悬停唤出、静止隐入。

### 稳定性、安全与自动化防线

- **截图文件名安全加固**：修复含 `..` 或前导 `.` 的特殊片名导致截图在 Finder 变为隐藏文件的问题。
- **全历史回归属性测试与静态门禁**：新增 [UIVisualInvariantsTests.swift](PrivateCinemaTests/UIVisualInvariantsTests.swift)、[HistoricalRegressionPropertyTests.swift](PrivateCinemaTests/HistoricalRegressionPropertyTests.swift) 与 [V1FeaturesTests.swift](PrivateCinemaTests/V1FeaturesTests.swift)（全仓共 120 项测试），并在 [check-repository.py](tools/check-repository.py) 新增日间模式白字泄漏、`.preferredColorScheme(.dark)` 泄漏、`@State` 宏、半像素字号与弹窗固定高度滚动槽等静态拦截规则。

## v0.4.0 (2026-12-14)

当前正式版本：**0.4.0 / Build 5**，来自 [Version.xcconfig](Config/Version.xcconfig)。

- 按播放器视图、弹窗、会话装载/选轨/快照/上报与引擎职责拆包；全仓 Swift 源文件限制为 800 行，仓库检查同步拦截超限文件。
- 「设置 → 字幕」新增默认关闭的「开启在线字幕搜索」开关，开启后支持单条 Keychain 存储的 OpenSubtitles API Key（脱敏展示与 `+`/`−` 管理）；配置 Key 后播放栏字幕弹窗底部新增「在线搜索字幕…」按钮，点击弹出居中暗玻璃浮窗搜索下载、支持单片多条字幕缓存与行内 `✓`/`−` 切换移除并即时挂载（支持 NAS 电影/剧集与本地视频）；复用 MPVKit 内置 uchardet 为本地、Jellyfin 外挂与下载字幕统一转 UTF-8（含 GB18030/GBK/Big5/Shift-JIS/EUC-JP/EUC-KR/Windows-1252）。
- 音轨与字幕弹窗改为 Infuse 风格单行紧凑延迟步进器（`Z`/`X` 字幕延迟 `±0.1s`，音轨延迟 `±50ms` + 当前输出设备提示，继续使用 avfoundation）；字幕弹窗轨道置顶并移除重复字号/位置滑块；详情页收拢为「主播放 + 收藏 + 已看」统一中性暗玻璃图标钮与元数据行可点击规格微徽章，并与首页收藏按钮风格统一。
- 精简播放器界面：移除分章下拉菜单与进度条分章刻度（底层仍识别 MKV 片头/片尾章节）；播放诊断卡移除「导出…」改为图标复制并支持点击外部自动关闭；保留纯净 `S` 快捷键无损原片 PNG 截图（落盘桌面并复制剪贴板）。
- 新增默认关闭的「自动跳过片头」与「跳过片尾衔接下一集」开关，支持配置导入导出。
- 修复收起迷你播控条误清空单集临时微调、载入期间立即暂停首帧遮幕不消失、同文案轻提示不重复弹出 HUD 及钥匙串后台读写问题。
- 实现与验收边界见 [v0.4 验证记录](docs/03-engineering/validation/2026-12-11-v04.md)。

## v0.3.0-rc.1 (2026-12-11)

当前候选版本：**0.3.0 / Build 4**，来自 [Version.xcconfig](Config/Version.xcconfig)。

### 播放与播控体验

- 统一 `←`/`→`、`J`/`L` 与底部播控按钮的快退/快进步长为 15 秒（`⇧ + ←/→` 为 30 秒），移除快进顶部弹窗，并为底部 15 秒按钮加入按键预备态与触发回弹动效。
- 切换电影或剧集时在 CoreAnimation 层立即隐藏 `CAMetalLayer`，并通过 `LoadTransitionState` 按 `playlist_entry_id` 过滤旧片事件、等待新片首帧就绪后再显露画面，消除上一部画面残留。
- 修复进度条悬停时间气泡被拉宽为超长横杆的问题，长章节标题自动紧凑截断。
- 播放中鼠标静止自动隐藏播控栏与指针（视频画面区 1.8 秒、功能栏静止 3.0 秒），拖拽进度/音量或打开弹窗期间保持常驻。

### 浏览、缓存与设置

- 媒体库、收藏与合集默认排序改为按添加时间（`DateCreated`）倒排，优先展示最新入库影片。
- 新增账号隔离的二级元数据缓存（`MetadataCache`，内存 + 磁盘 LRU），覆盖影片详情、演职员、相似推荐、季与分集、演员作品页及片库首屏；首页冷启动秒开本地快照；空闲时低速后台预缓存封面、详情与头像，播放视频时自动暂停。
- 设置页新增独立「快捷键」子菜单（按播放控制 / 剧集与画面 / 浏览与窗口分组）；「常规」页展示当前缓存体积并提供「后台自动预缓存」开关（支持配置导出/导入）。
- 更新 [AGENTS.md](AGENTS.md) 为两档本地验证流程，并将 [docs/01-product/ROADMAP.md](docs/01-product/ROADMAP.md) 整理为 `v0.3` → `v1.0` 个人精品路线图。

## v0.2.2-preview.1 (2026-12-10)

基线版本：**0.2.2 / Build 3**。

### 播放与界面

- 播放内核从本机 Homebrew libmpv 桥接迁移到 SPM 内置 MPVKit 与 Metal/MoltenVK 渲染。
- 调整播放器布局、字幕控制和设置。HDR 与真实片源兼容性仍需专项验收。

### 隐私与维护

- 搜索历史、隐藏续看列表按服务器和账户隔离；退出时清除当前账户的这两类记录。
- 清除旧版无归属的全局搜索/隐藏数据，预览与未登录操作仅存内存。
- 统一 Debug、Release 和 Jellyfin 请求头的应用版本来源。
- 增加账户隐私回归测试、仓库检查与 macOS CI；更新构建、架构、设计索引和发布说明。
- 添加署名 `Copyright (c) 2026 gyro` 的标准 MIT LICENSE，自有文档沿用 MIT；独立说明第三方依赖、品牌及影视演示素材的许可边界。

### 发布前仍待完成

- 素材可再分发依据、品牌具体授权及完整第三方合规材料仍待补齐；自有代码和文档的 MIT 许可已落地。
- 新内核在真实 NAS、长片、字幕/音轨、HDR 设备与最低系统上的回归。
- 首个公开预发布版本号、长期 Bundle ID、签名与公证方案。

## 历史开发记录

旧提交中的 v0.5、v2-ui、stage 等表示开发范围与设计代次，不作为公开版本记录。较早播放器实验见[历史验证](docs/03-engineering/validation/2026-12-09-playerlab.md)。
