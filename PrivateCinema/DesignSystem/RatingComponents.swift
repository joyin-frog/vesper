import AppKit
import SwiftUI

/// Warm cinema star accent matching Vesper's darkroom palette.
enum RatingPalette {
    static let starActive = Color(red: 0.95, green: 0.44, blue: 0.11)
    static let imdbYellow = Color(red: 0.96, green: 0.77, blue: 0.09)
    static let tomatoRed = Color(red: 0.98, green: 0.20, blue: 0.04)
    static let tomatoLeaf = Color(red: 0.18, green: 0.70, blue: 0.27)
    static let popcornTop = Color(red: 0.98, green: 0.82, blue: 0.31)
    static let popcornStripe = Color(red: 0.90, green: 0.22, blue: 0.21)
    static let traktRed = Color(red: 0.93, green: 0.11, blue: 0.14)
    static let metacriticGreen = Color(red: 0.40, green: 0.80, blue: 0.20)
    static let letterboxdOrange = Color(red: 1.0, green: 0.50, blue: 0.0)
    static let letterboxdGreen = Color(red: 0.0, green: 0.88, blue: 0.33)
    static let letterboxdBlue = Color(red: 0.25, green: 0.74, blue: 0.96)
}

/// Crisp, recognizable mini brand mark for each external rating source.
struct ExternalRatingBrandMark: View {
    let source: ExternalRatingSource

    var body: some View {
        switch source {
        case .imdb:
            Text("IMDb")
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RatingPalette.imdbYellow, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        case .tomatoes:
            ZStack(alignment: .top) {
                Circle()
                    .fill(RatingPalette.tomatoRed)
                    .frame(width: 11, height: 11)
                    .offset(y: 2)
                Capsule()
                    .fill(RatingPalette.tomatoLeaf)
                    .frame(width: 6, height: 3)
                    .offset(y: 1)
            }
            .frame(width: 13, height: 14)
        case .tomatoesAudience:
            ZStack(alignment: .top) {
                HStack(spacing: -2) {
                    Circle().fill(RatingPalette.popcornTop).frame(width: 5, height: 5)
                    Circle().fill(RatingPalette.popcornTop).frame(width: 6, height: 6).offset(y: -1)
                    Circle().fill(RatingPalette.popcornTop).frame(width: 5, height: 5)
                }
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 10, height: 9)
                    .overlay {
                        HStack(spacing: 2) {
                            Rectangle().fill(RatingPalette.popcornStripe).frame(width: 2)
                            Rectangle().fill(RatingPalette.popcornStripe).frame(width: 2)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                    .offset(y: 4)
            }
            .frame(width: 13, height: 14)
        case .trakt:
            ZStack {
                Circle()
                    .fill(RatingPalette.traktRed)
                    .frame(width: 13, height: 13)
                Image(systemName: "checkmark")
                    .font(.system(size: 7, weight: .black))
                    .foregroundStyle(Color.white)
            }
        case .metacritic:
            Text("M")
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(Color.black)
                .frame(width: 14, height: 14)
                .background(RatingPalette.metacriticGreen, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        case .letterboxd:
            HStack(spacing: -2) {
                Circle().fill(RatingPalette.letterboxdOrange).frame(width: 6, height: 6)
                Circle().fill(RatingPalette.letterboxdGreen).frame(width: 6, height: 6)
                Circle().fill(RatingPalette.letterboxdBlue).frame(width: 6, height: 6)
            }
        case .tmdb:
            Text("TMDB")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Cinema.text)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Cinema.ink(0.14), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
    }
}

/// Popover listing all fetched external rating sources with vote counts and outbound links.
struct ExternalRatingsPopoverView: View {
    let ratings: ExternalMediaRatings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("外部评分")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                Text("MDBList")
                    .font(.system(size: 11))
                    .foregroundStyle(Cinema.muted)
            }
            .padding(.bottom, 10)

            Divider().opacity(0.25)

            ForEach(Array(ratings.entries.enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    Divider().opacity(0.16)
                }
                HStack(spacing: 10) {
                    ExternalRatingBrandMark(source: entry.source)
                        .frame(width: 30, alignment: .center)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.source.displayName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Cinema.text)
                            .lineLimit(1)
                        if let votes = entry.formattedVotes {
                            Text(votes)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Cinema.secondary)
                        }
                    }

