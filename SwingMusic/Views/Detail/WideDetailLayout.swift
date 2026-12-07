import SwiftUI

extension EnvironmentValues {
    // Set by WideDetailLayout when the song list has room for its extra columns.
    @Entry var wideTrackColumns = false
}

// Album and playlist screens on a wide display (iPad, unfolded iPhone Duo): the artwork and details
// stay on the left while the songs scroll on the right, instead of one column stretched across the
// width. The right side uses the room for more about each song.
struct WideDetailLayout<Info: View, Songs: View>: View {
    @ViewBuilder let info: (_ width: CGFloat) -> Info
    @ViewBuilder let songs: Songs
    @Environment(AppState.self) private var state

    var body: some View {
        GeometryReader { g in
            // On the unfolded iPhone Duo the two sides meet at the fold.
            let side = Hinge.x(in: g).map { min(max($0, 280), g.size.width - 320) }
                ?? min(380, max(280, g.size.width * 0.36))
            let infoWidth = min(side - 48, 380)
            HStack(alignment: .top, spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    info(infoWidth)
                        .frame(width: infoWidth)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)
                        .padding(.bottom, 100)
                }
                .trackSwipeContainer()
                .frame(width: side)
                // The bar's soft edge drew a lighter box over this side's top.
                .scrollEdgeEffectHidden(true, for: .top)
                // Clipping cut the artwork's shadow off in a straight line down the side.
                .scrollClipDisabled()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        songs
                        Color.clear.frame(height: 100)
                    }
                    .padding(.top, 8)
                }
                .trackSwipeContainer()
                .squeezeMiniPlayer(state)
                .environment(\.wideTrackColumns, g.size.width - side >= 520)
            }
        }
    }
}

// A line of label and value for the details on the left of a wide screen.
struct WideInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum WideDetailInfo {
    // "FLAC · ~1012 kbps", or one of the formats when they are mixed.
    static func quality(_ tracks: [Track]) -> String? {
        guard !tracks.isEmpty else { return nil }
        let formats = Set(tracks.map { ($0.filepath as NSString).pathExtension.uppercased() }.filter { !$0.isEmpty })
        let rates = tracks.compactMap(\.bitrate).filter { $0 > 0 }
        var parts: [String] = []
        if !formats.isEmpty { parts.append(formats.sorted().joined(separator: ", ")) }
        if !rates.isEmpty { parts.append("~\(rates.reduce(0, +) / rates.count) kbps") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // The artists heard most in a list of songs, for a playlist: "Yung Lean, Bilderbuch and 12 more".
    static func artists(_ tracks: [Track], limit: Int = 3) -> String? {
        var counts: [String: Int] = [:]
        for t in tracks { for a in t.artists ?? [] { counts[a.name, default: 0] += 1 } }
        guard !counts.isEmpty else { return nil }
        let ranked = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        let shown = ranked.prefix(limit).joined(separator: ", ")
        return ranked.count > limit ? "\(shown) and \(ranked.count - limit) more" : shown
    }

    static func genres(_ tracks: [Track]) -> String? {
        var seen = Set<String>()
        let names = tracks.flatMap { $0.genres ?? [] }.map(\.name).filter { !$0.isEmpty && seen.insert($0).inserted }
        return names.isEmpty ? nil : names.prefix(4).joined(separator: ", ")
    }
}

enum Hinge {
    // Where a phone's window folds: the unfolded iPhone Duo bends down the middle of its inner display,
    // so wide layouts put their split there. Measured from the left of `g`. Other phones and iPads
    // have no fold and keep their own proportions (nil).
    @MainActor
    static func x(in g: GeometryProxy) -> CGFloat? {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow
        else { return nil }
        // Only the unfolded inner display is this square; a phone in landscape is about twice as wide as tall.
        let b = window.bounds
        guard b.width > b.height, b.width / b.height < 1.7 else { return nil }
        return b.width / 2 - g.frame(in: .global).minX
    }
}
