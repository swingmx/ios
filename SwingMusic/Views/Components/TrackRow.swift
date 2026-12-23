import SwiftUI

// The screen a list of tracks is shown on, so a track's menu doesn't offer to go where you already are.
enum TrackListContext: Equatable {
    case none
    case album(String)
    case artist(String)
    case folder(String)
}

private struct TrackListContextKey: EnvironmentKey {
    static let defaultValue: TrackListContext = .none
}

extension EnvironmentValues {
    var trackListContext: TrackListContext {
        get { self[TrackListContextKey.self] }
        set { self[TrackListContextKey.self] = newValue }
    }
}

// What a track's menu offers, given the screen it is on.
enum TrackMenuRules {
    enum ArtistEntry: Equatable {
        case hidden
        case single(TrackArtist)
        // Every artist on the track; `current` is the one whose screen this is, shown but inactive.
        case list([TrackArtist], current: String?)
    }

    static func showsViewAlbum(_ track: Track, in context: TrackListContext) -> Bool {
        context != .album(track.albumhash)
    }

    static func folder(of track: Track) -> String {
        (track.filepath as NSString).deletingLastPathComponent
    }

    static func showsGoToFolder(_ track: Track, in context: TrackListContext) -> Bool {
        let parent = folder(of: track)
        guard !parent.isEmpty else { return false }
        if case .folder(let path) = context { return trimmed(path) != trimmed(parent) }
        return true
    }

    static func artistEntry(_ track: Track, in context: TrackListContext) -> ArtistEntry {
        var artists = track.artists ?? []
        if artists.isEmpty { artists = [TrackArtist(name: track.artist, artisthash: track.artisthash)] }
        if case .artist(let hash) = context, artists.contains(where: { $0.artisthash == hash }) {
            return artists.count == 1 ? .hidden : .list(artists, current: hash)
        }
        return artists.count == 1 ? .single(artists[0]) : .list(artists, current: nil)
    }

    // Server folder paths may end with a slash; a track's folder doesn't.
    private static func trimmed(_ path: String) -> String {
        var p = path
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

// A work's composer, above its name.
struct ComposerLine: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.system(size: 11, weight: .semibold))
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

struct TrackRow: View {
    // What a row on a classical album shows in place of the track's own title and artists: a movement's
    // name, or a whole work when it is a single track.
    struct WorkText {
        let title: Text
        var detail: String? = nil
        var isWork = false
        // Shown where a track number would be: a movement's "II".
        var numeral: String? = nil
        // The work's own screen, offered in the row's menu.
        var route: WorkRoute? = nil
    }

    let track: Track
    @Environment(\.trackListContext) private var listContext
    @Environment(\.wideTrackColumns) private var wide
    @ObservedObject var downloadManager = DownloadManager.shared
    var num: Int? = nil
    var active: Bool = false
    var showArt: Bool = true
    var work: WorkText? = nil
    var onTap: () -> Void

