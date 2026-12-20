import SwiftUI

private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}
extension EnvironmentValues {
    var zoomNamespace: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

struct ZoomSource: ViewModifier {
    let id: String
    @Environment(\.zoomNamespace) private var ns
    func body(content: Content) -> some View {
        if let ns { content.matchedTransitionSource(id: id, in: ns) }
        else { content }
    }
}
extension View {
    func zoomSource(_ id: String) -> some View { modifier(ZoomSource(id: id)) }

    // Zooms in from the card with the same id when there is a namespace to match it in.
    @ViewBuilder
    func zoomTransition(_ id: String, in ns: Namespace.ID?) -> some View {
        if let ns { navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }

    // Where every pushed album, artist, playlist, folder, mix and album section leads. Applied once to
    // each tab's NavigationStack; pushed screens must not register these again, since SwiftUI only
    // uses the registration closest to the root and warns about the others.
    func appDestinations(zoom ns: Namespace.ID?) -> some View {
        self
            .navigationDestination(for: Album.self) {
                AlbumDetailView(album: $0).zoomTransition("album-\($0.albumhash)", in: ns)
            }
            .navigationDestination(for: Artist.self) {
                ArtistDetailView(artist: $0).zoomTransition("artist-\($0.artisthash)", in: ns)
            }
            .navigationDestination(for: Playlist.self) {
                PlaylistDetailView(id: $0.id, name: $0.name, playlist: $0).zoomTransition("playlist-\($0.id)", in: ns)
            }
            .navigationDestination(for: MusicCollection.self) { CollectionDetailView(collection: $0) }
            .navigationDestination(for: WorkRoute.self) { WorkDetailView(route: $0) }
            .navigationDestination(for: PersonWorksRoute.self) { PersonWorksView(person: $0.person) }
            .navigationDestination(for: Folder.self) { FolderBrowserView(path: $0.path, title: $0.name) }
            .navigationDestination(for: Mix.self) {
                MixDetailView(mix: $0).zoomTransition("mix-\($0.id)", in: ns)
            }
            .navigationDestination(for: ArtistAlbumSection.self) {
                ArtistAlbumsGridView(title: $0.title, albums: $0.albums, artisthash: $0.artisthash)
            }
    }
}

struct AlbumCard: View {
    let album: Album
    var size: CGFloat = 150
    // The edition this card sits next to, if any, so its tag shows how this one differs.
    var comparedTo: Album? = nil
    // The artist whose page the card is on, if any: the second line then shows the year and any other artist.
    var onArtistPage: String? = nil
    // what kind of item this is, where a row mixes kinds
    var kind: CardKind? = nil
    @Environment(\.colorScheme) private var scheme

    private var versionLabel: String? { AlbumVersions.cardLabel(album, comparedTo: comparedTo) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AlbumCover(album: album, size: size)
                .shadow(color: .black.opacity(scheme == .dark ? 0.6 : 0.14), radius: scheme == .dark ? 8 : 5, y: scheme == .dark ? 4 : 2)
                .zoomSource("album-\(album.albumhash)")
            VStack(alignment: .leading, spacing: 2) {
                CardCaption(kind: kind, title: album.title, subtitle: album.cardSubtitle(onArtistPage: onArtistPage))
                if let v = versionLabel {
                    AlbumVersionTag(text: v, size: 9)
                        .padding(.top, 3)
                }
            }
            .frame(width: size, alignment: .leading)
        }
        .contextMenu { AlbumMenuItems(album: album) }
    }
}

// What holding an album card offers, wherever the card appears.
struct AlbumMenuItems: View {
    let album: Album

    var body: some View {
        Button { withTracks { AudioPlayer.shared.playAll($0, source: .album(album.albumhash)) } } label: {
            Label("Play", systemImage: "play.fill")
        }
        Button { withTracks { AudioPlayer.shared.playAll($0, shuffled: true, source: .album(album.albumhash)) } } label: {
            Label("Shuffle", systemImage: "shuffle")
        }
        Divider()
        Button { withTracks { AudioPlayer.shared.addNext($0) } } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button { withTracks { AudioPlayer.shared.addLast($0) } } label: {
            Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward")
        }
    }

    // Cards only carry the album, so its tracks are fetched first, in disc and track order.
    private func withTracks(_ use: @escaping @MainActor ([Track]) -> Void) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let hash = album.albumhash
        Task { @MainActor in
            guard let tracks = try? await API.shared.albumTracks(hash), !tracks.isEmpty else { return }
            use(Self.albumOrdered(tracks))
        }
    }

    static func albumOrdered(_ tracks: [Track]) -> [Track] {
        tracks.sorted { a, b in
            let da = a.disc ?? 1, db = b.disc ?? 1
            if da != db { return da < db }
            return (a.trackno ?? 0) < (b.trackno ?? 0)
        }
    }
}

