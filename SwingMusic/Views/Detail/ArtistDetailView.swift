import SwiftUI

struct ArtistDetailView: View {
    // The artist as it was when opened, so the portrait and name show straight away, moving in with
    // the screen; the server's copy replaces it once loaded.
    let artist: Artist
    @Environment(AppState.self) var state
    @State private var detail: ArtistDetail?
    @State private var loading = true
    @State private var similar: [Artist] = []
    @State private var bgImage: UIImage?
    @State private var fullTracks: Task<[Track]?, Never>?
    // True when the screen shows the copy saved at download time instead of live server data.
    @State private var isOfflineCopy = false

    private var hash: String { artist.artisthash }
    private var info: Artist { detail?.artist ?? artist }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 24) {
                heroSection
                if let d = detail, let p = d.person {
                    // A composer or performer: works in place of songs, and the people they are tied to.
                    PersonWorksList(person: p, limit: 5)

                    ForEach(d.albumSections, id: \.self) { section in
                        albumsSection(section)
                    }

                    if let bio = p.bio, !bio.isEmpty {
                        ArtistAboutSection(artistName: p.name, preset: WikipediaSummary(
                            extract: bio, url: p.wikipediaUrl.flatMap { URL(string: $0) }, language: "en"))
                    }

                    if let listening = d.listening {
                        StatsRow(listening: listening, color: nil)
                    }

                    ForEach([("Interpreters", p.interpreters), ("Composers", p.composers), ("Performs with", p.performsWith)],
                            id: \.0) { title, people in
                        if let people, !people.isEmpty { PerformersRow(title: title, performers: people) }
                    }
                } else if let d = detail {
                    topSongsList(d)

                    ForEach(d.albumSections, id: \.self) { section in
                        albumsSection(section)
                    }

                    genresStrip(d)

                    if !similar.isEmpty {
                        similarArtistsSection
                    }

                    // Saved stats are frozen at download time, so they are only shown live.
                    if !isOfflineCopy, let listening = d.listening {
                        StatsRow(listening: listening, color: d.artist.color)
                    }

                    ArtistAboutSection(artistName: d.artist.name, hint: d.tracks.first?.title)
                } else if loading {
                    ProgressView().tint(.secondary).frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    Text("Couldn't load this artist")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
                Color.clear.frame(height: 110)
            }
        }
        .squeezeMiniPlayer(state)
        .detailBackground(bgImage)
        .detailScrollTitle(info.pageName, after: 380)
        .toolbar {
            if let d = detail {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    FavoriteButton(isFavorite: state.isArtistFavorite(d.artist)) {
                        let artist = d.artist
                        // The server keeps composers apart from artists.
                        let type = d.person?.isComposer == true ? "composer" : "artist"
                        Task { await state.setArtistFavorite(artist, !state.isArtistFavorite(artist), type: type) }
                    }
                    CollectionActionsMenu(
                        tracks: d.tracks,
                        group: DownloadManager.DownloadGroup(
                            id: DownloadManager.artistGroupID(hash), kind: .artist,
                            name: d.artist.name, image: d.artist.image, trackHashes: []),
                        queueTracks: { await allTracks(d) },
                        download: { await DownloadManager.shared.downloadArtist(hash) }
                    )
                }
            }
        }
        .environment(\.leavesAfterDownloadRemoval, isOfflineCopy)
        .task {
            // The background comes from the portrait already known, without waiting for the details.
            async let background: Void = loadBackgroundImage(path: artist.image)
            await load()
            await background
        }
    }

    private var heroSection: some View {
            VStack(spacing: 16) {
                GeometryReader { geo in
                    let minY = geo.frame(in: .scrollView).minY
                    Group {
                        if let p = detail?.person {
                            PersonAvatar(name: p.name, image: p.image, tint: p.tint, size: 170)
                        } else {
                            ArtistAvatar(artist: info, size: 170)
                        }
                    }
                        .shadow(color: (info.color.flatMap { Color(rgbString: $0) } ?? .black).opacity(0.55),
                                radius: 34, y: 12)
                        .scaleEffect(minY > 0 ? 1 + minY / 600 : 1 + minY / 2400, anchor: .bottom)
                        .offset(y: minY > 0 ? -minY * 0.3 : -minY * 0.2)
                        .opacity(minY < 0 ? max(0.25, 1 + minY / 500) : 1)
                        .frame(maxWidth: .infinity)
                }
                .frame(height: 170)
                .padding(.top, 20)

                if let kicker = detail?.person.map(Self.personKicker), !kicker.isEmpty {
                    Text(kicker.prefix(1).uppercased() + kicker.dropFirst())
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ClassicalTint.colors(detail?.person?.tint).label)
                        .padding(.bottom, -8)
                }

                Text(info.pageName)
                    .font(.largeTitle.bold())
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                // A space keeps the line's height until the counts arrive, so the header doesn't jump.
                let line = detail?.person.map(Self.personLine) ?? statsLine(info)
                // A composer has no line under the name.
                if detail?.person?.isComposer != true {
                    Text(line.isEmpty ? " " : line)
                        .multilineTextAlignment(.center)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                DetailPlayButtons(
                    play: {
                        guard let d = detail else { return }
                        Task { state.player.playAll(await allTracks(d), source: .artist(hash)) }
                    },
                    shuffle: {
                        guard let d = detail else { return }
                        Task {
                            let tracks = await allTracks(d)
                            // A composer's or performer's works are shuffled whole, not their movements.
                            if d.person != nil {
                                state.player.playAll(Track.shufflingWorks(tracks), source: .artist(hash))
                            } else {
                                state.player.playAll(tracks, shuffled: true, source: .artist(hash))
                            }
                        }
                    }
                )
                // Shown from the start so the header doesn't jump; usable once the artist is loaded.
                .disabled(detail == nil)
            }
    }

    private func topSongsList(_ d: ArtistDetail) -> some View {
        let total = d.artist.trackcount ?? d.tracks.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Top Songs")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                Spacer()
                if total > 5 {
                    NavigationLink {
                        ArtistTracksView(hash: hash, artistName: d.artist.name, loadTracks: fetchAllTracks)
                    } label: {
                        Text("See All").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, DetailLayout.inset)

            VStack(spacing: 0) {
                ForEach(Array(d.tracks.prefix(5).enumerated()), id: \.element.id) { i, t in
                    TrackRow(track: t, active: state.isCurrentTrack(t)) {
                        Task { state.player.play(t, from: await allTracks(d), source: .artist(hash)) }
                    }
                }
            }
            .environment(\.trackListContext, .artist(hash))
        }
    }

    private func sectionHeaderLabel(_ title: String, showsChevron: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, DetailLayout.inset)
        .contentShape(.rect)
    }

    @ViewBuilder
    private func genresStrip(_ d: ArtistDetail) -> some View {
        if let genres = d.artist.genres, !genres.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeaderLabel("Genres", showsChevron: false)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(genres, id: \.genrehash) { g in
                            Text(g.name)
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(DetailCardFill.color, in: .capsule)
                        }
                    }
                    .padding(.horizontal, DetailLayout.inset)
                }
            }
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h > 0 { return m > 0 ? "\(h) hr \(m) min" : "\(h) hr" }
        if m > 0 { return "\(m) min" }
        return "\(seconds) sec"
    }

    private func albumsSection(_ section: ArtistAlbumSection) -> some View {
        Group {
            if !section.albums.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    if section.albums.count > 3 {
                        NavigationLink(value: section) {
                            sectionHeaderLabel(section.title, showsChevron: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        sectionHeaderLabel(section.title, showsChevron: false)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(section.albums) { a in
                                NavigationLink(value: a) {
                                    AlbumCard(album: a, size: 140, onArtistPage: hash)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, DetailLayout.inset)
                    }
                }
            }
        }
    }

    // Over a composer's name, up to three of the words that describe them: "Pianist, Conductor and
    // Music educator", or just "Composer" without any. Over a performer's, what the server sent.
    nonisolated static func personKicker(_ p: ClassicalPerson) -> String {
        guard p.isComposer else { return (p.kicker ?? []).joined(separator: " · ") }
        let words = Array((p.chips ?? []).prefix(3))
        guard let last = words.last else { return "Composer" }
        return words.count == 1 ? last : words.dropLast().joined(separator: ", ") + " and " + last
    }

    // Under a performer's name, what they recorded.
    nonisolated static func personLine(_ p: ClassicalPerson) -> String {
        [p.workCount.map { "\($0) \($0 == 1 ? "work" : "works")" },
         p.albumCount.map { "\($0) \($0 == 1 ? "album" : "albums")" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func statsLine(_ a: Artist) -> String {
        var parts: [String] = []
        if let tc = a.trackcount { parts.append("\(tc) \(tc == 1 ? "Song" : "Songs")") }
        if let ac = a.albumcount { parts.append("\(ac) \(ac == 1 ? "Album" : "Albums")") }
        if let dur = a.duration, dur > 0 { parts.append(DetailFooter.duration(dur)) }
        return parts.joined(separator: " · ")
    }

    private func textColor(forRGB rgb: String?) -> Color {
        guard let rgb else { return .white }
        let nums = rgb
            .replacingOccurrences(of: "rgb(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .split(separator: ",")
            .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard nums.count == 3 else { return .white }
        let lum = (0.299 * nums[0] + 0.587 * nums[1] + 0.114 * nums[2]) / 255
        return lum > 0.62 ? .black : .white
    }

    private var similarArtistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeaderLabel("Similar Artists", showsChevron: false)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(similar) { a in
                        NavigationLink(value: a) {
                            ArtistCard(artist: a, size: 110)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DetailLayout.inset)
            }
        }
    }

    private func statBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.8))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
    }

    // Shared by playback and See All so the full list is downloaded once;
    // a failed fetch is retried on next use.
    // Offline, a downloaded artist's saved list stands in, limited to tracks that finished downloading.
    private func makeFullTracksTask() -> Task<[Track]?, Never> {
        let hash = hash
        return Task {
            if let tracks = try? await API.shared.artistTracks(hash) { return tracks }
            let saved = ArtistOfflineStore.shared.tracks(for: hash).filter { DownloadManager.shared.isDownloaded($0) }
            return saved.isEmpty ? nil : saved
        }
    }

    private func fetchAllTracks() async -> [Track]? {
        let task = fullTracks ?? makeFullTracksTask()
        fullTracks = task
        guard let tracks = await task.value, !tracks.isEmpty else {
            fullTracks = nil
            return nil
        }
        return tracks
    }

    // d.tracks only holds the top n=5; fall back to it if the full fetch fails.
    private func allTracks(_ d: ArtistDetail) async -> [Track] {
        await fetchAllTracks() ?? d.tracks
    }

    private func load() async {
        if let online = try? await API.shared.artist(hash) {
            detail = online
        } else {
            detail = ArtistOfflineStore.shared.detail(for: hash)
            isOfflineCopy = detail != nil
        }
        if fullTracks == nil {
            fullTracks = makeFullTracksTask()
        }
        loading = false
        if detail?.person == nil { similar = (try? await API.shared.similarArtists(hash)) ?? [] }
    }

    private func loadBackgroundImage(path: String) async {
        guard let url = API.shared.artistImg(path, size: "") else { return }
        var req = URLRequest(url: url)
        if let tk = API.shared.token {
            req.setValue("Bearer \(tk)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, response) = try? await Net.session.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let img = UIImage(data: data) else {
            bgImage = ImageDiskCache.image(for: url)
            return
        }
        bgImage = img
    }
}

