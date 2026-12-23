import SwiftUI

struct PullAction {
    // Nil shows the icon on its own.
    var label: String?
    let icon: String
    let armedColor: Color
    let perform: () -> Void
}

// Pull a row right to reveal `leading`, or left to reveal `trailing`. The row resists the pull, the
// background turns the action's armed color once its content is fully revealed, and releasing while
// armed performs it. Haptics mark the start of the pull, crossing the threshold either way, and the
// confirmation.
struct PullActions: ViewModifier {
    let leading: PullAction?
    let trailing: PullAction?

    private enum Side { case leading, trailing }

    // Padding on each side of the revealed content; an action arms once its content shows with this much room around it.
    private static let contentInset: CGFloat = 18
    private static let idleColor = Color(.systemGray3)

    // Positive reveals the leading action, negative the trailing one.
    @State private var offset: CGFloat = 0
    @State private var armed = false
    // Decided on the drag's first movement.
    @State private var side: Side?
    @State private var decided = false
    @State private var leadingWidth: CGFloat = 110
    @State private var trailingWidth: CGFloat = 20
    @State private var rowWidth: CGFloat = 400

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .leading) {
                if let leading { revealed(leading, width: max(0, offset), alignment: .leading) { leadingWidth = $0 } }
            }
            .background(alignment: .trailing) {
                if let trailing { revealed(trailing, width: max(0, -offset), alignment: .trailing) { trailingWidth = $0 } }
            }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
            .clipped()
            .gesture(HorizontalPan(changed: dragChanged, ended: dragEnded))
    }

    private func revealed(_ item: PullAction, width: CGFloat, alignment: Alignment,
                          measured: @escaping (CGFloat) -> Void) -> some View {
        (armed ? item.armedColor : Self.idleColor)
            .overlay(alignment: alignment) {
                Group {
                    if let label = item.label {
                        Label(label, systemImage: item.icon)
                    } else {
                        Image(systemName: item.icon)
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured($0) }
                .padding(alignment == .leading ? .leading : .trailing, Self.contentInset)
                .opacity(min(1, width / 40))
            }
            .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: armed)
    }

    private func dragChanged(_ dx: CGFloat) {
        if !decided {
            // the pan can begin before the finger has moved, which isn't a direction yet
            guard dx != 0 else { return }
            decided = true
            side = dx > 0 ? (leading == nil ? nil : .leading) : (trailing == nil ? nil : .trailing)
            if side != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
        guard let side else { return }

        let pulled = side == .leading ? max(0, dx) : max(0, -dx)
        let travel = Self.resisted(pulled)
        offset = side == .leading ? travel : -travel
        let nowArmed = travel >= armDistance(side)
        if nowArmed != armed {
            armed = nowArmed
            UIImpactFeedbackGenerator(style: nowArmed ? .medium : .light).impactOccurred()
        }
    }

    private func dragEnded() {
        if armed, let side, let item = side == .leading ? leading : trailing {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            item.perform()
            // Like a full swipe in a list: the action sweeps across the row, then the row comes back.
            let full = side == .leading ? rowWidth : -rowWidth
            withAnimation(.snappy(duration: 0.22)) { offset = full }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                withAnimation(.smooth(duration: 0.35)) {
                    offset = 0
                    armed = false
                }
            }
            self.side = nil
            decided = false
            return
        }
        side = nil
        decided = false
        withAnimation(.smooth(duration: 0.3)) {
            offset = 0
            armed = false
        }
    }

    // Distance the row has to travel, after resistance, before releasing performs the action. The same on
    // both sides, so a longer label doesn't make one pull heavier than the other.
    private func armDistance(_ side: Side) -> CGFloat {
        Self.contentInset + max(leading == nil ? 0 : leadingWidth, trailing == nil ? 0 : trailingWidth) + Self.contentInset
    }

    // Rubber-band curve: close to the finger at first, then increasingly stiff the further it is pulled.
    static func resisted(_ distance: CGFloat) -> CGFloat {
        let range: CGFloat = 1000
        return distance * range / (range + distance)
    }
}

// A pan that only begins when the finger moves more sideways than up or down. A vertical swipe makes
// it fail straight away, so the enclosing scroll view gets the touch instead of having to compete for
// it the way it does with a SwiftUI DragGesture.
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    let ended: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: changed(recognizer.translation(in: recognizer.view).x)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        // The navigation stack's swipe-back from anywhere on the screen waits for a row pull to fail,
        // so pulling a row to the right acts on the row instead of leaving the album or playlist.
        // The swipe-back from the screen's left edge stays as it is.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard !(other is UIScreenEdgePanGestureRecognizer) else { return false }
            var r: UIResponder? = recognizer.view
            while let next = r?.next {
                if let nav = next as? UINavigationController {
                    // Every stack up the chain: the screen can sit in a stack inside a tab inside another.
                    if other === nav.interactiveContentPopGestureRecognizer { return true }
                    if other !== nav.interactivePopGestureRecognizer, other is UIPanGestureRecognizer,
                       let v = other.view, v === nav.view || v.isDescendant(of: nav.view), !(v is UIScrollView) {
                        return true
                    }
                }
                r = next
            }
            return false
        }
    }
}

extension View {
    func pullActions(leading: PullAction? = nil, trailing: PullAction? = nil) -> some View {
        modifier(PullActions(leading: leading, trailing: trailing))
    }
}


extension View {
    // Lets the track rows' swipe actions work in a ScrollView (they only do in a List otherwise).
    @ViewBuilder
    func trackSwipeContainer() -> some View {
        if #available(iOS 27, *) { swipeActionsContainer() } else { self }
    }
}
