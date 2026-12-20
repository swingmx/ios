import SwiftUI

private struct GenreInfo: Identifiable {
    let id: String
    let name: String
    let icon: String
    let color: Color
    let artists: [String]

    init(_ name: String, _ icon: String, _ color: Color, _ artists: [String] = []) {
        self.id = name
        self.name = name
        self.icon = icon
        self.color = color
        self.artists = artists
    }
}

private let localGenres: [GenreInfo] = [
    GenreInfo("Pop", "star.fill", .pink, ["Taylor Swift", "Dua Lipa", "The Weeknd"]),
    GenreInfo("Rock", "guitars.fill", .red, ["Queen", "Nirvana", "AC/DC"]),
    GenreInfo("Hip-Hop", "mic.fill", .orange, ["Kendrick Lamar", "Drake", "Eminem"]),
    GenreInfo("R&B", "heart.fill", .purple, ["Frank Ocean", "SZA", "The Weeknd"]),
    GenreInfo("Electronic", "waveform", .cyan, ["Daft Punk", "Deadmau5", "Calvin Harris"]),
    GenreInfo("Jazz", "music.quarternote.3", .yellow, ["Miles Davis", "John Coltrane"]),
    GenreInfo("Classical", "pianokeys", .brown, ["Mozart", "Beethoven", "Bach"]),
    GenreInfo("Country", "leaf.fill", .green, ["Johnny Cash", "Dolly Parton"]),
    GenreInfo("Metal", "bolt.fill", .gray, ["Metallica", "Slipknot", "Iron Maiden"]),
    GenreInfo("Indie", "sparkles", .teal, ["Arctic Monkeys", "Tame Impala", "Radiohead"]),
    GenreInfo("Latin", "sun.max.fill", .orange, ["Bad Bunny", "J Balvin", "Shakira"]),
    GenreInfo("Reggae", "tropicalstorm", .green, ["Bob Marley"]),
    GenreInfo("Blues", "drop.fill", .blue, ["B.B. King", "Muddy Waters"]),
    GenreInfo("Soul", "flame.fill", .indigo, ["Marvin Gaye", "Aretha Franklin"]),
    GenreInfo("Folk", "tree.fill", .mint, ["Bob Dylan", "Bon Iver"]),
    GenreInfo("Punk", "exclamationmark.triangle.fill", .red, ["Green Day", "Ramones"]),
    GenreInfo("Ambient", "cloud.fill", .cyan, ["Brian Eno"]),
    GenreInfo("Funk", "speaker.wave.3.fill", .purple, ["James Brown", "Parliament"]),
]

struct SearchView: View {
    @Environment(AppState.self) var state
    @State private var query = ""
    @State private var scope: SearchScope = .all
    @State private var result: SearchResult?
    @State private var searching = false
    @State private var task: Task<Void, Never>?
    @State private var recents: [RecentSearchItem] = SearchHistory.load()
    // The longer lists the Songs and Works scopes ask for, for the current query.
    @State private var songs: [Track]?
    @State private var works: [WorkTileRow]?

    enum SearchScope: String, CaseIterable, Identifiable {
        case all = "All", songs = "Songs", works = "Works", albums = "Albums", artists = "Artists"
        var id: String { rawValue }
    }

    var body: some View {
        @Bindable var state = state
        NavigationStack(path: $state.searchPath) {
            content
                .navigationTitle("Search")
                .searchable(text: $query, prompt: "Songs, Albums, Artists")
                .searchScopes($scope, activation: .onSearchPresentation) {
                    ForEach(SearchScope.allCases) { Text($0.rawValue).tag($0) }
                }
                .onSubmit(of: .search) { runSearch(query, delay: 0) }
                .onChange(of: query) { _, v in runSearch(v, delay: 300_000_000) }
                .onChange(of: scope) { loadScope() }
                .appDestinations(zoom: nil)
                #if DEBUG
                .task {
                    if let q = UserDefaults.standard.string(forKey: "captureSearch") { query = q }
                }
                #endif
        }
    }