struct ArtistCard: View {
    let artist: Artist
    var size: CGFloat = 110
    var kind: CardKind? = nil
    var subtitle: String? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 8) {
            ArtistAvatar(artist: artist, size: size)
                .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.12), radius: scheme == .dark ? 6 : 4, y: scheme == .dark ? 3 : 2)
                .zoomSource("artist-\(artist.artisthash)")
            CardCaption(kind: kind, title: artist.name, subtitle: subtitle, titleLines: 2, centered: true)
        }
        .frame(width: size)
    }
}

struct TrackCard: View {
    let track: Track
    var size: CGFloat = 150
    var kind: CardKind? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AlbumArt(track: track, size: size)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            CardCaption(kind: kind, title: track.title, subtitle: track.artist, explicit: track.isExplicit)
        }
        .frame(width: size, alignment: .leading)
    }
}

struct PlaylistCard: View {
    let playlist: Playlist
    var size: CGFloat = 150
    var kind: CardKind? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlaylistImageGrid(playlist: playlist, size: size)
            CardCaption(kind: kind, title: playlist.name, subtitle: "\(playlist.trackcount) songs")
        }
        .frame(width: size, alignment: .leading)
    }
}

// A work's card, as the web client draws it: a tile in the composer's colour with the tile's label
// at the top and its mark, or the work's nickname, at the bottom.
struct WorkCard: View {
    let work: WorkCardItem
    var size: CGFloat = 150
    var kind: CardKind? = nil

    var body: some View {
        let colors = ClassicalTint.colors(work.tint)
        let alias = [work.nickname, work.subtitle].compactMap { $0 }.first { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text((work.label ?? "").uppercased())
                    .font(.system(size: size * 0.065, weight: .semibold))
                    .tracking(size * 0.065 * 0.12)
                    .foregroundStyle(colors.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(alias ?? work.mark ?? "")
                    .font(.system(size: size * (alias == nil ? 0.22 : 0.13), design: .serif))
                    .foregroundStyle(Color(red: 0.95, green: 0.93, blue: 0.89))
                    .lineLimit(alias == nil ? 1 : 3)
                    .minimumScaleFactor(alias == nil ? 0.5 : 1)
            }
            .padding(size * 0.08)
            .frame(width: size, height: size, alignment: .topLeading)
            .background(colors.fill, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(colors.label.opacity(0.16), lineWidth: 0.5) }
            .accessibilityHidden(true)
            CardCaption(kind: kind, title: work.name, subtitle: work.byline, titleLines: 2)
        }
        .frame(width: size, alignment: .leading)
    }
}

struct CollectionCard: View {
    let collection: MusicCollection
    var size: CGFloat = 150
    var kind: CardKind? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Img(url: collection.image.flatMap(API.shared.collectionImg), radius: 12)
                .frame(width: size, height: size)
            CardCaption(kind: kind, title: collection.name, subtitle: collection.countText)
        }
        .frame(width: size, alignment: .leading)
    }
}

struct CardCaption: View {
    var kind: CardKind? = nil
    let title: String
    var subtitle: String? = nil
    var titleLines = 1
    var centered = false
    var explicit = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 2) {
            if let kind { kind }
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(titleLines)
                .multilineTextAlignment(centered ? .center : .leading)
                .explicitBadge(explicit)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

struct CardKind: View, Equatable {
    let text: String
    let color: Color

    static let album = CardKind(text: "Album", color: .orange)
    static let artist = CardKind(text: "Artist", color: .purple)
    static let track = CardKind(text: "Track", color: .pink)

    static func color(for item: HomeItem) -> Color {
        switch item {
        case .album: .orange
        case .track: .pink
        case .folder: .teal
        case .playlist, .favorites, .library: .green
        case .mix: .brown
        case .artist, .collection: .purple
        case .work: .indigo
        }
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

// An album edition ("DELUXE", "REMASTER") in the web client's colors: orange caps on a translucent
// amber fill (its MasterFlag).
struct AlbumVersionTag: View {
    let text: String
    var size: CGFloat = 10

    static let textColor = Color(red: 1, green: 153 / 255, blue: 0)
    static let fill = Color(red: 184 / 255, green: 108 / 255, blue: 21 / 255).opacity(0.281)

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: size, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Self.textColor)
            .padding(.horizontal, size * 0.5)
            .padding(.vertical, size * 0.2)
            .background(Self.fill, in: RoundedRectangle(cornerRadius: size * 0.4, style: .continuous))
            .opacity(0.75)
            .accessibilityLabel(text)
    }
}

// Every edition an album names, for its own screen.
struct AlbumVersionTags: View {
    let album: Album

    var body: some View {
        HStack(spacing: 6) {
            ForEach(AlbumVersions.shown(album), id: \.self) { AlbumVersionTag(text: $0) }
        }
    }
}
