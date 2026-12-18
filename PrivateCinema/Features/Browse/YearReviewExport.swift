import Foundation

enum YearReviewExportFormat {
    case longPoster
    case wallpaper16x9

    func suggestedFilename(year: Int) -> String {
        switch self {
        case .longPoster: "Vesper_\(year)_年度观影长图.png"
        case .wallpaper16x9: "Vesper_\(year)_年度观影壁纸.png"
        }
    }
}

#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum YearReviewExporter {
    static func export(
        summary: YearReviewSummary,
        format: YearReviewExportFormat,
        store: VesperStore
    ) async -> String? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = format.suggestedFilename(year: summary.year)
        panel.title = format == .longPoster ? "导出年度观影长图" : "导出 16:9 桌面壁纸"
        guard panel.runModal() == .OK, let destination = panel.url else {
            return nil
        }

        let posters = await preloadPosters(for: summary.allEntries, store: store)
        guard let pngData = renderPNG(summary: summary, posters: posters, format: format) else {
            return "生成高清图像失败，请稍后重试。"
        }
        do {
            try pngData.write(to: destination, options: .atomic)
            return "已保存至 \(destination.lastPathComponent)"
        } catch {
            return "保存失败：\(error.localizedDescription)"
        }
    }

    static func renderPNG(
        summary: YearReviewSummary,
        posters: [String: NSImage],
        format: YearReviewExportFormat
    ) -> Data? {
        let cgImage: CGImage?
        switch format {
        case .longPoster:
            let canvas = YearReviewLongPosterCanvas(summary: summary, posters: posters)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: canvas)
            renderer.scale = 2.0
            cgImage = renderer.cgImage
        case .wallpaper16x9:
            let canvas = YearReviewWallpaperCanvas(summary: summary, posters: posters)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: canvas)
            renderer.scale = 2.0
            cgImage = renderer.cgImage
        }
        guard let cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }

    private static func preloadPosters(
        for entries: [YearReviewEntry],
        store: VesperStore
    ) async -> [String: NSImage] {
        var result: [String: NSImage] = [:]
        let client = store.client
        let cache = store.artworkCache

        for entry in entries.prefix(48) {
            let item = entry.item
            if let tag = item.imageTags?["Primary"], tag.hasPrefix("demo:") {
                let assetName = String(tag.dropFirst(5))
                if let image = NSImage(named: assetName) {
                    result[item.id] = image
                }
                continue
            }
            guard let client, let tag = item.imageTags?["Primary"], !tag.isEmpty else { continue }
            let url = client.imageURL(item: item.id, type: "Primary", tag: tag, width: 480)
            if let image = await cache.image(for: url, client: client) {
                result[item.id] = image
            }
        }
        return result
    }
}

private struct YearReviewLongPosterCanvas: View {
    let summary: YearReviewSummary
    let posters: [String: NSImage]

    private let canvasWidth: CGFloat = 960
    private let columns = 5

