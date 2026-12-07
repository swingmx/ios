import Combine
import SwiftUI
import LNPopupUI

struct ContentView: View {
    @Environment(AppState.self) var state
    private let player = AudioPlayer.shared
    @State private var barPresented = false
    @State private var leadingPad: CGFloat = 0
    // Read here, not in MiniPlayerItem: it changes only on rotation or folding, and picks the bar.
    @Environment(\.horizontalSizeClass) private var sizeClass
    #if DEBUG
    @State private var debugShowsEqualizer = false
    @State private var debugShowsWidgets = false
    #endif

    // Anything this body reads re-renders every screen in the app, popup content included: LNPopupUI
    // resets the root view of both on each update, which rebuilds any menu that is open. Playback state
    // that changes while music plays belongs in MiniPlayerItem instead.
    var body: some View {
        @Bindable var state = state
        // On the unfolded iPhone Duo the clock and the tab bar take a column on the right only, so content
        // centred in what is left sat visibly left of the screen's middle. The same room is kept free
        // on the left, which centres everything on the whole display.
        // Only the difference is watched, so a change to the insets (the popup opening, for one) doesn't
        // rebuild every tab unless it moves the content.
        tabView
            .safeAreaPadding(.leading, leadingPad)
            .onGeometryChange(for: CGFloat.self) { g in
                max(0, g.safeAreaInsets.trailing - g.safeAreaInsets.leading)
            } action: { leadingPad = $0 }
            .popup(isBarPresented: $barPresented, isPopupOpen: $state.showPlayer) {
                MiniPlayerItem {
                    NowPlayingView()
                        .environment(state)
                        .environment(PlayerStore.shared)
                        .environment(AppSettings.shared)
                        .environment(LyricsStore.shared)
                        .environment(\.colorScheme, .dark)
                }
            }
            .popupCloseButtonStyle(.none)
            .popupBarCustomizer { [wide = sizeClass == .regular, state] bar in
                bar.tintColor = .label
                // Wide screens get WideMiniBar; the standard bar fits a phone.
                // Set only when it changes: setting it lays the bar out again.
                let custom = wide ? WideMiniBarHost.controller(state) : nil
                if bar.customBarViewController !== custom { bar.customBarViewController = custom }
            }
            .popupBarProgressViewStyle(.bottom)
            .popupInteractionStyle(.drag)
            .onReceive(player.$current.map { $0 != nil }.removeDuplicates()) { barPresented = $0 }
            .onChange(of: state.lyricsRevision) { _, _ in
                LyricsStore.shared.update(from: state.lyrics)
            }
            .onChange(of: state.showPlayer) { _, open in
                if open { LyricsStore.shared.update(from: state.lyrics) }
            }
            .sheet(item: $state.requestedTrackForPlaylist) { track in
                AddToPlaylistSheet(track: track)
                    .environment(state)
            }
            .onChange(of: state.tab) { _, _ in state.scroll.reset() }
            #if DEBUG
            .sheet(isPresented: $debugShowsEqualizer) { EqualizerSheet() }
            .sheet(isPresented: $debugShowsWidgets) { WidgetDebugPreview() }
            .onReceive(NotificationCenter.default.publisher(for: .init("debugShowWidgets"))) { _ in debugShowsWidgets = true }
            .onReceive(NotificationCenter.default.publisher(for: .init("debugShowEqualizer"))) { _ in debugShowsEqualizer = true }
            #endif
            .onChange(of: state.navigationTarget) { _, target in
                guard target != nil else { return }
                if state.showPlayer { state.showPlayer = false } else { navigateToTarget(target!) }
            }
            .onChange(of: state.showPlayer) { _, open in
                if !open, let target = state.navigationTarget { navigateToTarget(target) }
            }
    }

