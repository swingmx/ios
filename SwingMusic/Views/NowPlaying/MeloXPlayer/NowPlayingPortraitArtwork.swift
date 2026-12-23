import LNPopupUI
import SwiftUI

enum NowPlayingPortraitCoordinateSpace {
    static let name = "nowPlayingPortraitPageContent"
}

struct NowPlayingPortraitArtwork: View {
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion
    @Environment(PlayerStore.self) private var player

    let song: Song
    let isArtworkPage: Bool
    var cornerRadius: CGFloat = 12
    var isTransitionTarget = true

    @State private var bounceScale: CGFloat = 1

    var body: some View {
        ArtworkImage(
            url: song.largeArtworkURL,
            cornerRadius: cornerRadius,
            isPopupTransitionTarget: isTransitionTarget
        )
        // With the moving cover filling the top of the screen, the square one steps aside.
        // Only the playing cover gives way to the moving one; the neighbours stay for the swipe.
        .opacity(isArtworkPage && isTransitionTarget && MotionCoverState.shared.fullScreenAlbum == song.albumhash ? 0 : 1)
        .animation(.smooth(duration: 0.6), value: MotionCoverState.shared.fullScreenAlbum)
        .scaleEffect(bounceScale)
        // Only the shadow takes this timing: a cover whose size followed it while its place followed
        // the page's own animation drifted off centre on play and pause.
        .animation(accessibilityReduceMotion ? nil : .easeInOut(duration: 0.3)) { cover in
            cover.shadow(
                color: .black.opacity(shadowOpacity),
                radius: shadowRadius,
                y: shadowOffset
            )
        }
        .accessibilityElement()
        .accessibilityLabel("\(song.name) artwork")
        .task(id: shouldBounce) {
            await animateBounce()
        }
    }

    private var shouldBounce: Bool {
        isArtworkPage && player.isPlaying
    }

    private var shadowOpacity: Double {
        guard isArtworkPage else { return 0 }
        return player.isPlaying ? 0.34 : 0.18
    }

    private var shadowRadius: CGFloat {
        guard isArtworkPage else { return 0 }
        return player.isPlaying ? 26 : 14
    }

    private var shadowOffset: CGFloat {
        guard isArtworkPage else { return 0 }
        return player.isPlaying ? 15 : 8
    }

    private func animateBounce() async {
        bounceScale = 1
        guard shouldBounce, !accessibilityReduceMotion else {
            return
        }

        await Task.yield()
        withAnimation(.easeOut(duration: 0.17)) {
            bounceScale = 1.055
        }

        do {
            try await Task.sleep(for: .milliseconds(170))
        } catch {
            return
        }

        withAnimation(.spring(duration: 0.42, bounce: 0.24)) {
            bounceScale = 1
        }
    }
}

enum ArtworkSwipe {
    // The queue positions whose covers are in or next to view when the covers sit at `page`, which is
    // a queue position that can fall between two tracks while they move.
    nonisolated static func near(_ page: CGFloat, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let middle = min(max(Int(page.rounded()), 0), count - 1)
        return (middle - 1 ... middle + 1).filter { (0 ..< count).contains($0) }
    }
}

