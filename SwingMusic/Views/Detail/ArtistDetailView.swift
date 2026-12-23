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
    @State private var pageWidth: CGFloat = 390
    @State private var art = ArtistArt.Images()
    // The header has its own heart; the toolbar's shows once the header has scrolled away.
    @State private var headerScrolledAway = false
    @State private var bannerColors: [Color] = []
    @ObservedObject private var audio = AudioPlayer.shared
    @State private var fullTracks: Task<[Track]?, Never>?
    // True when the screen shows the copy saved at download time instead of live server data.
    @State private var isOfflineCopy = false

    private var hash: String { artist.artisthash }
    private var info: Artist { detail?.artist ?? artist }

    // The size class, not the device: an unfolded iPhone Duo has iPad-like room.
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var usesWideLayout: Bool { sizeClass == .regular && UIDevice.current.userInterfaceIdiom == .phone }

    var body: some View {
        Group {
            if usesWideLayout {
                wideBody
                    .detailScrollTitle(info.pageName, after: .greatestFiniteMagnitude)
            } else {
                narrowBody
                    .squeezeMiniPlayer(state)
                    .detailScrollTitle(info.pageName, after: bannerHeight + Self.avatarSize / 2 + 30)
            }
        }
        .environment(\.heartParticleColors, bannerColors)
        .task(id: (art.fanart ?? bgImage).map { ObjectIdentifier($0) }) {
            guard let img = art.fanart ?? bgImage else { return }
            bannerColors = await Task.detached(priority: .utility) { Self.vividColors(of: img) }.value
        }
        // With a banner photo the page takes its colors from it, so the banner fades into its own color.
        .detailBackground(art.fanart ?? bgImage)
        .toolbar {
            if let d = detail {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if usesWideLayout || headerScrolledAway {
                        FavoriteButton(isFavorite: state.isArtistFavorite(d.artist)) {
                            let artist = d.artist
                            // The server keeps composers apart from artists.
                            let type = d.person?.isComposer == true ? "composer" : "artist"
                            Task { await state.setArtistFavorite(artist, !state.isArtistFavorite(artist), type: type) }
                        }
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
        // Its own task, so the logo and banner don't wait for the artist's details.
        .task(id: artist.name) {
            if let known = ArtistArt.cached(for: artist.name) { art = known }
            let found = await ArtistArt.images(for: artist.name)
            guard found != art else { return }
            withAnimation(.easeOut(duration: 0.35)) { art = found }
        }
        .task {
            // The background comes from the portrait already known, without waiting for the details.
            async let background: Void = loadBackgroundImage(path: artist.image)
            await load()
            await background
        }
    }

    private var narrowBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 24) {
                banner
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

                    artCredits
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
        .trackSwipeContainer()
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top > bannerHeight + Self.avatarSize / 2 + 150
        } action: { _, away in
            withAnimation(.smooth(duration: 0.25)) { headerScrolledAway = away }
        }
        // The banner runs up under the status and navigation bars, as on Apple Music, without the bar's
        // edge blur cutting a line across it.
        .ignoresSafeArea(edges: .top)
        .scrollEdgeEffectHidden(true, for: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
    }

    // Wide screens: the portrait and what describes the artist on the left, the music on the right.
    private var wideBody: some View {
        WideDetailLayout { width in
            VStack(spacing: 16) {
                Group {
                    if let p = detail?.person {
                        PersonAvatar(name: p.name, image: p.image, tint: p.tint, size: min(width * 0.7, 240))
                    } else {
                        ArtistAvatar(artist: info, size: min(width * 0.7, 240))
                    }
                }
                    .shadow(color: (info.color.flatMap { Color(rgbString: $0) } ?? .black).opacity(0.55),
                            radius: 34, y: 12)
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
                .padding(.horizontal, -20)
                .disabled(detail == nil)
                if let d = detail {
                    genresStrip(d)
                        .padding(.horizontal, -18)
                        .padding(.top, 8)
                    ArtistAboutSection(artistName: d.artist.name, hint: d.tracks.first?.title)
                        .padding(.horizontal, -18)
                }
            }
        } songs: {
            VStack(spacing: 24) {
                if let d = detail {
                    topSongsList(d, count: 10)
                    ForEach(d.albumSections, id: \.self) { section in
                        albumsSection(section)
                    }
                    if !similar.isEmpty {
                        similarArtistsSection
                    }
                    if !isOfflineCopy, let listening = d.listening {
                        StatsRow(listening: listening, color: d.artist.color)
                    }
                } else if loading {
                    ProgressView().tint(.secondary).frame(maxWidth: .infinity, minHeight: 200)
                } else {
                    Text("Couldn't load this artist")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
        }
    }

    // The band of the artist's picture behind the header, up under the status and navigation bars.
    private var bannerHeight: CGFloat {
        pageWidth < 600 ? 250 : 320
    }

    private static let avatarSize: CGFloat = 160

    // Apple-style header: the artist's picture as a wide banner at the back, fading into the page, and
    // the round portrait in front of it, half over its lower edge. Pulling down stretches the banner;
    // scrolling up moves it slower than the page.
    private var banner: some View {
        let h = bannerHeight
        let avatar = Self.avatarSize
        return VStack(spacing: 16) {
            GeometryReader { geo in
                let minY = geo.frame(in: .scrollView).minY
                let pull = max(0, minY)
                bannerImage(width: geo.size.width, height: h + pull)
                    .offset(y: -pull + max(0, -minY) * 0.4)
                    .accessibilityHidden(true)
            }
            .frame(height: h)
            // The artist's own logo across the banner, above the portrait, in the artist's color.
            // Without one, the name in the system font.
            .overlay {
                ArtistWordmark(name: info.name, logo: art.logo)
                    .padding(.horizontal, 24)
                    .padding(.top, 64)
                    .padding(.bottom, avatar / 2 + 14)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .bottom) {
                Group {
                    if let p = detail?.person {
                        PersonAvatar(name: p.name, image: p.image, tint: p.tint, size: avatar)
                    } else {
                        ArtistAvatar(artist: info, size: avatar)
                    }
                }
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
                    .offset(y: avatar / 2)
            }
            .padding(.bottom, avatar / 2)

            Text(info.pageName)
                .font(.largeTitle.bold())
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 20)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, -6)

            // Play turns into Pause while this artist is playing, and then pauses instead of restarting.
            DetailRoundPlayButtons(
                isPlaying: audio.playing && audio.source == .artist(hash),
                play: {
                    if audio.source == .artist(hash), audio.current != nil {
                        audio.toggle()
                        return
                    }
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
                },
                isFavorite: detail.map { state.isArtistFavorite($0.artist) } ?? false,
                toggleFavorite: {
                    guard let d = detail else { return }
                    let a = d.artist
                    let type = d.person?.isComposer == true ? "composer" : "artist"
                    Task { await state.setArtistFavorite(a, !state.isArtistFavorite(a), type: type) }
                }
            )
            .padding(.top, -2)
            // Shown from the start so the header doesn't jump; usable once the artist is loaded.
            .disabled(detail == nil)
        }
    }

    // The most colorful distinct hues of a picture, brightened to show as small hearts on the page.
    nonisolated static func vividColors(of image: UIImage) -> [Color] {
        guard let cg = image.cgImage else { return [] }
        let side = 24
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
        var picks: [(h: CGFloat, s: CGFloat, b: CGFloat)] = []
        var candidates: [(h: CGFloat, s: CGFloat, b: CGFloat)] = []
        for i in stride(from: 0, to: px.count, by: 4) {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(red: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
                .getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            if s > 0.25, b > 0.25 { candidates.append((h, s, b)) }
        }
        for c in candidates.sorted(by: { $0.s * $0.b > $1.s * $1.b }) {
            let far = picks.allSatisfy { p in let d = abs(p.h - c.h); return min(d, 1 - d) > 0.06 }
            if far { picks.append(c) }
            if picks.count == 6 { break }
        }
        return picks.map { Color(hue: Double($0.h), saturation: Double(min(1, $0.s * 1.1)), brightness: Double(max($0.b, 0.85))) }
    }

    // Where the logo and banner photo come from, at the very bottom of the page.
    @ViewBuilder
    private var artCredits: some View {
        let lines = [art.logoCredit, art.fanartCredit].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines, id: \.self) { Text($0) }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private func bannerImage(width: CGFloat, height: CGFloat) -> some View {
        let tint = info.color.flatMap { Color(rgbString: $0) } ?? Color.gray.opacity(0.4)
        ZStack {
            tint
            if let fanart = art.fanart {
                // A wide photo made for this: sharp, the top kept.
                Color.clear.overlay(alignment: .top) {
                    Image(uiImage: fanart)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: max(height, width * fanart.size.height / max(fanart.size.width, 1)))
                }
                .transition(.opacity)
            } else if let bgImage {
                // Portraits keep the face: the top of the picture stays, the bottom is cut.
                Color.clear.overlay(alignment: .top) {
                    // Blurred: the portrait is small, and blown up to the full width it turned to grain.
                    Image(uiImage: bgImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: max(height, width * bgImage.size.height / max(bgImage.size.width, 1)))
                        .blur(radius: 28, opaque: true)
                        .saturation(1.15)
                }
                Color.black.opacity(0.18)
                .transition(.opacity)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        // The bottom melts into the page color instead of ending in an edge.
        // An eased fade over the lower half, so the picture's colors run into the page color
        // without a visible edge.
        .mask(LinearGradient(stops: [.init(color: .black, location: 0),
                                     .init(color: .black, location: 0.38),
                                     .init(color: .black.opacity(0.82), location: 0.55),
                                     .init(color: .black.opacity(0.5), location: 0.7),
                                     .init(color: .black.opacity(0.2), location: 0.85),
                                     .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .animation(.easeOut(duration: 0.35), value: bgImage != nil)
    }

    // Wide screens have room for twice as many.
    private func topSongsList(_ d: ArtistDetail, count: Int = 5) -> some View {
        let total = d.artist.trackcount ?? d.tracks.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Top Songs")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                Spacer()
                if total > count {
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
                ForEach(Array(d.tracks.prefix(count).enumerated()), id: \.element.id) { i, t in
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
        .trackSwipeContainer()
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
        .trackSwipeContainer()
        .squeezeMiniPlayer(state)
        .background { AmbientBackground() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// The artist's logo (or name) across the banner, in the artist's color. Its own view, because that
// color is set by the page background inside the artist screen, where the screen can't read it.
private struct ArtistWordmark: View {
    let name: String
    let logo: UIImage?
    @Environment(\.detailTint) private var tint

    var body: some View {
        Group {
            if let logo {
                // Logos are one color on a clear ground, so they take the artist's color as a template.
                Image(uiImage: logo)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 520)
                    .transition(.opacity)
            } else {
                Text(name)
                    .font(.system(size: 64, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.3)
            }
        }
        .foregroundStyle((tint ?? .white).opacity(0.9))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
        .animation(.easeInOut(duration: 0.5), value: tint)
    }
}

// Banner photos and logos from TheAudioDB, a free community database of artist artwork, for the
// artists it knows. Looked up by name, and only taken when the name matches.
enum ArtistArt {
    struct Images: Equatable {
        var logo: UIImage?
        var fanart: UIImage?
        // Who made them and under what license, shown at the bottom of the artist page.
        var logoCredit: String?
        var fanartCredit: String?
    }

    // TheAudioDB's public key for apps like this one.
    private static let base = "https://www.theaudiodb.com/api/v1/json/123/search.php"
    // Logos drawn from album covers and kept in the app (traced to SVG).
    private static let bundledLogos = [
        "jonatanleandoer96": ("JonatanLeandoerLogo", "Logo: lettering from the cover of “Nectar”"),
        "jonatanleandoer": ("JonatanLeandoerLogo", "Logo: lettering from the cover of “Nectar”"),
        "rin": ("RinLogo", "Logo: emblem from the cover of “Bietigheimication”"),
    ]
    private static let userAgent = "SwingMusicClient/1.1 (+https://github.com/swingmx/ios)"
    @MainActor private static var found: [String: Images] = [:]

    // What is already known, from memory or the image cache on disk, without asking anyone.
    @MainActor
    static func cached(for name: String) -> Images? {
        let key = simplified(name)
        if let hit = found[key] { return hit }
        guard let saved = UserDefaults.standard.stringArray(forKey: "artistArt2." + key), saved.count == 4 else { return nil }
        func disk(_ s: String) -> UIImage? { URL(string: s).flatMap { ImageDiskCache.image(for: $0) } }
        var out = Images(logo: disk(saved[0]).map(trimmed), fanart: disk(saved[1]),
                         logoCredit: saved[2].isEmpty ? nil : saved[2], fanartCredit: saved[3].isEmpty ? nil : saved[3])
        if let (asset, credit) = bundledLogos[key], let img = UIImage(named: asset) { out.logo = img; out.logoCredit = credit }
        if (out.logo != nil) == !saved[0].isEmpty || bundledLogos[key] != nil,
           (out.fanart != nil) == !saved[1].isEmpty { found[key] = out }
        return out
    }

    // Logo: kept in the app, else TheAudioDB, else the logo on the artist's Wikidata entry (Wikimedia
    // Commons). Banner photo: TheAudioDB.
    @MainActor
    static func images(for name: String) async -> Images {
        let key = simplified(name)
        if let hit = found[key] { return hit }
        guard !key.isEmpty else { return Images() }
        var logoURL: String?, fanartURL: String?, logoCredit: String?
        if var c = URLComponents(string: base) {
            c.queryItems = [URLQueryItem(name: "s", value: name)]
            if let url = c.url,
               let (data, _) = try? await URLSession.shared.data(from: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let a = (obj["artists"] as? [[String: Any]])?.first(where: { simplified($0["strArtist"] as? String ?? "") == key }) {
                logoURL = a["strArtistLogo"] as? String
                if logoURL != nil { logoCredit = "Logo: TheAudioDB" }
                fanartURL = a["strArtistFanart"] as? String ?? a["strArtistWideThumb"] as? String
            }
        }
        if logoURL == nil, bundledLogos[key] == nil, let w = await wikimediaLogo(name: name, key: key) {
            logoURL = w.url
            logoCredit = w.credit
        }
        async let logo = image(logoURL)
        async let fanart = image(fanartURL)
        let fetchedLogo = await logo.map(trimmed)
        var out = Images(logo: fetchedLogo, fanart: await fanart,
                         logoCredit: fetchedLogo == nil ? nil : logoCredit)
        out.fanartCredit = out.fanart == nil ? nil : "Banner photo: TheAudioDB"
        UserDefaults.standard.set([out.logo == nil ? "" : logoURL ?? "", out.fanart == nil ? "" : fanartURL ?? "",
                                   out.logoCredit ?? "", out.fanartCredit ?? ""],
                                  forKey: "artistArt2." + key)
        if let (asset, credit) = bundledLogos[key], let img = UIImage(named: asset) { out.logo = img; out.logoCredit = credit }
        found[key] = out
        return out
    }

    // The artist's Wikidata entry (a person or a group with this exact name) and its "logo image",
    // with the author and license from Wikimedia Commons.
    private static func wikimediaLogo(name: String, key: String) async -> (url: String, credit: String)? {
        func json(_ s: String) async -> [String: Any]? {
            guard let url = URL(string: s) else { return nil }
            var req = URLRequest(url: url)
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.timeoutInterval = 10
            guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        guard let search = await json("https://www.wikidata.org/w/api.php?action=wbsearchentities&format=json&language=en&type=item&limit=5&search=\(q)"),
              let hits = search["search"] as? [[String: Any]] else { return nil }
        let artistKinds: Set<String> = ["Q5", "Q215380", "Q5741069", "Q2088357", "Q9212979", "Q281643"]
        for hit in hits.prefix(3) {
            guard let id = hit["id"] as? String, simplified(hit["label"] as? String ?? "") == key,
                  let data = await json("https://www.wikidata.org/wiki/Special:EntityData/\(id).json"),
                  let entity = (data["entities"] as? [String: Any])?[id] as? [String: Any],
                  let claims = entity["claims"] as? [String: Any] else { continue }
            func values(_ p: String) -> [Any] {
                (claims[p] as? [[String: Any]] ?? []).compactMap { (($0["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] }
            }
            let kinds = values("P31").compactMap { ($0 as? [String: Any])?["id"] as? String }
            guard kinds.contains(where: artistKinds.contains), let file = values("P154").first as? String else { continue }
            let title = ("File:" + file).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? file
            guard let info = await json("https://commons.wikimedia.org/w/api.php?action=query&format=json&prop=imageinfo&iiprop=url%7Cextmetadata&iiurlwidth=1200&titles=\(title)"),
                  let pages = (info["query"] as? [String: Any])?["pages"] as? [String: Any],
                  let page = pages.values.first as? [String: Any],
                  let ii = (page["imageinfo"] as? [[String: Any]])?.first,
                  let url = ii["thumburl"] as? String ?? ii["url"] as? String else { continue }
            let meta = ii["extmetadata"] as? [String: Any] ?? [:]
            func field(_ k: String) -> String? {
                guard let v = (meta[k] as? [String: Any])?["value"] as? String else { return nil }
                let plain = v.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return plain.isEmpty ? nil : plain
            }
            var credit = "Logo: " + (field("Artist").map { "\($0), " } ?? "") + "Wikimedia Commons"
            if let license = field("LicenseShortName") { credit += " (\(license))" }
            return (url, credit)
        }
        return nil
    }

    private static func image(_ s: String?) async -> UIImage? {
        guard let s, let url = URL(string: s), url.scheme == "https" else { return nil }
        if let cached = ImageDiskCache.image(for: url) { return cached }
        var req = URLRequest(url: url)
        // Wikimedia asks automated clients to name themselves.
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200, let img = UIImage(data: data) else { return nil }
        ImageDiskCache.storeBrowse(data, for: url)
        return img
    }

    // Cuts a logo's empty transparent border, so a logo drawn small on a big canvas fills its space.
    private static func trimmed(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let w = cg.width, h = cg.height
        var alpha = [UInt8](repeating: 0, count: w * h)
        var minX = w, minY = h, maxX = -1, maxY = -1
        let drawn = alpha.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return image }
        // The bitmap's first row is the image's top row.
        for y in 0..<h {
            for x in 0..<w where alpha[y * w + x] > 16 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY,
              let cut = cg.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return image }
        return UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func simplified(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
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

    // "Op. 67 · Symphony · 1804 · 3 recordings" on a composer's page; "Ludwig van Beethoven · Op. 124"
    // on a performer's, whose rows name the composer.
    nonisolated static func detail(_ w: WorkRow) -> String {
        [w.composer, w.meta, w.yearComposed.map { String($0) },
         w.recordingCount.map { "\($0) \($0 == 1 ? "recording" : "recordings")" }]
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