    // Sizes at the default text size, scaled with the user's text size setting. The .body and
    // .subheadline styles also scale but start a point larger, which made rows feel oversized.
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var detailSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var numberSize: CGFloat = 15

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    if let n = num.map(String.init) ?? work?.numeral {
                        ZStack {
                            if active && !showArt {
                                NowPlayingIndicator(color: .appAccent)
                            } else {
                                Text(n)
                                    .font(.system(size: numberSize, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                        }
                        .frame(minWidth: 26, alignment: work == nil ? .center : .leading)
                    }

                    if showArt {
                        ZStack {
                            AlbumArt(track: track, size: 46)
                            if active {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.black.opacity(0.45))
                                NowPlayingIndicator(color: .white)
                            }
                        }
                        .frame(width: 46, height: 46)
                    }

                    if let work {
                        VStack(alignment: .leading, spacing: 3) {
                            work.title
                                .font(.system(size: titleSize, weight: work.isWork ? .semibold : .regular))
                                .foregroundStyle(active ? Color.appAccent : .primary)
                                .lineLimit(work.isWork ? nil : 1)
                                .multilineTextAlignment(.leading)
                            if let detail = work.detail {
                                Text(detail)
                                    .font(.system(size: detailSize - 1))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        downloadIndicator
                        // On a phone the name needs the width more than the track's length does.
                        if sizeClass != .compact {
                            Text(Duration.seconds(track.duration).formatted(.time(pattern: .minuteSecond)))
                                .font(.system(size: detailSize).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title)
                                .font(.system(size: titleSize))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .explicitBadge(track.isExplicit)
                            HStack(spacing: 4) {
                                downloadIndicator
                                Text(track.allArtists)
                                    .font(.system(size: detailSize))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        if wide {
                            wideColumns
                        } else {
                            Spacer(minLength: 8)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                if let route = work?.route {
                    Button { state.navigationTarget = .work(route) } label: { Label("View Work", systemImage: "music.note.list") }
                }
                TrackMenuItems(track: track)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            // rows low on screen open upward, and iOS would list the items bottom to top
            .menuOrder(.fixed)
        }
        // A movement is a single line, so its row is as short as the menu button allows.
        .padding(.horizontal, DetailLayout.inset).padding(.vertical, work?.isWork == false ? 1 : 8)
        // The system's own swipe actions: left to right adds to the queue (a full swipe does it at
        // once) or to a playlist, right to left toggles the favorite. Outside a List they need the
        // scroll view's trackSwipeContainer().
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { AudioPlayer.shared.addLast(track) } label: {
                Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
            }
            .tint(.indigo)
            Button { state.requestedTrackForPlaylist = track } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            let isFavorite = state.isTrackFavorite(track)
            Button {
                Task { await state.setTrackFavorite(track, !isFavorite) }
            } label: {
                Label(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "heart.slash.fill" : "heart.fill")
            }
            .tint(.pink)
        }
    }


    @Environment(AppState.self) var state
    @Environment(\.horizontalSizeClass) private var sizeClass

    // Column widths on wide screens.
    static let albumColumn: CGFloat = 220
    static let durationColumn: CGFloat = 64

    // The album only where songs come from several (playlists, which show artwork); on an album
    // screen it would repeat on every line. No column headers: the values speak for themselves.
    @ViewBuilder
    private var wideColumns: some View {
        Spacer(minLength: 8)
        if showArt {
            Text(track.album)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: Self.albumColumn, alignment: .leading)
        }
        HStack(spacing: 6) {
            if state.isTrackFavorite(track) {
                Image(systemName: "heart.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.appAccent)
            }
            Text(track.duration.mmss)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(width: Self.durationColumn, alignment: .trailing)
    }

    private func viewArtist(_ a: TrackArtist) {
        state.navigationTarget = .artist(Artist(stub: a.artisthash, name: a.name))
    }

    @ViewBuilder
    private var downloadIndicator: some View {
        switch downloadManager.downloads[track.trackhash] {
        case .queued:
            Image(systemName: "arrow.down.circle.dotted")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        case .downloading:
            TrackDownloadRing(hash: track.trackhash)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.red)
        default:
            if downloadManager.isDownloaded(track) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.blue)
            }
        }
    }
}

private struct TrackDownloadRing: View {
    let hash: String
    @ObservedObject private var store = DownloadProgress.shared

    var body: some View {
        let progress = store.values[hash] ?? 0
        DownloadRing(progress: progress)
            .frame(width: 10, height: 10)
            .animation(.linear(duration: 0.2), value: progress)
    }
}

// A track's menu, shared by track rows, search results and the now playing screen.
struct TrackMenuItems: View {
    let track: Track
    var showsPlayNext = true
    // the now playing screen shows its own playlist sheet; elsewhere the app's one opens
    var onAddToPlaylist: (() -> Void)? = nil
    @Environment(\.trackListContext) private var listContext
    @Environment(AppState.self) private var state

    var body: some View {
        if showsPlayNext {
            Button { AudioPlayer.shared.addNext(track) } label: {
                Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
            }
            Divider()
        }
        if TrackMenuRules.showsViewAlbum(track, in: listContext) {
            Button { state.navigationTarget = .album(Album(stub: track.albumhash, title: track.album, image: track.image, date: track.date, albumartists: track.albumartists)) } label: { Label("View Album", systemImage: "square.stack") }
        }
        switch TrackMenuRules.artistEntry(track, in: listContext) {
        case .hidden:
            EmptyView()
        case .single(let a):
            Button { viewArtist(a) } label: { Label("View Artist", systemImage: "music.mic") }
        case .list(let artists, let current):
            Menu {
                ForEach(artists, id: \.artisthash) { a in
                    Button(a.name) { viewArtist(a) }
                        .disabled(a.artisthash == current)
                }
            } label: { Label("View Artist", systemImage: "music.mic") }
        }
        Button {
            if let onAddToPlaylist { onAddToPlaylist() } else { state.requestedTrackForPlaylist = track }
        } label: { Label("Add to Playlist", systemImage: "text.badge.plus") }
        if TrackMenuRules.showsGoToFolder(track, in: listContext) {
            let parent = TrackMenuRules.folder(of: track)
            Button {
                let name = (parent as NSString).lastPathComponent
                state.navigationTarget = .folder(Folder(path: parent, name: name.isEmpty ? parent : name))
            } label: { Label("Go to Folder", systemImage: "folder") }
        }
        Divider()
        if DownloadManager.shared.isDownloaded(track) {
            Button(role: .destructive) { DownloadManager.shared.removeDownload(track) } label: { Label("Remove Download", systemImage: "trash") }
        } else if isDownloading {
            Button(role: .destructive) { DownloadManager.shared.cancel(track) } label: { Label("Cancel Download", systemImage: "xmark.circle") }
        } else {
            Button { DownloadManager.shared.download(track) } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
    }

    private var isDownloading: Bool {
        switch DownloadManager.shared.downloads[track.trackhash] {
        case .queued, .downloading: true
        default: false
        }
    }

    private func viewArtist(_ a: TrackArtist) {
        state.navigationTarget = .artist(Artist(stub: a.artisthash, name: a.name))
    }
}

// The playing song's mark next to its title: four bars that jump with the music's kicks, read from
// the player's bass tap (BeatTap), each a few hundredths of a second behind the one before, so it
// reads like a little level meter. One Canvas redrawn 20 times a second, only while playing.
struct NowPlayingIndicator: View {
    var color: Color = .accentColor
    @ObservedObject private var player = AudioPlayer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppState.self) private var state
    private static let shape: [Double] = [0.75, 1, 0.85, 0.6]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !player.playing || reduceMotion || state.showPlayer)) { ctx in
            let t = player.smoothTime(at: ctx.date)
            let levels = Self.shape.indices.map { i -> Double in
                guard player.playing, !reduceMotion else { return 0.35 }
                let p = player.beatPulse(at: t - Double(i) * 0.05)
                return 0.22 + 0.78 * p * Self.shape[i]
            }
            Canvas { gc, size in
                let n = CGFloat(levels.count), gap: CGFloat = 2.5
                let w = (size.width - gap * (n - 1)) / n
                for (i, level) in levels.enumerated() {
                    let h = max(w, size.height * CGFloat(level))
                    let r = CGRect(x: CGFloat(i) * (w + gap), y: size.height - h, width: w, height: h)
                    gc.fill(Path(roundedRect: r, cornerRadius: w / 2), with: .color(color))
                }
            }
        }
        .frame(width: 18, height: 16)
        .accessibilityElement()
        .accessibilityLabel(player.playing ? "Now playing" : "Paused")
    }
}

struct Bars: View {
    var color: Color = .white
    @State private var go = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(color)
                    .frame(width: 3, height: go ? CGFloat.random(in: 4...14) : 3)
                    .animation(
                        .easeInOut(duration: 0.4 + Double(i) * 0.08)
                        .repeatForever(autoreverses: true)
                        .delay(Double(i) * 0.06),
                        value: go
                    )
            }
        }
        .onAppear { go = true }
    }
}