// The cover with the covers of the tracks before and after it on either side. An invisible paging
// scroll view over it, one page per track in the queue, takes the finger and gives the movement the
// system's own feel; the covers are drawn from where it has scrolled to. Stopping on another page
// plays that track.
struct NowPlayingArtworkCarousel<Cover: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(PlayerStore.self) private var player

    let song: Song
    let size: CGSize
    // how far apart the covers sit, which is also the width of a page
    let step: CGFloat
    var clipped = false
    var isEnabled = true
    var onTap: () -> Void = {}
    // the track, and whether it is the one playing
    @ViewBuilder let cover: (Song, Bool) -> Cover

    @State private var position: ScrollPosition
    // Where the pages have scrolled to, as a queue position.
    @State private var page: CGFloat = 0
    @State private var phase: ScrollPhase = .idle
    // whether a finger moved the pages, as opposed to them following the player
    @State private var dragged = false
    // The track a swipe stopped on, until the player reports it.
    @State private var pending: Int?
    @State private var giveUp: Task<Void, Never>?

    init(song: Song, size: CGSize, step: CGFloat, clipped: Bool = false, isEnabled: Bool = true,
         onTap: @escaping () -> Void = {}, @ViewBuilder cover: @escaping (Song, Bool) -> Cover) {
        self.song = song
        self.size = size
        self.step = step
        self.clipped = clipped
        self.isEnabled = isEnabled
        self.onTap = onTap
        self.cover = cover
        _position = State(initialValue: ScrollPosition(x: CGFloat(PlayerStore.shared.currentIndex) * step))
    }

    private struct Slot: Identifiable {
        let x: CGFloat
        let song: Song
        let isCurrent: Bool
        let id: String
    }

    private var slots: [Slot] {
        let queue = player.queue
        let current = player.currentIndex
        guard queue.indices.contains(current) else {
            return [Slot(x: 0, song: song, isCurrent: true, id: "\(current):\(song.trackhash)")]
        }
        // At rest the covers go by what is playing, whatever the pages are still catching up on. A
        // scroll asked to animate to where it already is never reports coming to rest, so pages
        // sitting on the track count as rest too.
        let resting = CGFloat(pending ?? current)
        let at = phase == .idle || abs(page - resting) < 0.001 ? resting : page
        return ArtworkSwipe.near(at, count: queue.count).map { i in
            let track = i == current ? song : queue[i]
            return Slot(x: (CGFloat(i) - at) * step, song: track, isCurrent: i == current, id: "\(i):\(track.trackhash)")
        }
    }

    var body: some View {
        covers
            .overlay { pages }
            .background(PopupDismissGuard())
            .onAppear { follow(animated: false) }
            .onChange(of: player.currentIndex) { old, new in
                if new == pending { pending = nil }
                publishSwipe()
                let adjacent: Bool = abs(new - old) == 1
                follow(animated: adjacent)
            }
            .onChange(of: player.queue.count) { follow(animated: false) }
            .onChange(of: step) { follow(animated: false) }
    }

    @ViewBuilder
    private var covers: some View {
        let stack = ZStack {
            ForEach(slots) { slot in
                placed(slot)
            }
        }
        .frame(width: size.width, height: size.height)
        if clipped {
            stack.clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            stack
        }
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            Color.clear
                .frame(width: contentWidth, height: size.height)
                .contentShape(.rect)
                .onTapGesture { point in tapped(at: point.x) }
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition($position)
        .frame(width: step, height: size.height)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, x in moved(to: x) }
        .onScrollPhaseChange { _, new in
            if new == .interacting { dragged = true }
            if new == .idle { settled() }
            phase = new
        }
        .allowsHitTesting(isEnabled)
        .accessibilityHidden(true)
    }

    private var contentWidth: CGFloat {
        step * CGFloat(max(player.queue.count, 1))
    }

    // only on the cover, not the space beside it
    private func tapped(at x: CGFloat) {
        let inPage: CGFloat = x.truncatingRemainder(dividingBy: step)
        if abs(inPage - step / 2) <= size.width / 2 { onTap() }
    }

    private func placed(_ slot: Slot) -> some View {
        // No opacity or oversized clip here: either makes each frame of three large covers get
        // composed on the CPU, which froze the app when tracks changed quickly. Neighbours are a
        // page away, off screen or outside the clip.
        cover(slot.song, slot.isCurrent)
            .frame(width: size.width, height: size.height)
            .offset(x: slot.x)
            .accessibilityHidden(!slot.isCurrent)
            .transition(.identity)
    }

    private func moved(to x: CGFloat) {
        if step > 0 { page = x / step }
        publishSwipe()
    }

    // How far the pages are from the playing track, for the moving cover to go along.
    private func publishSwipe() {
        guard isEnabled, !clipped else { return }
        let s = page - CGFloat(player.currentIndex)
        let value = abs(s) < 0.001 ? 0 : s
        if MotionCoverState.shared.swipe != value { MotionCoverState.shared.swipe = value }
    }

    private func settled() {
        guard dragged else { return }
        dragged = false
        guard !player.queue.isEmpty else { return }
        let target = min(max(Int(page.rounded()), 0), player.queue.count - 1)
        guard target != player.currentIndex else { return }
        pending = target
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { await player.playFromQueue(at: target) }
        // a remote player answers late, or not at all: then the covers go back to what is playing
        giveUp?.cancel()
        giveUp = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, pending == target else { return }
            pending = nil
            follow(animated: true)
        }
    }

    // Brings the pages to the playing track, unless a finger has them or they are there already.
    private func follow(animated: Bool) {
        guard phase == .idle || phase == .animating else { return }
        let x = CGFloat(player.currentIndex) * step
        guard abs(page * step - x) > 0.5 else { return }
        if animated, !reduceMotion {
            withAnimation(.smooth(duration: 0.45)) { position.scrollTo(x: x) }
        } else {
            position.scrollTo(x: x)
        }
    }
}

// Closing the player takes a drag that goes more down than sideways. Without this the popup followed
// any downward movement at all, so a sideways swipe on the cover that dipped a little closed it.
private struct PopupDismissGuard: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        let guardian = context.coordinator
        DispatchQueue.main.async {
            var v = view.superview
            while let x = v, !(x is LNPopupContentView) { v = x.superview }
            guard let pan = (v as? LNPopupContentView)?.popupInteractionGestureRecognizer, guardian.pan !== pan else { return }
            guardian.pan = pan
            pan.delegate = guardian
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var pan: UIGestureRecognizer?

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.y) > abs(v.x)
        }
    }
}