                    Spacer(minLength: 10)

                    Text(entry.detailedDisplayValue)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(Cinema.text)

                    if let url = entry.destinationURL {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Cinema.secondary)
                                .frame(width: 22, height: 22)
                                .background(Cinema.ink(0.08), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("在浏览器中打开 \(entry.source.displayName)")
                        .accessibilityLabel("在浏览器中打开 \(entry.source.displayName)")
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .padding(14)
        .frame(width: 292)
    }
}

/// Interactive 5-star half-star selector with a floating hover score badge (e.g. "4.5")
/// and an optional minimal note button directly alongside.
struct PersonalStarRatingStrip: View {
    let rating10: Int?
    let hasNote: Bool
    var starSize: CGFloat = 15
    var onDarkBackdrop: Bool = true
    var compact: Bool = false
    let onRate: (Int?) -> Void
    let onToggleNote: () -> Void

    private var hoveredValueState = State<Int?>(wrappedValue: nil)
    private var hoveredValue: Int? {
        get { hoveredValueState.wrappedValue }
        nonmutating set { hoveredValueState.wrappedValue = newValue }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var displayedRating10: Int {
        hoveredValue ?? (rating10 ?? 0)
    }

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            HStack(spacing: compact ? 2 : 3) {
                ForEach(1...5, id: \.self) { index in
                    starCell(index: index)
                }
            }
            .onHover { hovering in
                if !hovering {
                    hoveredValue = nil
                }
            }

            Rectangle()
                .fill(onDarkBackdrop ? Color.white.opacity(0.18) : Cinema.cardBorder(0.18))
                .frame(width: 1, height: compact ? 12 : 14)

            Button(action: onToggleNote) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: hasNote ? "note.text" : "square.and.pencil")
                        .font(.system(size: compact ? 11 : 12, weight: .medium))
                        .foregroundStyle(noteIconColor)
                        .frame(width: compact ? 20 : 22, height: compact ? 20 : 22)
                        .contentShape(Rectangle())
                    if hasNote {
                        Circle()
                            .fill(RatingPalette.starActive)
                            .frame(width: 5, height: 5)
                            .offset(x: 1, y: 1)
                    }
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(hasNote ? "查看或编辑观影感想" : "记一句观影感想")
            .accessibilityLabel(hasNote ? "编辑观影感想" : "添加观影感想")
        }
        .padding(.horizontal, compact ? 10 : 12)
        .frame(height: compact ? 28 : 34)
        .background(
            onDarkBackdrop ? Color.white.opacity(0.10) : Cinema.tonalFill,
            in: Capsule()
        )
        .overlay {
            Capsule()
                .strokeBorder(
                    onDarkBackdrop ? Color.white.opacity(0.16) : Cinema.cardBorder(0.14),
                    lineWidth: Cinema.hairlineWidth
                )
                .allowsHitTesting(false)
        }
    }

    private var noteIconColor: Color {
        if onDarkBackdrop {
            return hasNote ? Color.white.opacity(0.95) : Color.white.opacity(0.60)
        }
        return hasNote ? Cinema.text : Cinema.secondary
    }

    private func starCell(index: Int) -> some View {
        let leftVal = index * 2 - 1
        let rightVal = index * 2
        let isHoveredCell = hoveredValue == leftVal || hoveredValue == rightVal

        return ZStack {
            starImage(leftVal: leftVal, rightVal: rightVal)
                .font(.system(size: starSize, weight: .semibold))
                .foregroundStyle(starColor(leftVal: leftVal))
                .scaleEffect(isHoveredCell && !reduceMotion ? 1.12 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHoveredCell)

            HStack(spacing: 0) {
                halfHitZone(value: leftVal)
                halfHitZone(value: rightVal)
            }
            .frame(width: starSize + 3, height: starSize + 6)
        }
        .frame(width: starSize + 3, height: starSize + 4)
        .overlay(alignment: .top) {
            if isHoveredCell, let val = hoveredValue {
                Text(String(format: "%.1f", Double(val) / 2.0))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: Cinema.hairlineWidth)
                    }
                    .fixedSize()
                    .offset(y: -(starSize + 10))
                    .allowsHitTesting(false)
            }
        }
    }

    private func halfHitZone(value: Int) -> some View {
        let label = String(format: "评 %.1f 星", Double(value) / 2.0)
        return Button {
            let next: Int? = (rating10 == value) ? nil : value
            onRate(next)
        } label: {
            Color.clear
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(label)
        .onHover { hovering in
            if hovering {
                hoveredValue = value
            }
        }
    }

    private func starImage(leftVal: Int, rightVal: Int) -> Image {
        if displayedRating10 >= rightVal {
            return Image(systemName: "star.fill")
        }
        if displayedRating10 >= leftVal {
            return Image(systemName: "star.leadinghalf.filled")
        }
        return Image(systemName: "star")
    }

    private func starColor(leftVal: Int) -> Color {
        if displayedRating10 >= leftVal {
            return RatingPalette.starActive
        }
        return onDarkBackdrop ? Color.white.opacity(0.38) : Cinema.ink(0.32)
    }
}

