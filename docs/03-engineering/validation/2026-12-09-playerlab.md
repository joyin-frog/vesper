# 2026-12-09 PlayerLab 历史验证

> 历史记录：以下结果由旧版 Homebrew libmpv / OpenGL 路线取得，保留用于追溯；不能作为当前内置 MPVKit / Metal 路线的验收结论。新实现状态见[当前架构](../ARCHITECTURE.md)与[验证记录](../VALIDATION.md)。


Apple Silicon，macOS 27.0（26A428），Xcode 27.0，Homebrew mpv 0.41.0。测试服务使用临时本机 Jellyfin 10.11.11，媒体为合成片源。

| 验证 | 结果 |
| --- | --- |
| 独立 FFmpeg 探测 | 1080p H.264 和 4K HEVC Main 10，各自完成全段软件解码、VideoToolbox 解码及两种模式的跳转 |
| Jellyfin 登录和首页 | 密码登录、同源备用地址验证、Keychain、动态库、首页加载通过 |
| 浏览与账户操作 | 搜索、详情、收藏、已看标记、季集读取和 Quick Connect 走通 |
| App 内原始流 | 720p 合成 H.264 MP4 和 1080p HEVC Main 10 MKV 均经 Jellyfin 原始流播放，实际为 `videotoolbox-copy`，暂停及跳转通过 |
| 原始流 HTTP | 两段本地服务器媒体均接受 Range 并返回 HTTP 206 |
| 停止上报与续看 | Jellyfin 日志两段媒体均记录到 10 秒停止位置，HEVC 样本回读到 10 秒续看位置 |
| 封装和转码 | 严格模式拒绝不满足直连条件的样本。FLV 示例在 Remux 模式下播放，Jellyfin FFmpeg 日志确认视频和音频均为 copy。FFV1 示例在兼容模式下播放，服务端日志确认使用 libx264 |
| 本地与轨道 | 本地文件播放、FFV1 自动采用软件解码、HDR10/PQ 输入解码、两条音轨与内嵌 SRT 枚举及实际切换通过 |
| 构建 | Apple Silicon Release 构建通过 |

完整样本矩阵及发布门槛见[路线图](../../01-product/ROADMAP.md#3-实机播放验收矩阵v05-退出门槛)。发布验收还需覆盖真实 NAS 高码率/长片、HDR 显示输出、TrueHD / DTS-HD / ASS / PGS 及断网补偿和冲突场景。当前应用交付供本机运行。可复测较早的[本地解码脚本](../../../tools/player-lab/verify-decode.sh)。
