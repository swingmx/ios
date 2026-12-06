import SwiftUI

struct CollectionDetailView: View {
    let collection: MusicCollection
    @Environment(AppState.self) var state
    @State private var detail: CollectionDetail?
    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 14, alignment: .top)]

    private var name: String { detail?.name ?? collection.name }
    private var image: String? { detail?.extra?.image ?? collection.image }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 24) {
                header
                    .padding(.top, 40)

                LazyVGrid(columns: cols, spacing: 18) {
                    ForEach(detail?.items ?? []) { item in
                        switch item {
                        case .album(let a):
                            NavigationLink(value: a) { AlbumCard(album: a, size: 150, kind: .album) }
                                .buttonStyle(.plain)
                        case .artist(let a):
                            NavigationLink(value: a) { ArtistCard(artist: a, size: 150, kind: .artist) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)

                Color.clear.frame(height: 100)
            }
        }
        .squeezeMiniPlayer(state)
        .background { AmbientBackground() }
        .detailScrollTitle(name, after: 300)
        .task { detail = try? await API.shared.collection(collection.id) }
    }

    private var header: some View {
        VStack(spacing: 14) {
            Img(url: image.flatMap(API.shared.collectionImg), radius: 12)
                .frame(width: coverSize, height: coverSize)
                .padding(.top, 16)

            Text(name)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text("Collection")
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
            if let description = detail?.extra?.description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            DetailPlayButtons(play: { play() }, shuffle: { play(shuffled: true) })
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
        }
    }

    private var coverSize: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 300 : 250
    }

    private func play(shuffled: Bool = false) {
        Task {
            guard let tracks = try? await API.shared.collectionTracks(collection.id), !tracks.isEmpty else { return }
            state.player.playAll(tracks, shuffled: shuffled, source: .collection("\(collection.id)"), name: name)
        }
    }
}