struct ArtistTracksView: View {
    let hash: String
    let artistName: String
    let loadTracks: () async -> [Track]?
    @Environment(AppState.self) var state
    @State private var tracks: [Track] = []
    @State private var loading = true

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            if loading && tracks.isEmpty {
                ProgressView().tint(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 400)
            } else if tracks.isEmpty {
                Text("Couldn't load songs")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 400)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                        TrackRow(track: t, active: state.isCurrentTrack(t)) {
                            state.player.play(t, from: tracks, source: .artist(hash))
                        }
                    }
                }
                .environment(\.trackListContext, .artist(hash))
                .padding(.bottom, 100)
            }
        }
        .squeezeMiniPlayer(state)
        .background { AmbientBackground() }
        .navigationTitle(artistName)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard tracks.isEmpty else { return }
            tracks = await loadTracks() ?? []
            loading = false
        }
    }
}

struct ArtistAlbumsGridView: View {
    let title: String
    let albums: [Album]
    var artisthash: String? = nil
    @Environment(AppState.self) var state
    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: cols, spacing: 18) {
                ForEach(albums) { a in
                    NavigationLink(value: a) { AlbumCard(album: a, size: 150, onArtistPage: artisthash) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 100)
        }
        .squeezeMiniPlayer(state)
        .background { AmbientBackground() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// A work's tile: its catalogue number, or initials, centred on a colour of its own.
struct WorkTile: View {
    let mark: String?
    // What the tile's colour is picked by, so a list of works is a mix of colours: the work's hash.
    let seed: String
    // The composer's colour, where the server sent one.
    var tint: Int? = nil
    var size: CGFloat = 52

    // The same colour for the same work on every launch, which Swift's own hashing would not give.
    nonisolated static func tint(_ seed: String) -> Int {
        Int(seed.utf8.reduce(UInt32(5381)) { $0 &* 33 &+ UInt32($1) } % 6)
    }

    var body: some View {
        let colors = ClassicalTint.colors(tint ?? Self.tint(seed))
        Text(mark ?? "")
            .font(.system(size: size * 12 / 52, design: .serif))
            .foregroundStyle(colors.label)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .multilineTextAlignment(.center)
            .padding(6)
            .frame(width: size, height: size)
            .background(colors.fill, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.07)) }
            .accessibilityHidden(true)
    }
}

