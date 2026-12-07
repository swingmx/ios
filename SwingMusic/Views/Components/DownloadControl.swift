import SwiftUI

struct DownloadControl: View {
    let tracks: [Track]
    var size: CGFloat = 46
    var group: DownloadManager.DownloadGroup? = nil
    @ObservedObject private var dm = DownloadManager.shared
    @ObservedObject private var progressStore = DownloadProgress.shared

    private var total: Int { tracks.count }

    private var completedCount: Int {
        tracks.filter { dm.downloads[$0.trackhash] == .completed }.count
    }

    private var activeProgress: Double {
        tracks.reduce(0.0) { acc, t in
            if case .downloading = dm.downloads[t.trackhash] { return acc + (progressStore.values[t.trackhash] ?? 0) }
            return acc
        }
    }

    private var isActive: Bool {
        tracks.contains { t in
            switch dm.downloads[t.trackhash] {
            case .downloading, .queued: return true
            default: return false
            }
        }
    }

    private var allDone: Bool { total > 0 && completedCount == total }

    private var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, (Double(completedCount) + activeProgress) / Double(total))
    }

    var body: some View {
        Button(action: tap) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5))

                if allDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                } else if isActive {
                    Circle()
                        .trim(from: 0, to: max(0.02, progress))
                        .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(size * 0.22)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.white)
                        .frame(width: size * 0.18, height: size * 0.18)
                } else {
                    Image(systemName: "arrow.down")
                        .font(.system(size: size * 0.4, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: progress)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: allDone)
        }
        .buttonStyle(Pressed())
        .accessibilityLabel(allDone ? "Downloaded" : isActive ? "Cancel Download" : "Download")
    }

    private func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if allDone {
            if let group { dm.removeGroup(group) } else { for t in tracks { dm.removeDownload(t) } }
        } else if isActive {
            if let group { dm.removeGroup(group) } else { for t in tracks { dm.cancel(t) } }
        } else {
            dm.downloadAll(tracks, group: group)
        }
    }
}

struct DownloadRing: View {
    let progress: Double
    var lineWidth: CGFloat = 1.5

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.gray.opacity(0.35), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, min(progress, 1)))
                .stroke(.green, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}

// The heart next to the ⋯ menu on album and artist screens.
struct FavoriteButton: View {
    let isFavorite: Bool
    let toggle: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            toggle()
        } label: {
            FavoriteHeart(isFavorite: isFavorite, on: .pink, off: .primary)
        }
        .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
    }
}

// The heart symbol of every favorite button. Liking swaps in the filled heart with Off Up (the new
// state is what matters), bounces it once and scatters a few small hearts and dots in different
// colors around it; unliking only swaps it back. Reduce Motion keeps only the swap.
// Size it with .font, like any symbol: the particles scale with it and draw outside its frame
// without changing the layout.
struct FavoriteHeart: View {
    let isFavorite: Bool
    var on: Color = .pink
    var off: Color = .primary
    @State private var likes = 0
    @State private var size: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.heartParticleColors) private var particleColors
    // Changes in the first moment after appearing are the saved state arriving (opening the player,
    // switching between lyrics and player), not a like, so they don't celebrate.
    @State private var appeared = Date.distantFuture

    var body: some View {
        Image(systemName: isFavorite ? "heart.fill" : "heart")
            .foregroundStyle(isFavorite ? on : off)
            .contentTransition(.symbolEffect(isFavorite ? .replace.offUp : .replace.downUp))
            .symbolEffect(.bounce.up.wholeSymbol, value: likes)
            .onGeometryChange(for: CGFloat.self) { max($0.size.width, $0.size.height) } action: { size = $0 }
            .background {
                // Always in place (invisible at rest): added only on the first like, its animation
                // didn't run, because it starts when the trigger changes, not when it appears.
                if !reduceMotion { HeartParticles(seed: likes, tint: on, colors: particleColors, size: size) }
            }
            .onAppear { appeared = Date() }
            .onChange(of: isFavorite) { was, now in
                guard Date().timeIntervalSince(appeared) > 0.8 else { return }
                if now, !was, !reduceMotion { likes += 1 }
            }
    }
}

// A handful of small hearts and dots thrown out of a liked heart. Every like gets its own scatter
// (angles, distances, sizes, colors and a little spin vary), so it never repeats as a perfect ring.
private struct HeartParticles: View {
    let seed: Int
    let tint: Color
    var colors: [Color] = []
    let size: CGFloat

    private struct Particle {
        let angle, distance, scale, spin, delay: Double
        let color: Color
        let heart: Bool
    }