    private var tabView: some View {
        @Bindable var state = state
        return TabView(selection: $state.tab) {
            Tab("Listening Now", systemImage: "house.fill", value: AppState.Tab.home) {
                HomeView()
                    .neutralTint()
                    .blocksTouchesBehindBottomBars()
            }
            Tab("Library", systemImage: "music.note.list", value: AppState.Tab.library) {
                LibraryView()
                    .neutralTint()
                    .blocksTouchesBehindBottomBars()
            }
            Tab("Favorites", systemImage: "heart.fill", value: AppState.Tab.favorites) {
                FavoritesTabView()
                    .neutralTint()
                    .blocksTouchesBehindBottomBars()
            }
            Tab(value: AppState.Tab.search, role: .search) {
                SearchView()
                    .neutralTint()
                    .blocksTouchesBehindBottomBars()
            }
        }
        // The tab bar's selected tab shows the accent; each tab's content is neutral (neutralTint).
        .tint(Color.appAccent)
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    private func navigateToTarget(_ target: AppState.NavTarget) {
        state.navigationTarget = nil
        let value: any Hashable = switch target {
        case .album(let a): a
        case .artist(let a): a
        case .folder(let f): f
        case .playlist(let p): p
        case .mix(let m): m
        case .collection(let c): c
        }
        switch state.tab {
        case .home: state.homePath.append(value)
        case .library: state.libraryPath.append(value)
        case .favorites: state.favoritesPath.append(value)
        default:
            state.tab = .home
            state.homePath.append(value)
        }
    }
}

// The mini player's title, artwork and buttons. They change on every track and play/pause, so they
// live here rather than in ContentView, where each change would re-render the whole app.
private struct MiniPlayerItem<Content: View>: View {
    @ViewBuilder let content: Content
    private let player = AudioPlayer.shared
    @State private var currentTrack: Track?
    @State private var isPlaying = false
    @State private var handingOff = false
    @State private var barImage: Image?
    @State private var progress: Float = 0
    @Environment(\.popupBarPlacement) private var popupBarPlacement
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AppState.self) private var state

    // A wide bar (iPad, unfolded iPhone Duo) has room for the full set of transport buttons.
    private var wide: Bool { sizeClass == .regular && popupBarPlacement != .inline }

    var body: some View {
        content
            .popupTitle(verbatim: currentTrack?.title ?? "", subtitle: currentTrack?.allArtists)
            .popupImage(barImage)
            .popupProgress(progress)
            .popupBarItems {
                ToolbarItemGroup(placement: .popupBar) {
                    if wide {
                        Button {
                            player.prev()
                        } label: {
                            Image(systemName: "backward.fill")
                        }
                    }
                    Button {
                        player.toggle()
                    } label: {
                        if handingOff {
                            ProgressView()
                        } else {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        }
                    }
                }
                if popupBarPlacement != .inline {
                    // An empty, disabled item between play/pause and next, so reaching for one doesn't
                    // hit the other. A spacer was too narrow, and padding doesn't survive the conversion
                    // to bar button items.
                    ToolbarItem(placement: .popupBar) {
                        Button {} label: {
                            Image(uiImage: MiniPlayerGap.image).renderingMode(.original)
                        }
                        .disabled(true)
                        .accessibilityHidden(true)
                    }
                    ToolbarItem(placement: .popupBar) {
                        Button {
                            player.next()
                        } label: {
                            Image(systemName: "forward.fill")
                        }
                    }
                }
            }
            .onReceive(player.$current) { track in
                currentTrack = track
                Task { await loadBarImage(track) }
            }
            .onReceive(player.$playing) { isPlaying = $0 }
            // Once a second is enough for a thin line, and it is left alone while the player is open,
            // where an update would rebuild the open player's menus.
            .onReceive(player.$time.throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)) { t in
                guard !state.showPlayer else { return }
                let total = player.total
                let p = total > 0 ? Float(min(max(t / total, 0), 1)) : 0
                if abs(p - progress) > 0.001 { progress = p }
            }
            .onReceive(player.$handingOff.combineLatest(player.$switchingTarget) { $0 || $1 }) { handingOff = $0 }
    }

    private func loadBarImage(_ t: Track?) async {
        guard let t, let url = API.shared.img(t.image, size: "small") else { barImage = nil; return }
        var req = URLRequest(url: url)
        if let tk = API.shared.token { req.setValue("Bearer \(tk)", forHTTPHeaderField: "Authorization") }
        if let (data, _) = try? await Net.session.data(for: req), let ui = UIImage(data: data) {
            barImage = Image(uiImage: ui)
        }
    }
}

// A clear 3 × 20 pt image: the slim, invisible icon for the gap between the mini player's buttons.
private enum MiniPlayerGap {
    static let image: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 3, height: 20), format: format).image { _ in }
    }()
}

// On iOS 26 the tab bar and the mini player float with gaps around them, and the mini player's bar
// lets touches outside its glass pass through (LNPopupController's _LNTouchPassthroughView), so a tap
// in a gap would reach the content scrolled underneath. This catches those taps. It sits under the
// bars, so taps on the bars themselves still reach them.
private struct BottomBarsTouchBlocker: ViewModifier {
    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geo in
                let barsHeight = geo.safeAreaInsets.bottom
                Color.clear
                    .contentShape(Rectangle())
                    .frame(height: barsHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .offset(y: barsHeight)
                    .accessibilityHidden(true)
            }
        }
    }
}

private extension View {
    // Controls inside a tab default to black or white; only what should stand out uses Color.appAccent.
    func neutralTint() -> some View { tint(.primary) }

    func blocksTouchesBehindBottomBars() -> some View {
        modifier(BottomBarsTouchBlocker())
    }
}