// A composer's or performer's works under their filter chips: a composer's narrow by category, a
// performer's by composer. With a limit, the first few, as on the person's own page.
struct PersonWorksList: View {
    let person: ClassicalPerson
    var limit: Int? = nil
    @State private var filter: ClassicalPerson.Filter?
    // What the works endpoint sent for the current filter; until then, the works that came with the page.
    @State private var fetched: [WorkRow]?

    private var works: [WorkRow] {
        let all = fetched ?? person.works ?? []
        return limit.map { Array(all.prefix($0)) } ?? all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // On the person's own page the chips share their line with the way to the full list.
            let seeAll = limit.map { (person.worksTotal ?? 0) > $0 } ?? false
            let filters = person.filters ?? []
            if !filters.isEmpty || seeAll {
                // "See All" sits at the far right when the chips leave room, and at the end of the
                // scrolling chips when they don't.
                let items = HStack(spacing: 8) {
                    if !filters.isEmpty { chip("All", selected: filter == nil) { filter = nil } }
                    ForEach(filters, id: \.slug) { f in
                        chip(f.name, selected: filter == f) { filter = f }
                    }
                    if seeAll {
                        Spacer(minLength: 4)
                        NavigationLink(value: PersonWorksRoute(person: person)) {
                            Text("See All").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                                .fixedSize()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, DetailLayout.inset)
                ViewThatFits(in: .horizontal) {
                    items
                    ScrollView(.horizontal, showsIndicators: false) { items }
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(works) { w in
                    Divider().padding(.leading, DetailLayout.inset)
                    row(w)
                }
            }
        }
        .task(id: filter) {
            // The person's page already holds its first works; anything else is asked for.
            if filter == nil, limit != nil { fetched = nil; return }
            let query = filter.map { (key: person.filterKey ?? "category", slug: $0.slug) }
            if let rows = try? await API.shared.personWorks(person.artisthash, filter: query) { fetched = rows }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : .primary)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? AnyShapeStyle(Color.appAccent) : AnyShapeStyle(DetailCardFill.color), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func row(_ w: WorkRow) -> some View {
        NavigationLink(value: WorkRoute(workhash: w.workhash, albumhash: w.albumhash)) {
            HStack(spacing: 12) {
                WorkTile(mark: w.mark, seed: w.workhash)
                VStack(alignment: .leading, spacing: 2) {
                    if let composer = w.composer { ComposerLine(name: composer) }
                    AlbumDetailView.title(w.name, alias: w.nickname ?? w.subtitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    let detail = Self.detail(w)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DetailLayout.inset).padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // "Op. 67 · Symphony · 1804 · 3 recordings" on a composer's page; "Op. 124 · London Symphony
    // Orchestra" on a performer's.
    nonisolated static func detail(_ w: WorkRow) -> String {
        [w.meta, w.yearComposed.map { String($0) },
         w.recordingCount.map { "\($0) \($0 == 1 ? "recording" : "recordings")" },
         w.with.map { $0.joined(separator: ", ") }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// Every work of a composer or performer.
struct PersonWorksView: View {
    let person: ClassicalPerson
    @Environment(AppState.self) var state

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            PersonWorksList(person: person)
            .padding(.top, 8).padding(.bottom, 100)
        }
        .squeezeMiniPlayer(state)
        .background { AmbientBackground() }
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
