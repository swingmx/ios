import SwiftUI

struct AlbumDetailView: View {
    // The album as it was when opened (from a card, a search result or a track), so the header shows
    // straight away, moving in with the screen; the server's copy replaces it once loaded.
    let album: Album
    @Environment(AppState.self) var state
    @State private var detail: AlbumDetail?
    @State private var loading = true
    @State private var bgImage: UIImage?
    @State private var isOfflineCopy = false
    @State private var similar: [Album] = []
    @State private var coverColors: [Color] = []
    // The size class, not the device: an unfolded iPhone Duo has iPad-like room.
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var hash: String { album.albumhash }
    private var info: Album { detail?.info ?? album }
    private var tracks: [Track] { detail?.tracks ?? [] }

    var body: some View {
        Group {
            if sizeClass == .regular, UIDevice.current.userInterfaceIdiom == .phone {
                wideBody
                    .detailScrollTitle(info.title, after: .greatestFiniteMagnitude)
            } else {
                narrowBody
                    .squeezeMiniPlayer(state)
                    .detailScrollTitle(info.title, after: 330)
            }
        }
        .detailBackground(bgImage)
        .environment(\.heartParticleColors, coverColors)
        .task(id: bgImage.map { ObjectIdentifier($0) }) {
            guard let img = bgImage else { return }
            coverColors = await Task.detached(priority: .utility) { CoverPalette.colors(of: img) }.value
        }
        .toolbar { toolbarItems }
        .environment(\.leavesAfterDownloadRemoval, isOfflineCopy)
        .task {
            // The background comes from the artwork already known, without waiting for the details.
            async let background: Void = loadBgImage(album.image)
            await load()
            await background
        }
    }