    @ViewBuilder
    private var content: some View {
        if query.isEmpty {
            recentsList
        } else if let r = result {
            if isEmpty(r) {
                ContentUnavailableView.search(text: query)
            } else {
                resultsList(r)
            }
        } else if searching {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var recentsList: some View {
        if recents.isEmpty {
            ContentUnavailableView(
                "Search Your Library",
                systemImage: "magnifyingglass",
                description: Text("Find songs, albums and artists.")
            )
        } else {
            List {
                Section {
                    ForEach(recents) { item in recentRow(item).searchInsets() }
                        .onDelete { offsets in
                            recents.remove(atOffsets: offsets)
                            SearchHistory.save(recents)
                        }
                } header: {
                    HStack {
                        Text("Recent Searches")
                        Spacer()
                        Button("Clear") { SearchHistory.clear(); recents = [] }
                            .textCase(nil)
                    }
                    .searchInsets()
                }
            }
            .listStyle(.plain)
            .squeezeMiniPlayer(state)
        }
    }

    @ViewBuilder
    private func recentRow(_ item: RecentSearchItem) -> some View {
        switch item.kind {
        case .track:
            Button {
                if let t = item.track { state.player.play(t, from: [t], source: .search(item.title)) }
            } label: {
                row(image: API.shared.img(item.image, size: "small"), round: false,
                    title: item.title, subtitle: "Song · " + item.subtitle)
            }
            .tint(.primary)
        case .album:
            NavigationLink(value: Album(stub: item.hash, title: item.title, image: item.image, date: nil, albumartists: nil)) {
                row(image: API.shared.img(item.image, size: "small"), round: false,
                    title: item.title, subtitle: "Album · " + item.subtitle)
            }
        case .artist:
            NavigationLink(value: Artist(stub: item.hash, name: item.title, image: item.image)) {
                row(image: API.shared.artistImg(item.image, size: "small"), round: true,
                    title: item.title, subtitle: "Artist")
            }
        }
    }

    private func isEmpty(_ r: SearchResult) -> Bool {
        (r.tracks ?? []).isEmpty && (r.albums ?? []).isEmpty && (r.artists ?? []).isEmpty && (r.works ?? []).isEmpty
            && r.top_result == nil
    }

    private func resultsList(_ r: SearchResult) -> some View {
        let tracks = scope == .songs ? songs ?? r.tracks ?? [] : r.tracks ?? []
        let workRows = scope == .works ? works ?? r.works ?? [] : r.works ?? []
        let albums = r.albums ?? []
        let artists = r.artists ?? []
        let limit = scope == .all ? 5 : .max
        return List {
            if scope == .all, let top = r.top_result, !top.displayName.isEmpty {
                Section { topResultRow(top, tracks: tracks).searchInsets() } header: { Text("Top Result").searchInsets() }
            }
            if scope == .all || scope == .works, !workRows.isEmpty {
                Section { ForEach(workRows) { workRow($0).searchInsets() } } header: { Text("Works").searchInsets() }
            }
            if scope == .all || scope == .songs, !tracks.isEmpty {
                Section { ForEach(tracks.prefix(limit)) { trackRow($0, in: tracks) } } header: { Text("Songs").searchInsets() }
            }
            if scope == .all || scope == .albums, !albums.isEmpty {
                Section {
                    ForEach(albums.prefix(limit)) { a in
                        Button {
                            record(RecentSearchItem(kind: .album, hash: a.albumhash, title: a.title, subtitle: a.artist, image: a.image, track: nil))
                            state.searchPath.append(a)
                        } label: {
                            HStack {
                                row(image: API.shared.img(a.image, size: "small"), round: false,
                                    title: a.title, subtitle: "Album · " + a.artist)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                        .searchInsets()
                    }
                } header: { Text("Albums").searchInsets() }
            }
            if scope == .all || scope == .artists, !artists.isEmpty {
                Section {
                    ForEach(artists.prefix(limit)) { a in
                        Button {
                            record(RecentSearchItem(kind: .artist, hash: a.artisthash, title: a.name, subtitle: "Artist", image: a.image, track: nil))
                            state.searchPath.append(a)
                        } label: {
                            HStack {
                                row(image: API.shared.artistImg(a.image, size: "small"), round: true,
                                    title: a.name, subtitle: "Artist")
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                        .searchInsets()
                    }
                } header: { Text("Artists").searchInsets() }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .squeezeMiniPlayer(state)
    }

    private func trackRow(_ t: Track, in tracks: [Track]) -> some View {
        HStack(spacing: 0) {
            Button {
                record(RecentSearchItem(kind: .track, hash: t.trackhash, title: t.title, subtitle: t.artist, image: t.image, track: t))
                state.player.play(t, from: tracks, source: .search(query))
            } label: {
                // a classical track reads as a movement: its movement title, then its work
                row(image: API.shared.img(t.image, size: "small"), round: false,
                    title: t.classical?.title ?? t.title, subtitle: t.classical?.sub ?? t.artist,
                    playing: state.isCurrentTrack(t), explicit: t.isExplicit)
            }
            .buttonStyle(.plain)
            Menu {
                TrackMenuItems(track: t)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .menuOrder(.fixed)
        }
        .contextMenu { TrackMenuItems(track: t) }
        .tint(.primary)
        .swipeActions(edge: .trailing) {
            Button { state.player.addNext(t) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }
                .tint(.indigo)
            Button { state.player.addLast(t) } label: { Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") }
                .tint(.orange)
        }
        .searchInsets()
    }

    // A work on its recording: opens the work.
    private func workRow(_ w: WorkTileRow) -> some View {
        NavigationLink(value: WorkRoute(workhash: w.workhash, albumhash: w.albumhash)) {
            classicalRow(
                WorkTile(mark: w.mark, seed: w.workhash, tint: w.tint, size: 48), kicker: nil,
                title: AlbumDetailView.title(w.name, alias: w.nickname ?? w.subtitle),
                lines: [[w.catalogue, w.composer].compactMap { $0 }.joined(separator: " · ")]
            )
        }
    }

    // A tile or portrait, then a composer line, the title, and lines of detail.
    // `wrap` lets the second line of text (the title under a composer, else the detail) run to two lines.
    private func classicalRow(_ leading: some View, kicker: String?, title: Text, lines: [String], wrap: Bool = false) -> some View {
        let hasKicker = !(kicker ?? "").isEmpty
        return HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                if let kicker, hasKicker { ComposerLine(name: kicker) }
                title.font(.body).foregroundStyle(.primary).lineLimit(wrap && hasKicker ? 2 : 1)
                ForEach(lines.filter { !$0.isEmpty }, id: \.self) {
                    Text($0).font(.subheadline).foregroundStyle(.secondary).lineLimit(wrap && !hasKicker ? 2 : 1)
                }
                .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    // What the person has in the library: "26 works · 62 tracks · 6 albums".
    nonisolated static func personLine(_ top: TopResult) -> String {
        func count(_ n: Int?, _ one: String) -> String? { n.map { "\($0) \($0 == 1 ? one : one + "s")" } }
        return [count(top.work_count, "work"), count(top.track_count, "track"), count(top.album_count, "album")]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private func topResultRow(_ top: TopResult, tracks: [Track]) -> some View {
        switch top.type {
        case "composer", "performer":
            NavigationLink(value: Artist(stub: top.artisthash ?? "", name: top.displayName, image: top.image ?? "")) {
                classicalRow(PersonAvatar(name: top.displayName, image: top.image, tint: top.tint, size: 64), kicker: nil,
                             title: Text(top.displayName), lines: [Self.personLine(top)], wrap: true)
            }
        case "work":
            NavigationLink(value: WorkRoute(workhash: top.workhash ?? "", albumhash: top.albumhash)) {
                classicalRow(
                    WorkTile(mark: top.mark, seed: top.workhash ?? "", tint: top.tint, size: 64), kicker: top.composer,
                    title: AlbumDetailView.title(top.displayName, alias: top.nickname ?? top.subtitle),
                    lines: [], wrap: true
                )
            }
        case "movement":
            Button {
                guard let t = top.track else { return }
                record(RecentSearchItem(kind: .track, hash: t.trackhash, title: t.title, subtitle: t.artist, image: t.image, track: t))
                state.player.play(t, from: [t], source: .search(query))
            } label: {
                classicalRow(
                    WorkTile(mark: top.mark, seed: top.workhash ?? "", tint: top.tint, size: 64), kicker: nil,
                    title: Text(top.displayName),
                    lines: [[top.catalogue, top.work].compactMap { $0 }.joined(separator: " · ")], wrap: true
                )
            }
            .tint(.primary)
        case "artist":
            NavigationLink(value: Artist(stub: top.artisthash ?? "", name: top.displayName, image: top.image ?? "")) {
                row(image: API.shared.artistImg(top.image ?? "", size: "medium"), round: true,
                    title: top.displayName, subtitle: "Artist", size: 64)
            }
        case "album":
            NavigationLink(value: Album(stub: top.albumhash ?? "", title: top.displayName, image: top.image ?? "", date: nil, albumartists: nil)) {
                row(image: API.shared.img(top.image ?? "", size: "medium"), round: false,
                    title: top.displayName, subtitle: "Album", size: 64)
            }
        default:
            Button {
                guard let t = tracks.first(where: { $0.trackhash == top.trackhash }) ?? tracks.first else { return }
                record(RecentSearchItem(kind: .track, hash: t.trackhash, title: t.title, subtitle: t.artist, image: t.image, track: t))
                state.player.play(t, from: tracks, source: .search(query))
            } label: {
                row(image: API.shared.img(top.image ?? "", size: "medium"), round: false,
                    title: top.displayName, subtitle: "Song", size: 64)
            }
            .tint(.primary)
        }
    }

    private func row(image: URL?, round: Bool, title: String, subtitle: String,
                     playing: Bool = false, explicit: Bool = false, size: CGFloat = 48) -> some View {
        HStack(spacing: 12) {
            Img(url: image, radius: round ? size / 2 : 6)
                .frame(width: size, height: size)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(playing ? Color.appAccent : .primary)
                    .lineLimit(1)
                    .explicitBadge(explicit)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if playing {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.appAccent)
            }
        }
        .contentShape(.rect)
    }

    private func runSearch(_ q: String, delay: UInt64) {
        task?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        songs = nil; works = nil
        if trimmed.isEmpty { result = nil; searching = false; return }
        task = Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled else { return }
            searching = true
            let r = try? await API.shared.search(trimmed)
            guard !Task.isCancelled else { return }
            result = r
            searching = false
            loadScope()
        }
    }

    // The Songs and Works scopes list more than the top results carry: asked for once per query.
    private func loadScope() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard result != nil, !q.isEmpty else { return }
        Task {
            // "songs": tracks and movements in one list, in the server's order
            if scope == .songs, songs == nil, let found: [Track] = try? await API.shared.searchItems("songs", q),
               q == query.trimmingCharacters(in: .whitespaces) {
                songs = found
            }
            if scope == .works, works == nil, let found: [WorkTileRow] = try? await API.shared.searchItems("works", q),
               q == query.trimmingCharacters(in: .whitespaces) {
                works = found
            }
        }
    }

    private func record(_ item: RecentSearchItem) {
        SearchHistory.add(item)
        recents = SearchHistory.load()
    }
}

enum GenreImageCache {
    private static let key = "genreImages.v1"

    static func load() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func save(_ dict: [String: String]) {
        UserDefaults.standard.set(dict, forKey: key)
    }
}

struct RecentSearchItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case track, album, artist }
    let kind: Kind
    let hash: String
    let title: String
    let subtitle: String
    let image: String
    let track: Track?

    var id: String { kind.rawValue + ":" + hash }
    static func == (l: RecentSearchItem, r: RecentSearchItem) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum SearchHistory {
    private static let key = "searchHistory.items.v1"
    private static let maxItems = 20

    static func load() -> [RecentSearchItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([RecentSearchItem].self, from: data) else { return [] }
        return items
    }

    static func add(_ item: RecentSearchItem) {
        var items = load()
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        if items.count > maxItems { items = Array(items.prefix(maxItems)) }
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func save(_ items: [RecentSearchItem]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

private extension View {
    // Rows and section headers at the same inset as album and artist screens, in line with the mini player.
    func searchInsets() -> some View {
        listRowInsets(.horizontal, DetailLayout.inset)
    }
}