    private var particles: [Particle] {
        var state = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 | 1
        func next() -> Double {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Double(state % 10_000) / 10_000
        }
        let palette: [Color] = colors.isEmpty ? [tint, .red, .orange, .purple, .yellow, tint, .pink] : colors
        let count = 9
        return (0..<count).map { i in
            // Spread evenly enough to surround the heart, with jitter so no two likes look alike.
            let angle = (Double(i) + next() * 0.7) / Double(count) * 2 * .pi
            return Particle(angle: angle,
                            distance: 0.85 + next() * 0.75,
                            scale: 0.16 + next() * 0.16,
                            spin: (next() - 0.5) * 80,
                            delay: next() * 0.08,
                            color: palette[Int(next() * Double(palette.count)) % palette.count],
                            heart: next() < 0.55)
        }
    }

    var body: some View {
        let parts = particles
        KeyframeAnimator(initialValue: 0.0, trigger: seed) { p in
            ZStack {
                ForEach(parts.indices, id: \.self) { i in
                    let part = parts[i]
                    // Each particle starts a little later than the last one, leaves fast and slows
                    // down, drifts up a touch as it goes, and shrinks away at the end.
                    let t = min(max((p - part.delay) / (1 - part.delay), 0), 1)
                    let out = 1 - pow(1 - t, 3)
                    let fade = t < 0.15 ? t / 0.15 : 1 - max(0, (t - 0.55) / 0.45)
                    let d = size * (0.45 + part.distance * out)
                    Group {
                        if part.heart {
                            Image(systemName: "heart.fill").font(.system(size: size * part.scale * 1.6))
                        } else {
                            Circle().frame(width: size * part.scale, height: size * part.scale)
                        }
                    }
                    .foregroundStyle(part.color)
                    .rotationEffect(.degrees(part.spin * out))
                    .scaleEffect(max(0.01, fade))
                    .offset(x: cos(part.angle) * d, y: sin(part.angle) * d - size * 0.25 * out)
                    .opacity(fade)
                }
            }
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(0.0, duration: 0.001)
                LinearKeyframe(1.0, duration: 0.75)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// The ⋯ toolbar menu on album, playlist, mix and artist screens.
// `queueTracks` supplies what Play Next / Add to Queue use, for screens whose full list is fetched on demand.
// `download` replaces downloading `tracks` into `group`, for screens that download more than they show.
// A nil `group` shows Download disabled.
struct CollectionActionsMenu: View {
    let tracks: [Track]
    var group: DownloadManager.DownloadGroup?
    var queueTracks: (() async -> [Track])?
    var download: (() async -> Void)?
    var saved: Bool? = nil
    var toggleSaved: (() -> Void)? = nil
    @ObservedObject private var dm = DownloadManager.shared
    @Environment(\.displayScale) private var displayScale
    @Environment(\.leavesAfterDownloadRemoval) private var leavesAfterRemoval
    @Environment(\.dismiss) private var dismiss

    private var savedGroup: DownloadManager.DownloadGroup? {
        group.flatMap { g in dm.downloadGroups.first { $0.id == g.id } }
    }

    // Download state is measured over what the download covers, not only what is on screen.
    private var hashes: [String] {
        if let savedGroup { return savedGroup.trackHashes }
        return download == nil ? tracks.map(\.trackhash) : []
    }

    private var allDownloaded: Bool {
        !hashes.isEmpty && hashes.allSatisfy { dm.downloads[$0] == .completed }
    }

    private var isDownloading: Bool {
        hashes.contains { hash in
            switch dm.downloads[hash] {
            case .downloading, .queued: true
            default: false
            }
        }
    }

    private var progress: Double {
        guard !hashes.isEmpty else { return 0 }
        let done = hashes.reduce(0.0) { acc, hash in
            switch dm.downloads[hash] {
            case .completed: acc + 1
            case .downloading: acc + (DownloadProgress.shared.values[hash] ?? 0)
            default: acc
            }
        }
        return min(1, done / Double(hashes.count))
    }

    // Menu items only take images, so the ring is rendered to one; it reflects progress when the menu opens.
    private var progressIcon: Image {
        let renderer = ImageRenderer(content: DownloadRing(progress: progress, lineWidth: 2.5).frame(width: 22, height: 22))
        renderer.scale = displayScale
        guard let image = renderer.uiImage else { return Image(systemName: "arrow.down.circle.dotted") }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal))
    }

    private func enqueue(_ add: @escaping @MainActor ([Track]) -> Void) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { @MainActor in
            add(await queueTracks?() ?? tracks)
        }
    }