    var body: some View {
        let displayed = Array(summary.allEntries.prefix(45))
        let rows = stride(from: 0, to: displayed.count, by: columns).map {
            Array(displayed[$0..<min($0 + columns, displayed.count)])
        }

        VStack(alignment: .leading, spacing: 28) {
            // Editorial header
            HStack(alignment: .center, spacing: 12) {
                if let mark = NSImage(named: "BrandMark") {
                    Image(nsImage: mark)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 24, height: 24)
                }
                Text("VESPER · ANNUAL CINEMA ARCHIVE")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .tracking(2.4)
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text(String(summary.year))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.65))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("\(String(summary.year)) 年度观影回顾")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Cinema.text)
                Text("共点亮 \(summary.allEntries.count) 部作品 · \(summary.movies.count) 部电影 · \(summary.series.count) 部剧集（\(summary.totalEpisodesWatched) 集）")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Cinema.secondary)
            }

            // Stats strip
            HStack(spacing: 14) {
                statBlock("电影", "\(summary.movies.count)", "部")
                statBlock("剧集", "\(summary.series.count)", "部")
                statBlock("单集", "\(summary.totalEpisodesWatched)", "集")
                statBlock(
                    "偏爱类型",
                    summary.topGenres.first?.name ?? "多元",
                    summary.topGenres.dropFirst().map(\.name).joined(separator: " · ")
                )
            }

            // Poster wall
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(row) { entry in
                            posterTile(entry)
                        }
                        if row.count < columns {
                            ForEach(0..<(columns - row.count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
            }

            // Subtle footer
            HStack {
                Text("Generated by Vesper for Jellyfin")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.38))
                Spacer()
                if summary.allEntries.count > displayed.count {
                    Text("展示最近 \(displayed.count) / \(summary.allEntries.count) 部")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.38))
                }
            }
            .padding(.top, 8)
        }
        .padding(44)
        .frame(width: canvasWidth, alignment: .leading)
        .background(
            ZStack {
                Cinema.background
                RadialGradient(
                    colors: [Color.white.opacity(0.08), .clear],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: 680
                )
            }
        )
    }

    private func statBlock(_ label: String, _ value: String, _ suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .foregroundStyle(Cinema.text)
                    .lineLimit(1)
                if !suffix.isEmpty {
                    Text(suffix)
                        .font(.system(size: 11))
                        .foregroundStyle(Cinema.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Cinema.surface, in: RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Cinema.radiusLG, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        }
    }

    private func posterTile(_ entry: YearReviewEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if let image = posters[entry.item.id] {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [Cinema.raised, Cinema.surface],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(entry.item.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Cinema.secondary)
                            .multilineTextAlignment(.center)
                            .padding(10)
                    }
                }
            }
            .frame(height: 242)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
            }

            Text(entry.item.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Cinema.text)
                .lineLimit(1)

            Text(entry.watchedEpisodeCount > 0
                 ? "看过 \(entry.watchedEpisodeCount) 集"
                 : (entry.item.productionYear.map(String.init) ?? "电影"))
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(Cinema.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct YearReviewWallpaperCanvas: View {
    let summary: YearReviewSummary
    let posters: [String: NSImage]

    private let width: CGFloat = 1920
    private let height: CGFloat = 1080

    var body: some View {
        let count = summary.allEntries.count
        let columns = count <= 12 ? 6 : 8
        let rowsCount = count <= 12 ? 2 : 3
        let slots = columns * rowsCount
        let source = summary.allEntries
        let filled: [YearReviewEntry] = source.isEmpty ? [] : (0..<min(slots, source.count)).map { source[$0] }
        let rows = stride(from: 0, to: filled.count, by: columns).map {
            Array(filled[$0..<min($0 + columns, filled.count)])
        }

        ZStack {
            Cinema.background

            VStack(spacing: 18) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 18) {
                        ForEach(row) { entry in
                            Group {
                                if let image = posters[entry.item.id] {
                                    Image(nsImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else {
                                    LinearGradient(
                                        colors: [Cinema.raised, Cinema.surface],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: Cinema.radiusMD, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                            }
                        }
                        if row.count < columns {
                            ForEach(0..<(columns - row.count), id: \.self) { _ in
                                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                }
            }
            .padding(54)
            .opacity(0.88)

            // Soft obsidian edge vignette
            LinearGradient(
                colors: [Cinema.background.opacity(0.35), .clear, Cinema.background.opacity(0.88)],
                startPoint: .top,
                endPoint: .bottom
            )

            // Restrained bottom-right cinema signature
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(String(summary.year))
                            .font(.system(size: 56, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.94))
                        Text("VESPER · \(summary.movies.count) 部电影 · \(summary.series.count) 部剧集")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .tracking(1.6)
                            .foregroundStyle(Color.white.opacity(0.72))
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .background(Cinema.hud, in: RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusXL, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    }
                }
                .padding(.trailing, 64)
                .padding(.bottom, 54)
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }
}
#endif
