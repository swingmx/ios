import Combine
import SwiftUI
import LNPopupController
import LNPopupUI

// The mini player on wide screens (iPad, unfolded iPhone Duo), laid out like Apple Music's: playback
// controls on the left, the song in the middle, lyrics and queue on the right. The song sits straight on
// the bar, with no panel of its own; the bar draws the progress line (popupBarProgressViewStyle).
struct WideMiniBar: View {
    let state: AppState
    @ObservedObject private var player = AudioPlayer.shared
    @State private var track: Track?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                button("shuffle", size: 15) { player.toggleShuffle() }
                    .foregroundStyle(player.shuffle ? Color.appAccent : .primary)
                button("backward.fill", size: 16) { player.prev() }
                button(player.playing ? "pause.fill" : "play.fill", size: 22) { player.toggle() }
                    .contentTransition(.symbolEffect(.replace))
                button("forward.fill", size: 16) { player.next() }
                button(player.loop == .one ? "repeat.1" : "repeat", size: 15) { player.cycleLoop() }
                    .foregroundStyle(player.loop == .off ? .primary : Color.appAccent)
            }

            nowPlaying
                .frame(maxWidth: .infinity)

            HStack(spacing: 4) {
                button("quote.bubble", size: 16) { open("debugOpenLyrics") }
                button("list.bullet", size: 16) { open("debugOpenQueue") }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .contentShape(Rectangle())
        .onReceive(player.$current) { track = $0 }
    }

    private var nowPlaying: some View {
        HStack(spacing: 10) {
            if let track {
                AlbumArt(track: track, size: 38)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(track?.title ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(track?.allArtists ?? "")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let track {
                let fav = state.isTrackFavorite(track)
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    Task { await state.setTrackFavorite(track, !fav) }
                } label: {
                    FavoriteHeart(isFavorite: fav, on: .appAccent, off: .primary)
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(fav ? "Remove from Favorites" : "Add to Favorites")
            }
        }
        .frame(height: 48)
    }

    // Opens the full player on a page; it has to be on screen to receive the request.
    private func open(_ page: String) {
        state.showPlayer = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NotificationCenter.default.post(name: .init(page), object: nil)
        }
    }

    private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 38, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// One bar for the app's lifetime, handed to the popup bar while the screen is wide.
@MainActor
enum WideMiniBarHost {
    private static var controller: LNPopupCustomBarViewController?

    static func controller(_ state: AppState) -> LNPopupCustomBarViewController {
        if let controller { return controller }
        let c = LNPopupCustomBarHostingController(content: WideMiniBar(state: state))
        controller = c
        return c
    }
}
