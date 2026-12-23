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
    private var works: [ClassicalWork] { detail?.works ?? [] }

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
                    if works.isEmpty { trackList(d) } else { workList(works, tracks: sortedTracks(d.tracks)) }
                    DetailFooter(
                        date: d.info.date.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(date: .long, time: .omitted) },
                        songCount: d.tracks.count,
                        totalSeconds: d.info.duration ?? d.tracks.reduce(0) { $0 + $1.duration },
                        copyright: d.copyright ?? d.info.copyright
                    )
                    if let performers = d.performers, !performers.isEmpty {
                        PerformersRow(performers: performers)
                            .padding(.top, 28)
                    }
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
                yearLine
                // The editions and the explicit mark, which a classical album doesn't show.
                let hasVersions = !AlbumVersions.shown(info).isEmpty
                let explicit = tracks.contains { $0.isExplicit }
                if works.isEmpty && (hasVersions || explicit) {
                    HStack(spacing: 6) {
                        if hasVersions { AlbumVersionTags(album: info) }
                        if explicit { ExplicitBadge() }
                    }
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 20)

            DetailPlayButtons(
                play: { state.player.playAll(sortedTracks(tracks), source: .album(hash)) },
                shuffle: { state.player.playAll(sortedTracks(tracks), shuffled: true, source: .album(hash)) }
            )
            // Shown from the start so the header doesn't jump; usable once the tracks are in.
            .disabled(tracks.isEmpty)
            .padding(.top, 4).padding(.bottom, 8)
        }
    }

    // Laid out like the artist page's album rows. With `comparedTo`, each card's tag names what sets it
    // apart from that album; with `link`, the title opens it.
    private func albumRow(_ title: String, albums: [Album], comparedTo current: Album? = nil,
                          link: Artist? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if let link {
                    NavigationLink(value: link) { DetailRowTitle(title: title, chevron: true) }
                        .buttonStyle(.plain)
                } else {
                    DetailRowTitle(title: title)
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

    private var coverSize: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 320 : 250
    }

    // "2017 · Yondani Butt, London Symphony Orchestra": the year, then the album artists, each opening
    // its own screen.
    private var yearLine: some View {
        let artists = info.albumartists ?? []
        var line = AttributedString(Self.year(info).map { artists.isEmpty ? $0 : "\($0) · " } ?? "")
        for (i, a) in artists.enumerated() {
            var name = AttributedString(i < artists.count - 1 ? "\(a.name), " : a.name)
            name.link = URL(string: "artist:\(i)")
            line += name
        }
        return Text(line)
            .font(.title3)
            .foregroundStyle(.secondary)
            .tint(Color.appAccent)
            .multilineTextAlignment(.center)
            .environment(\.openURL, OpenURLAction { url in
                if let i = Int(url.absoluteString.dropFirst("artist:".count)), artists.indices.contains(i) {
                    state.navigationTarget = .artist(Artist(stub: artists[i].artisthash, name: artists[i].name))
                }
                return .handled
            })
    }

    nonisolated static func year(_ album: Album) -> String? {
        album.date.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.dateTime.year()) }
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

    // A classical album's tracks under the works they belong to. A work that is a single track is one
    // row; any other is a header with its movements below.
    private func workList(_ works: [ClassicalWork], tracks ordered: [Track]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(works.enumerated()), id: \.offset) { _, w in
                Divider().padding(.leading, DetailLayout.inset)
                if w.movements.count == 1, let t = w.movements.first {
                    TrackRow(track: t, active: state.isCurrentTrack(t), showArt: false,
                             work: .init(title: Self.title(w.name, alias: w.nickname ?? w.subtitle), detail: Self.rowDetail(w), isWork: true,
                                         route: w.workhash.map { WorkRoute(workhash: $0, albumhash: hash) })) {
                        state.player.play(t, from: ordered, source: .album(hash))
                    }
                } else {
                    workHeader(w)
                    ForEach(w.movements) { t in
                        TrackRow(track: t, active: state.isCurrentTrack(t), showArt: false,
                                 work: .init(title: Text(t.movementTitle ?? t.title))) {
                            state.player.play(t, from: ordered, source: .album(hash))
                        }
                    }
                }
            }
        }
        .environment(\.trackListContext, .album(hash))
    }

    private func workHeader(_ w: ClassicalWork) -> some View {
        HStack(spacing: 12) {
            // Opens the work's own screen, on this album's recording.
            NavigationLink(value: WorkRoute(workhash: w.workhash ?? "", albumhash: hash)) {
                VStack(alignment: .leading, spacing: 3) {
                    Self.title(w.name, alias: w.nickname ?? w.subtitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if let detail = Self.headerDetail(w) {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(w.workhash == nil)
            Spacer(minLength: 8)
            // The work alone, as the web client plays it.
            Button { state.player.playAll(w.movements, source: .album(hash)) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appAccent)
                    .frame(width: 34, height: 34)
                    .background(Color.appAccent.opacity(0.14), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play work")
        }
        .padding(.horizontal, DetailLayout.inset)
        .padding(.top, 12).padding(.bottom, 2)
    }

    // The work's name, then its nickname in quotes, or its subtitle when it has no nickname.
    // Genre and year under the artist on wide screens.
    nonisolated static func subtitle(_ album: Album, tracks: [Track]) -> String {
        var parts: [String] = []
        if let g = tracks.lazy.compactMap({ $0.genres?.first?.name }).first, !g.isEmpty { parts.append(g) }
        if let dt = album.date { parts.append(Date(timeIntervalSince1970: TimeInterval(dt)).formatted(.dateTime.year())) }
        return parts.joined(separator: " · ")
    }

    static func title(_ name: String, alias: String?) -> Text {
        guard let alias, !alias.isEmpty else { return Text(name) }
        return Text("\(name) \(Text("“\(alias)”").italic().fontDesign(.serif).fontWeight(.regular).foregroundStyle(.secondary))")
    }

    // Under a single-track work, in the web client's order: "Minuet · Luigi Boccherini · Op. 13 No. 5 · arr. T. Frost".
    nonisolated static func rowDetail(_ w: ClassicalWork) -> String? {
        let parts = ([w.excerpt, w.composer].compactMap { $0 } + catalogue(w) + [w.arrangement].compactMap { $0 }).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // Under a work with movements: "Ludwig van Beethoven · Op. 55".
    nonisolated static func headerDetail(_ w: ClassicalWork) -> String? {
        let parts = ([w.composer].compactMap { $0 } + catalogue(w)).filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private nonisolated static func catalogue(_ w: ClassicalWork) -> [String] {
        (w.catalogueIds ?? []).map(\.name)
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
        if let img = await Self.artwork(image) { bgImage = img }
    }

    static func artwork(_ image: String) async -> UIImage? {
        guard let url = API.shared.img(image) else { return nil }
        return await ImageDiskCache.fetch([url], token: API.shared.token).flatMap { UIImage(data: $0) }
    }
}

// A section's heading on an album or work screen.
struct DetailRowTitle: View {
    let title: String
    var chevron = false

    var body: some View {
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
}

// A row of people as cards: performers of an album or work, a composer's interpreters, and so on.
struct PerformersRow: View {
    var title = "Performers"
    let performers: [Performer]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailRowTitle(title: title)
                .padding(.horizontal, DetailLayout.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(Self.cards(performers).enumerated()), id: \.offset) { _, p in
                        NavigationLink(value: Artist(stub: p.artisthash, name: p.name)) {
                            HStack(spacing: 12) {
                                PersonAvatar(name: p.name, image: Artist.imageFile(for: p.artisthash))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(p.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    let detail = Self.detail(p)
                                    if !detail.isEmpty {
                                        Text(detail)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .frame(width: 250)
                            .background(DetailCardFill.color, in: .rect(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DetailLayout.inset)
            }
        }
    }

    // One card per role a person has, each naming that role alone; "performer" says nothing and is left out.
    nonisolated static func cards(_ people: [Performer]) -> [Performer] {
        people.flatMap { p -> [Performer] in
            let roles = (p.roles ?? "").split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.lowercased() != "performer" }
            var bare = p
            bare.roles = nil
            return roles.isEmpty ? [bare] : roles.map { role in
                var card = p
                card.roles = role.prefix(1).uppercased() + role.dropFirst()
                return card
            }
        }
    }

    // "Conductor · 17 works", from whichever of the three the server sent.
    nonisolated static func detail(_ p: Performer) -> String {
        [p.roles, p.works.map { "\($0) \($0 == 1 ? "work" : "works")" },
         p.albums.map { "\($0) \($0 == 1 ? "album" : "albums")" }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// shortcut: lives in this file because the Xcode project file is local-only here and a new file would
// not reach it; move to WorkDetailView.swift when the project is next regenerated.
// A work on one recording of it: its movements, what is known about it, and where else it is recorded.
struct WorkDetailView: View {
    let route: WorkRoute
    @Environment(AppState.self) var state
    @State private var work: WorkDetail?
    @State private var loading = true
    @State private var favorite = false
    @State private var bgImage: UIImage?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                if let w = work {
                    header(w)
                    if let rec = w.recording { movements(rec, of: w) }
                    about(w)
                    if let instruments = w.instruments, !instruments.isEmpty { instrumentChips(instruments) }
                    if let rec = w.recording { recordingCard(rec) }
                    if let others = w.otherRecordings, !others.isEmpty { otherRecordings(others) }
                    if let performers = w.recording?.performers, !performers.isEmpty {
                        PerformersRow(performers: performers).padding(.top, 28)
                    }
                } else if loading {
                    ProgressView().tint(.secondary).frame(maxWidth: .infinity, minHeight: 400)
                } else {
                    Text("Couldn't load this work")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 400)
                }
                Color.clear.frame(height: 100)
            }
        }
        .squeezeMiniPlayer(state)
        .detailBackground(bgImage)
        .detailScrollTitle(work?.name ?? "", after: 330)
        .toolbar {
            if let w = work {
                ToolbarItem(placement: .topBarTrailing) {
                    FavoriteButton(isFavorite: favorite) { Task { await setFavorite(w, !favorite) } }
                }
            }
        }
        .task {
            guard work == nil else { return }
            work = try? await API.shared.work(route)
            favorite = work?.isFavorite ?? false
            loading = false
            if let image = work?.recording?.album.image { bgImage = await AlbumDetailView.artwork(image) }
        }
    }

    // The favorite covers the work on every recording; the album is the one it opens on later.
    private func setFavorite(_ w: WorkDetail, _ fav: Bool) async {
        favorite = fav
        do {
            try await API.shared.toggleFavorite(hash: w.workhash, type: "work", add: fav,
                                                albumhash: w.recording?.albumhash ?? route.albumhash)
        } catch {
            favorite = !fav
        }
    }

    private func album(_ rec: WorkDetail.Recording) -> Album {
        Album(stub: rec.albumhash, title: rec.album.title, image: rec.album.image ?? "", date: nil,
              albumartists: rec.movements.first?.albumartists)
    }

    private func header(_ w: WorkDetail) -> some View {
        let tracks = w.recording?.movements ?? []
        let source = AudioPlayer.PlaySource.work(w.workhash)
        return VStack(spacing: 16) {
            if let rec = w.recording {
                AlbumCover(album: album(rec), size: UIDevice.current.userInterfaceIdiom == .pad ? 320 : 250)
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
                    .padding(.top, 16)
            }
            VStack(spacing: 6) {
                if let composer = w.composer {
                    NavigationLink(value: Artist(stub: w.composerHash ?? "", name: composer)) {
                        Text(composer)
                            .font(.system(size: 12, weight: .semibold))
                            .tracking(0.8)
                            .textCase(.uppercase)
                            .foregroundStyle(Color.appAccent)
                    }
                    .buttonStyle(.plain)
                    .disabled(w.composerHash == nil)
                }
                AlbumDetailView.title(w.name, alias: w.nickname ?? w.subtitle)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                Text(Self.meta(w))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            DetailPlayButtons(
                play: { state.player.playAll(tracks, source: source, name: w.name) },
                shuffle: { tracks.forEach { AudioPlayer.shared.addLast($0) } },
                second: ("Queue", "plus")
            )
            .disabled(tracks.isEmpty)
            .padding(.top, 4).padding(.bottom, 8)
        }
    }

    // "Op. 21 · 1799 · 4 movements · 27 min"; a work in one movement doesn't count them.
    nonisolated static func meta(_ w: WorkDetail) -> String {
        let tracks = w.recording?.movements ?? []
        let seconds = w.duration ?? tracks.reduce(0) { $0 + $1.duration }
        var parts = (w.catalogueIds ?? []).map(\.name)
        if let year = w.yearComposed { parts.append(String(year)) }
        if tracks.count > 1 { parts.append("\(tracks.count) movements") }
        if seconds > 0 { parts.append("\(Int((Double(seconds) / 60).rounded())) min") }
        return parts.joined(separator: " · ")
    }

    private func movements(_ rec: WorkDetail.Recording, of w: WorkDetail) -> some View {
        VStack(spacing: 0) {
            ForEach(rec.movements) { t in
                Divider().padding(.leading, DetailLayout.inset)
                TrackRow(track: t, active: state.isCurrentTrack(t), showArt: false,
                         work: .init(title: Text(t.movementName ?? t.movementTitle ?? t.title), numeral: t.movementNumber)) {
                    state.player.play(t, from: rec.movements, source: .work(w.workhash), name: w.name)
                }
            }
        }
        .padding(.top, 14)
    }

    // What the server knows of the work, each line only when it does.
    nonisolated static func facts(_ w: WorkDetail) -> [(String, String)] {
        let catalogue = (w.catalogueIds ?? []).map(\.name).joined(separator: ", ")
        return [
            ("Key", w.key), ("Catalogue", catalogue), ("Composed", w.yearComposed.map { String($0) }),
            ("Published", w.yearPublished.map { String($0) }), ("Dedication", w.dedication),
            ("Instrumentation", w.instrumentation),
        ].compactMap { k, v in v.flatMap { $0.isEmpty ? nil : (k, $0) } }
    }

    @ViewBuilder
    private func about(_ w: WorkDetail) -> some View {
        let facts = Self.facts(w)
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                DetailRowTitle(title: "About this work").padding(.bottom, 8)
                ForEach(facts, id: \.0) { key, value in
                    Divider()
                    HStack(alignment: .top, spacing: 16) {
                        Text(key).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(value).foregroundStyle(.primary).multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 15))
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, DetailLayout.inset)
            .padding(.top, 28)
        }
    }

    private func instrumentChips(_ instruments: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailRowTitle(title: "Instruments")
            ChipFlow {
                ForEach(instruments, id: \.self) { name in
                    Text(name)
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 13).padding(.vertical, 7)
                        .background(DetailCardFill.color, in: .capsule)
                }
            }
        }
        .padding(.horizontal, DetailLayout.inset)
        .padding(.top, 28)
    }

    // The album this recording is on: "2017 · London Symphony Orchestra", its first artist only.
    private func recordingCard(_ rec: WorkDetail.Recording) -> some View {
        let album = album(rec)
        let line = [rec.album.year.map { String($0) }, album.albumartists?.first?.name].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 12) {
            DetailRowTitle(title: "Recording")
            NavigationLink(value: album) {
                HStack(spacing: 14) {
                    AlbumCover(album: album, size: 72)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rec.album.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !line.isEmpty {
                            Text(line.joined(separator: " · "))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .background(DetailCardFill.color, in: .rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, DetailLayout.inset)
        .padding(.top, 28)
    }

    private func otherRecordings(_ others: [WorkDetail.OtherRecording]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DetailRowTitle(title: "Other recordings")
                .padding(.horizontal, DetailLayout.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(others, id: \.albumhash) { o in
                        // The same work, on that album's recording.
                        NavigationLink(value: WorkRoute(workhash: o.workhash, albumhash: o.albumhash)) {
                            VStack(alignment: .leading, spacing: 6) {
                                AlbumCover(album: Album(stub: o.albumhash, title: o.album, image: o.image ?? "",
                                                        date: nil, albumartists: nil), size: 150)
                                CardCaption(title: o.album, subtitle: o.byline, titleLines: 2)
                            }
                            .frame(width: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DetailLayout.inset)
            }
        }
        .padding(.top, 28)
    }
}

// Chips in rows, wrapping to the next row when one is full.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let last = place(subviews, in: width).last
        return CGSize(width: proposal.width ?? 0, height: last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, in: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.x, y: bounds.minY + frame.y), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> [(x: CGFloat, y: CGFloat, height: CGFloat)] {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            defer { x += size.width + spacing; rowHeight = max(rowHeight, size.height) }
            return (x, y, size.height)
        }
    }
}
