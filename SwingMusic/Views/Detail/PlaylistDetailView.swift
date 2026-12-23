import SwiftUI

struct PlaylistDetailView: View {
    let id: String
    let name: String
    // The playlist as it was when opened, so its cover shows straight away.
    var playlist: Playlist? = nil
    @Environment(AppState.self) var state
    @State private var info: Playlist?
    @State private var tracks: [Track] = []
    @State private var loading = true
    @State private var bgImage: UIImage?
    @State private var isOfflineCopy = false
    // The size class, not the device: an unfolded iPhone Duo has iPad-like room.
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if sizeClass == .regular, UIDevice.current.userInterfaceIdiom == .phone {
                wideBody
                    .detailScrollTitle(name, after: .greatestFiniteMagnitude)
            } else {
                narrowBody
                    .squeezeMiniPlayer(state)
                    .detailScrollTitle(name, after: 300)
            }
        }
        .detailBackground(bgImage)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                CollectionActionsMenu(tracks: tracks, group: DownloadManager.DownloadGroup(
                    id: "playlist:\(id)", kind: .playlist, name: name,
                    image: tracks.first?.image ?? "", trackHashes: tracks.map { $0.trackhash },
                    cover: cover?.customImage))
            }
        }
        .environment(\.leavesAfterDownloadRemoval, isOfflineCopy)
        .task { await load() }
    }

    private var narrowBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                header
                    .padding(.top, 40)

                VStack(spacing: 0) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                        TrackRow(track: t, active: state.isCurrentTrack(t)) {
                            state.player.play(t, from: tracks, source: .playlist(id), name: name)
                        }
                    }
                }
                .padding(.top, 24)

                if !tracks.isEmpty {
                    DetailFooter(songCount: tracks.count, totalSeconds: tracks.reduce(0) { $0 + $1.duration })
                }
                Color.clear.frame(height: 100)
            }
        }
        .trackSwipeContainer()
    }

    // Wide screens: details on the left, songs with album and quality columns on the right.
    private var wideBody: some View {
        WideDetailLayout { width in
            VStack(alignment: .leading, spacing: 14) {
                PlaylistImageGrid(playlist: state.allPlaylists.first { $0.id == id }, size: width)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                    Text("Playlist")
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                }
                DetailPlayButtons(
                    play: { state.player.playAll(tracks, source: .playlist(id), name: name) },
                    shuffle: { state.player.playAll(tracks, shuffled: true, source: .playlist(id), name: name) }
                )
                .padding(.horizontal, -20)
                .disabled(tracks.isEmpty)
                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        WideInfoRow(label: "Length",
                                    value: "\(tracks.count) \(tracks.count == 1 ? "Song" : "Songs"), \(DetailFooter.duration(tracks.reduce(0) { $0 + $1.duration }))")
                        if let a = WideDetailInfo.artists(tracks) { WideInfoRow(label: "Artists", value: a) }
                        if let g = WideDetailInfo.genres(tracks) { WideInfoRow(label: "Genre", value: g) }
                        if let q = WideDetailInfo.quality(tracks) { WideInfoRow(label: "Quality", value: q) }
                    }
                    .padding(.top, 8)
                }
            }
        } songs: {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                TrackRow(track: t, num: i + 1, active: state.isCurrentTrack(t)) {
                    state.player.play(t, from: tracks, source: .playlist(id), name: name)
                }
            }
            if loading && tracks.isEmpty {
                ProgressView().tint(.secondary).frame(maxWidth: .infinity, minHeight: 200)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            GeometryReader { geo in
                let minY = geo.frame(in: .scrollView).minY
                PlaylistImageGrid(playlist: cover, size: coverSize)
                    .scaleEffect(minY > 0 ? 1 + minY / 600 : 1 + minY / 2400, anchor: .bottom)
                    .offset(y: minY > 0 ? -minY * 0.3 : -minY * 0.2)
                    .opacity(minY < 0 ? max(0.25, 1 + minY / 500) : 1)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: coverSize)
            .padding(.top, 16)

            Text(name)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text("Playlist")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)

            DetailPlayButtons(
                play: { state.player.playAll(tracks, source: .playlist(id), name: name) },
                shuffle: { state.player.playAll(tracks, shuffled: true, source: .playlist(id), name: name) }
            )
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
    }

    // The server's copy once loaded, before that the one this was opened with. The library's list is
    // only a fallback: it is empty until the Playlists screen has been opened.
    private var cover: Playlist? {
        info ?? playlist ?? state.allPlaylists.first { $0.id == id }
    }

    private var coverSize: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 300 : 250
    }

    private func load() async {
        if let d = try? await API.shared.playlist(id) {
            tracks = d.tracks
            info = d.info
            DownloadManager.shared.setCover(d.info.customImage, forGroup: "playlist:\(id)")
            await loadBgImage(p: d.info)
        } else if let group = DownloadManager.shared.downloadGroups.first(where: { $0.id == "playlist:\(id)" }) {
            tracks = DownloadManager.shared.tracks(in: group)
            isOfflineCopy = !tracks.isEmpty
            // The saved cover when the playlist has one, else the downloaded tracks' own artwork.
            let offline = Playlist(stub: id, name: name, image: group.cover, images: Self.coverImages(tracks))
            info = offline
            await loadBgImage(p: offline)
        }
        loading = false
    }

    // The first four different covers among a playlist's tracks, for its 2×2 cover.
    nonisolated static func coverImages(_ tracks: [Track]) -> [PlaylistImage] {
        var seen = Set<String>()
        return tracks.map(\.image).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(4).map { PlaylistImage(image: $0) }
    }

    private func loadBgImage(p: Playlist) async {
        var hashes: [String] = []
        if let img = p.image, img != "None", !img.isEmpty { hashes.append(img) }
        hashes += (p.images ?? []).compactMap { $0.image }.filter { $0 != "None" && !$0.isEmpty }
        if hashes.count < 4 {
            hashes += tracks.map { $0.image }.filter { !$0.isEmpty }
        }
        var seen = Set<String>()
        let unique = hashes.filter { seen.insert($0).inserted }.prefix(9)
        guard !unique.isEmpty else { return }

        let images = await withTaskGroup(of: (Int, UIImage)?.self) { group -> [UIImage] in
            for (i, h) in unique.enumerated() {
                group.addTask {
                    guard let url = API.shared.img(h, size: "small"),
                          let data = await ImageDiskCache.fetch([url], token: API.shared.token),
                          let img = UIImage(data: data) else { return nil }
                    return (i, img)
                }
            }
            var collected: [(Int, UIImage)] = []
            for await r in group { if let r { collected.append(r) } }
            return collected.sorted { $0.0 < $1.0 }.map { $0.1 }
        }

        guard let mosaic = Self.mosaic(images) else { return }
        withAnimation { bgImage = mosaic }
    }

    static func mosaic(_ images: [UIImage], side: CGFloat = 600) -> UIImage? {
        guard !images.isEmpty else { return nil }
        if images.count == 1 { return images[0] }
        let cols = images.count <= 4 ? 2 : 3
        let rows = Int(ceil(Double(images.count) / Double(cols)))
        let cell = side / CGFloat(cols)
        let height = cell * CGFloat(rows)
        let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: height))
        return r.image { _ in
            for (i, img) in images.enumerated() {
                let x = CGFloat(i % cols) * cell
                let y = CGFloat(i / cols) * cell
                img.draw(in: CGRect(x: x, y: y, width: cell, height: cell))
            }
        }
    }
}