    private var narrowBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                header
                if let d = detail {
                    trackList(d)
                    DetailFooter(
                        date: d.info.date.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .long, time: .omitted) },
                        songCount: d.tracks.count,
                        totalSeconds: d.info.duration ?? d.tracks.reduce(0) { $0 + $1.duration },
                        copyright: d.info.copyright
                    )
                    // Below the tracks in the web client's order. None of it is kept offline.
                    if !isOfflineCopy {
                        if let others = d.otherVersions, !others.isEmpty {
                            albumRow("Other Versions", albums: others, comparedTo: d.info)
                                .padding(.top, 28)
                        }
                        ForEach(d.moreFromSections, id: \.artist.artisthash) { section in
                            albumRow("More from \(section.artist.name)", albums: section.albums,
                                     link: Artist(stub: section.artist.artisthash, name: section.artist.name))
                                .padding(.top, 28)
                        }
                        // Saved stats are frozen at download time, so they are only shown live.
                        if let listening = d.listening {
                            StatsRow(listening: listening, color: d.info.color)
                                .padding(.top, 28)
                        }
                        if !similar.isEmpty {
                            albumRow("Similar Albums", albums: similar)
                                .padding(.top, 28)
                        }
                    }
                } else if loading {
                    ProgressView().tint(.secondary).frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    Text("Couldn't load this album")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
                Color.clear.frame(height: 100)
            }
        }
        .trackSwipeContainer()
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        if let d = detail {
            ToolbarItemGroup(placement: .topBarTrailing) {
                FavoriteButton(isFavorite: state.isAlbumFavorite(d.info)) {
                    let album = d.info
                    Task { await state.setAlbumFavorite(album, !state.isAlbumFavorite(album)) }
                }
                CollectionActionsMenu(
                    tracks: sortedTracks(d.tracks),
                    group: DownloadManager.DownloadGroup(
                        id: "album:\(hash)", kind: .album, name: d.info.title,
                        image: d.info.image, trackHashes: d.tracks.map { $0.trackhash })
                )
            }
        }
    }

    // Wide screens: details on the left, songs with more columns on the right.
    private var wideBody: some View {
        WideDetailLayout { width in
            VStack(alignment: .leading, spacing: 14) {
                AlbumCover(album: info, size: width)
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
                VStack(alignment: .leading, spacing: 4) {
                    Text(info.title)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .explicitBadge(tracks.contains { $0.isExplicit })
                    Button {
                        let a = info.albumartists?.first
                        state.navigationTarget = .artist(Artist(stub: a?.artisthash ?? info.artisthash, name: a?.name ?? info.artist))
                    } label: {
                        Text(info.artist)
                            .font(.title3)
                            .foregroundStyle(Color.appAccent)
                    }
                    .buttonStyle(.plain)
                    Text(Self.subtitle(info, tracks: tracks))
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                }
                DetailPlayButtons(
                    play: { state.player.playAll(sortedTracks(tracks), source: .album(hash)) },
                    shuffle: { state.player.playAll(sortedTracks(tracks), shuffled: true, source: .album(hash)) }
                )
                .padding(.horizontal, -20)
                .disabled(tracks.isEmpty)
                if let d = detail {
                    VStack(alignment: .leading, spacing: 12) {
                        if let date = d.info.date {
                            WideInfoRow(label: "Released",
                                        value: Date(timeIntervalSince1970: TimeInterval(date)).formatted(date: .long, time: .omitted))
                        }
                        WideInfoRow(label: "Length",
                                    value: "\(d.tracks.count) \(d.tracks.count == 1 ? "Song" : "Songs"), \(DetailFooter.duration(d.info.duration ?? d.tracks.reduce(0) { $0 + $1.duration }))")
                        if let g = WideDetailInfo.genres(d.tracks) { WideInfoRow(label: "Genre", value: g) }
                        if let q = WideDetailInfo.quality(d.tracks) { WideInfoRow(label: "Quality", value: q) }
                        if let c = d.info.copyright, !c.trimmingCharacters(in: .whitespaces).isEmpty {
                            WideInfoRow(label: "Copyright", value: c)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        } songs: {
            if let d = detail {
                trackList(d)
                if !isOfflineCopy, let listening = d.listening {
                    StatsRow(listening: listening, color: d.info.color)
                        .padding(.top, 28)
                }
            } else if loading {
                ProgressView().tint(.secondary).frame(maxWidth: .infinity, minHeight: 200)
            } else {
                Text("Couldn't load this album")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .trackSwipeContainer()
    }

    private var header: some View {
        VStack(spacing: 16) {
            GeometryReader { geo in
                let minY = geo.frame(in: .scrollView).minY
                AlbumCover(album: info, size: coverSize)
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
                    .scaleEffect(minY > 0 ? 1 + minY / 600 : 1 + minY / 2400, anchor: .bottom)
                    .offset(y: minY > 0 ? -minY * 0.3 : -minY * 0.2)
                    .opacity(minY < 0 ? max(0.25, 1 + minY / 500) : 1)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: coverSize)
            .padding(.top, 16)

            VStack(spacing: 6) {
                Text(info.title)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .explicitBadge(tracks.contains { $0.isExplicit })
                Button {
                    let a = info.albumartists?.first
                    state.navigationTarget = .artist(Artist(stub: a?.artisthash ?? info.artisthash, name: a?.name ?? info.artist))
                } label: {
                    Text(info.artist)
                        .font(.title3)
                        .foregroundStyle(Color.appAccent)
                }
                .buttonStyle(.plain)
                // "GENRE · YEAR · DELUXE", the editions as tags after the year.
                HStack(spacing: 5) {
                    let subtitle = Self.subtitle(info, tracks: tracks)
                    let hasVersions = !AlbumVersions.shown(info).isEmpty
                    if !subtitle.isEmpty {
                        Text(subtitle)
                    }
                    if hasVersions {
                        if !subtitle.isEmpty { Text("·") }
                        AlbumVersionTags(album: info)
                    }
                }
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            }

            DetailPlayButtons(
                play: { state.player.playAll(sortedTracks(tracks), source: .album(hash)) },
                shuffle: { state.player.playAll(sortedTracks(tracks), shuffled: true, source: .album(hash)) }
            )
            // Shown from the start so the header doesn't jump; usable once the tracks are in.
            .disabled(tracks.isEmpty)
            .padding(.top, 4).padding(.bottom, 8)
        }
        .padding(.horizontal, 20)
    }

    // Laid out like the artist page's album rows. With `comparedTo`, each card's tag names what sets it
    // apart from that album; with `link`, the title opens it.
    private func albumRow(_ title: String, albums: [Album], comparedTo current: Album? = nil,
                          link: Artist? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if let link {
                    NavigationLink(value: link) { rowTitle(title, chevron: true) }
                        .buttonStyle(.plain)
                } else {
                    rowTitle(title, chevron: false)
                }
            }
            .padding(.horizontal, DetailLayout.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(albums) { a in
                        NavigationLink(value: a) {
                            AlbumCard(album: a, size: 140, comparedTo: current)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DetailLayout.inset)
            }
        }
    }

    private func rowTitle(_ title: String, chevron: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .lineLimit(1)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private var coverSize: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 320 : 270
    }

    // "GENRE · YEAR". The genre comes from the tracks, so before they load it is just the year.
    nonisolated static func subtitle(_ album: Album, tracks: [Track]) -> String {
        var parts: [String] = []
        if let g = tracks.lazy.compactMap({ $0.genres?.first?.name }).first, !g.isEmpty { parts.append(g) }
        if let dt = album.date { parts.append(Date(timeIntervalSince1970: TimeInterval(dt)).formatted(.dateTime.year())) }
        return parts.joined(separator: " · ")
    }

    // Track numbers as shown. The album endpoint fills missing tags with 1, so when numbers repeat
    // within a disc they are meaningless and the tracks are numbered by position instead.
    static func displayNumbers(_ ordered: [Track]) -> [Int] {
        var seen = Set<String>()
        let tagged = ordered.allSatisfy { t in
            guard let n = t.trackno else { return false }
            return seen.insert("\(t.disc ?? 1)-\(n)").inserted
        }
        var position: [Int: Int] = [:]
        return ordered.map { t in
            let disc = t.disc ?? 1
            position[disc, default: 0] += 1
            return tagged ? (t.trackno ?? position[disc]!) : position[disc]!
        }
    }

    private func sortedTracks(_ tracks: [Track]) -> [Track] {
        tracks.sorted { a, b in
            let da = a.disc ?? 1, db = b.disc ?? 1
            if da != db { return da < db }
            return (a.trackno ?? 0) < (b.trackno ?? 0)
        }
    }

    private func trackList(_ d: AlbumDetail) -> some View {
        let ordered = sortedTracks(d.tracks)
        let numbers = Self.displayNumbers(ordered)
        let discs = Set(ordered.map { $0.disc ?? 1 })
        let multiDisc = discs.count > 1
        return VStack(spacing: 0) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { i, t in
                let disc = t.disc ?? 1
                let isFirstOfDisc = i == 0 || (ordered[i - 1].disc ?? 1) != disc
                if multiDisc && isFirstOfDisc {
                    HStack(spacing: 8) {
                        Image(systemName: "opticaldisc")
                            .font(.system(size: 13))
                        Text("Disc \(disc)")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.top, i == 0 ? 8 : 24)
                    .padding(.bottom, 8)
                }
                TrackRow(track: t, num: numbers[i], active: state.isCurrentTrack(t), showArt: false) {
                    state.player.play(t, from: ordered, source: .album(hash))
                }
            }
        }
        .environment(\.trackListContext, .album(hash))
    }

    private func load() async {
        if let d = try? await API.shared.album(hash) {
            detail = d
            loading = false
            await loadSimilar(d.info)
        } else {
            let dl = DownloadManager.shared.downloadedTracks.filter { $0.albumhash == hash }
            if !dl.isEmpty {
                // The album this was opened with already holds what the downloaded tracks would give.
                detail = AlbumDetail(info: album, tracks: dl)
                isOfflineCopy = true
            }
        }
        loading = false
    }

    // Fetched after the album, as the web client does, so it never holds up the tracks. The server picks
    // at random, so this stays as first loaded while the screen is open.
    private func loadSimilar(_ album: Album) async {
        guard similar.isEmpty, let artist = album.albumartists?.first?.artisthash, !artist.isEmpty,
              let albums = try? await API.shared.similarAlbums(artisthash: artist) else { return }
        similar = albums.filter { $0.albumhash != album.albumhash }
    }

    private func loadBgImage(_ image: String) async {
        guard let url = API.shared.img(image) else { return }
        var req = URLRequest(url: url)
        if let tk = API.shared.token { req.setValue("Bearer \(tk)", forHTTPHeaderField: "Authorization") }
        guard let (data, _) = try? await Net.session.data(for: req),
              let img = UIImage(data: data) else { return }
        bgImage = img
    }
}