/// Minimal popover editor for viewing notes (zero footprint on the detail page when closed).
struct PersonalNotePopoverView: View {
    let title: String
    let rating10: Int?
    let initialNote: String
    let onSave: (String) -> Void
    let onClear: () -> Void
    let onCancel: () -> Void

    private var draftState: State<String>
    private var draft: String {
        get { draftState.wrappedValue }
        nonmutating set { draftState.wrappedValue = newValue }
    }

    init(
        title: String,
        rating10: Int?,
        initialNote: String,
        onSave: @escaping (String) -> Void,
        onClear: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.rating10 = rating10
        self.initialNote = initialNote
        self.onSave = onSave
        self.onClear = onClear
        self.onCancel = onCancel
        self.draftState = State(wrappedValue: initialNote)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Cinema.text)
                Spacer()
                if let rating10, (1...10).contains(rating10) {
                    Text(String(format: "★ %.1f", Double(rating10) / 2.0))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(RatingPalette.starActive)
                }
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: draftState.projectedValue)
                    .font(.system(size: 12))
                    .foregroundStyle(Cinema.text)
                    .scrollContentBackground(.hidden)
                    .frame(height: 84)
                    .padding(6)
                    .background(Cinema.tonalFill, in: RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Cinema.radiusSM, style: .continuous)
                            .strokeBorder(Cinema.cardBorder(0.14), lineWidth: Cinema.hairlineWidth)
                            .allowsHitTesting(false)
                    }

                if draft.isEmpty {
                    Text("随手记一句感想或印象最深的瞬间…")
                        .font(.system(size: 12))
                        .foregroundStyle(Cinema.muted)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }

            HStack {
                if !initialNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("清空") {
                        onClear()
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 11))
                    .foregroundStyle(Cinema.secondary)
                    .accessibilityLabel("清空感想")
                }

                Spacer()

                Button("取消") {
                    onCancel()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Cinema.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .accessibilityLabel("取消编辑感想")

                Button("保存") {
                    onSave(draft)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Cinema.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Cinema.primaryFill, in: Capsule())
                .accessibilityLabel("保存感想")
            }
        }
        .padding(14)
        .frame(width: 308)
    }
}