    var body: some View {
        let _ = Self._printChanges()
        Menu {
            Button { enqueue { AudioPlayer.shared.addNext($0) } } label: {
                Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Button { enqueue { AudioPlayer.shared.addLast($0) } } label: {
                Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            if let toggleSaved {
                Button(action: toggleSaved) {
                    saved == true
                        ? Label("Remove from Saved Mixes", systemImage: "bookmark.slash")
                        : Label("Save Mix", systemImage: "bookmark")
                }
            }
            Divider()
            if let group {
                if allDownloaded {
                    Button(role: .destructive) {
                        dm.removeGroup(savedGroup ?? group)
                        if leavesAfterRemoval { dismiss() }
                    } label: { Label("Remove Download", systemImage: "trash") }
                } else if isDownloading {
                    Button(role: .destructive) {
                        dm.removeGroup(savedGroup ?? group)
                    } label: {
                        Label { Text("Cancel Download") } icon: { progressIcon }
                    }
                } else {
                    Button {
                        if let download {
                            Task { await download() }
                        } else {
                            dm.downloadAll(tracks, group: group)
                        }
                    } label: { Label("Download", systemImage: "arrow.down.circle") }
                }
            } else {
                Button {} label: { Label("Download", systemImage: "arrow.down.circle") }
                    .disabled(true)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More actions")
    }
}

extension EnvironmentValues {
    // Set by screens showing their downloaded copy: once the download is removed there is nothing
    // left to show, so removing it goes back to the previous screen.
    @Entry var leavesAfterDownloadRemoval = false
}

extension EnvironmentValues {
    // A little easter egg: the hearts that fly out of a like take the colors of the artist's banner on an
    // artist page, and the cover's most striking colors in the player and on album pages. Empty elsewhere.
    @Entry var heartParticleColors: [Color] = []
}

// The few colors a cover is remembered by: the hues that are both vivid and take up a good part of the
// picture, most prominent first. Used for the like hearts in the player and on album pages.
enum CoverPalette {
    static func load(_ url: URL?) async -> [Color] {
        guard let url else { return [] }
        var image = ImageDiskCache.image(for: url)
        if image == nil {
            var req = URLRequest(url: url)
            if let tk = API.shared.token { req.setValue("Bearer \(tk)", forHTTPHeaderField: "Authorization") }
            if let (data, _) = try? await Net.session.data(for: req) { image = UIImage(data: data) }
        }
        guard let image else { return [] }
        return await Task.detached(priority: .utility) { colors(of: image) }.value
    }

    nonisolated static func colors(of image: UIImage, max count: Int = 3) -> [Color] {
        guard let cg = image.cgImage else { return [] }
        let side = 32
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard ok else { return [] }
        // Hue buckets weighted by area and vividness, so one bright speck can't beat a whole background.
        let bins = 18
        var weight = [CGFloat](repeating: 0, count: bins)
        var sumS = [CGFloat](repeating: 0, count: bins), sumB = [CGFloat](repeating: 0, count: bins)
        var sumX = [CGFloat](repeating: 0, count: bins), sumY = [CGFloat](repeating: 0, count: bins)
        for i in stride(from: 0, to: px.count, by: 4) {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(red: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
                .getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            guard s > 0.22, b > 0.2 else { continue }
            let w = s * s * b
            let k = min(bins - 1, Int(h * CGFloat(bins)))
            weight[k] += w
            sumS[k] += s * w; sumB[k] += b * w
            sumX[k] += cos(h * 2 * .pi) * w; sumY[k] += sin(h * 2 * .pi) * w
        }
        guard let top = weight.max(), top > 0 else { return [] }
        var picks: [(h: CGFloat, s: CGFloat, b: CGFloat)] = []
        for k in weight.indices.sorted(by: { weight[$0] > weight[$1] }) {
            let w = weight[k]
            guard w >= top * 0.18, picks.count < count else { break }
            var h = atan2(sumY[k], sumX[k]) / (2 * .pi)
            if h < 0 { h += 1 }
            let far = picks.allSatisfy { p in let d = abs(p.h - h); return min(d, 1 - d) > 0.07 }
            if far { picks.append((h, sumS[k] / w, sumB[k] / w)) }
        }
        return picks.map {
            Color(hue: Double($0.h), saturation: Double(min(1, max(0.55, $0.s * 1.15))), brightness: Double(max($0.b, 0.88)))
        }
    }
}
