import SwiftUI
import UIKit.UIGestureRecognizerSubclass

struct NowPlayingQueuePage: View {
    @Environment(PlayerStore.self) private var player
    @Environment(AppState.self) private var app

    let song: Song
    let presentation: NowPlayingLyricsPresentation
    let artworkNamespace: Namespace.ID
    let usesArtworkTransition: Bool
    let showsSongHeader: Bool
    let onSongHeaderHiddenChange: (Bool) -> Void
    let onSongHeaderOffsetChange: (CGFloat) -> Void

    @State private var songHeaderHeight: CGFloat = 0
    @State private var isSongHeaderHidden = false
    @State private var isSongHeaderAtRest = true

    init(
        song: Song,
        presentation: NowPlayingLyricsPresentation,
        artworkNamespace: Namespace.ID,
        usesArtworkTransition: Bool = true,
        showsSongHeader: Bool = true,
        onSongHeaderHiddenChange:
            @escaping (Bool) -> Void = { _ in },
        onSongHeaderOffsetChange:
            @escaping (CGFloat) -> Void = { _ in }
    ) {
        self.song = song
        self.presentation = presentation
        self.artworkNamespace = artworkNamespace
        self.usesArtworkTransition = usesArtworkTransition
        self.showsSongHeader = showsSongHeader
        self.onSongHeaderHiddenChange = onSongHeaderHiddenChange
        self.onSongHeaderOffsetChange = onSongHeaderOffsetChange
    }

    var body: some View {
            ScrollViewReader { scrollProxy in
            let runs = runs
            List {
                Section {
                    ForEach(leadRows) { row in
                        switch row {
                        case .track(let entry):
                            queueRow(entry, dimmed: true, runs: runs)
                        case .gap:
                            Color.clear
                                .frame(height: 20)
                                .offset(y: middleShift)
                                .listRowInsets(.init())
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                        case .current:
                            EmptyView()
                        }
                    }
                }

                ForEach(Self.anchorRows) { _ in
                    Color.clear
                        .frame(height: 1)
                        .background(ScrollViewFinder { followTouches(in: $0) })
                        .offset(y: middleShift)
                        .listRowInsets(.init())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                if presentation == .portrait {
                    Group {
                        if showsSongHeader {
                            NowPlayingSongHeader(
                                song: song,
                                artworkNamespace: artworkNamespace,
                                usesReferenceLayout: true,
                                usesArtworkTransition:
                                    usesArtworkTransition
                                    && isSongHeaderAtRest,
                                compact: true
                            )
                        } else {
                            Color.clear
                                .frame(
                                    height:
                                        NowPlayingSongHeader
                                        .referenceHeight
                                )
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        geometry.size.height
                    } action: { newHeight in
                        if newHeight > 0 {
                            songHeaderHeight = newHeight
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
                        scroll.headerY = $0
                        refreshSongHeader()
                    }
                    .offset(y: middleShift)
                    .onAppear {
                        scroll.headerVisible = true
                        refreshSongHeader()
                    }
                    .onDisappear {
                        scroll.headerVisible = false
                        refreshSongHeader()
                    }
                    .listRowInsets(.init())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Text("Up Next")
                        .font(.title2.bold())
                        .padding(.top, 14)
                        .padding(.bottom, 10)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleHeight = $0 }
                        .offset(y: middleShift)
                        .listRowInsets(.init())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)

                    if upcomingEntries.isEmpty {
                        ContentUnavailableView(
                            "Nothing up next",
                            systemImage: "list.bullet"
                        )
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .listRowInsets(
                            .init(
                                top: 24,
                                leading: 0,
                                bottom: 24,
                                trailing: 0
                            )
                        )
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(upcomingEntries) { entry in
                            queueRow(entry, dimmed: false, runs: runs)
                        }
                    }
                } header: {
                    NowPlayingQueueModeControls()
                        .padding(.vertical, 8)
                        .frame(height: 60)
                        .opacity(isSongHeaderHidden ? 0 : 1)
                        .allowsHitTesting(!isSongHeaderHidden)
                        .accessibilityHidden(isSongHeaderHidden)
                        .offset(y: middleShift)
                        .textCase(nil)
                        .listRowInsets(.init())
                }

                // room below a short Up Next, so the current track can still scroll to the top
                Color.clear
                    .frame(height: bottomFiller)
                    .listRowInsets(.init())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .background(ListFinder(known: scroll.scrollView != nil) { followTouches(in: $0) })
            .listSectionSpacing(0)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.visible)
            .contentMargins(.top, 0, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 1)
            .environment(\.defaultMinListHeaderHeight, 0)
            .overlay(alignment: .top) { draggedRow }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
                scroll.listY = $0
                refreshSongHeader()
            }
            .padding(.bottom, bottomContentInset)
            .onScrollGeometryChange(
                for: CGFloat.self,
                of: { geometry in
                    max(
                        geometry.contentOffset.y
                            + geometry.contentInsets.top,
                        0
                    )
                }
            ) { _, offset in
                scroll.offset = offset
                let now = CACurrentMediaTime()
                scroll.samples = scroll.samples.filter { now - $0.time < 0.1 } + [(now, offset)]
                refreshSongHeader()
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom
            } action: { _, height in
                visibleHeight = height
            }
            .onScrollPhaseChange { old, phase in
                if phase == .interacting {
                    scroll.followsCurrent = false
                    app.queuePullScrolls = scroll.offset > 1
                }
                if phase == .idle {
                    scroll.followsCurrent = isSongHeaderAtRest
                    app.queuePullScrolls = false
                }
                if old == .interacting { snap(scrollProxy) }
            }
            .onReceive(NotificationCenter.default.publisher(for: Self.shownNotification)) { _ in
                scrollToCurrent(scrollProxy)
            }
            .onChange(of: bottomFiller) {
                if scroll.followsCurrent { scrollToCurrent(scrollProxy) }
            }
            .onChange(of: player.currentIndex) {
                if scroll.followsCurrent {
                    scrollToCurrent(scrollProxy)
                } else {
                    refreshSongHeader()
                }
            }
            }
            // An overlay and mask, not a resize: changing the list's layout here moved its rows and flipped the header back.
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: isSongHeaderHidden ? 60 : 0)
                    Color.black
                }
            }
            .overlay(alignment: .top) {
                NowPlayingQueueModeControls()
                    .padding(.vertical, 8)
                    .frame(height: 60)
                    .opacity(isSongHeaderHidden ? 1 : 0)
                    .allowsHitTesting(isSongHeaderHidden)
                    .accessibilityHidden(!isSongHeaderHidden)
            }
    }

    // The row scrolled to is an entry of a list of its own, found by its id among entries of the same
    // kind. Looked up as a separate `.id`, the list built every row before it to find it, which froze
    // a long queue. It stays out of the tracks' own section so that its place in the list never
    // changes: scrolling to a row whose place had just moved crashed when tracks changed quickly.
    private static let anchorRows = [LeadRow.current]
    private static let currentAnchorID = UpcomingQueueEntry.ID(songID: "queue-current", occurrence: 0)

    private enum LeadRow: Identifiable {
        case track(UpcomingQueueEntry), gap, current

        var id: UpcomingQueueEntry.ID {
            switch self {
            case .track(let entry): entry.id
            case .gap: UpcomingQueueEntry.ID(songID: "queue-gap", occurrence: 0)
            case .current: NowPlayingQueuePage.currentAnchorID
            }
        }
    }

    // The tracks already played and the space under them.
    private var leadRows: [LeadRow] {
        let d = fresh
        if let made = d.lead { return made }
        let previous = previousEntries
        let made = previous.map(LeadRow.track) + (previous.isEmpty ? [] : [.gap])
        d.lead = made
        return made
    }
    @State private var scroll = ScrollState()
    @ScaledMetric(relativeTo: .body) private var rowHeight = NowPlayingQueueRow.baseHeight
    @State private var visibleHeight: CGFloat = 0

    // From row counts, not the list's content size, which would change with it and loop.
    private var bottomFiller: CGFloat {
        let runs = runs, current = player.currentIndex, upcoming = player.unplayedQueueIndices
        let heads = runs.heads.filter { $0 > current }.count
        let gaps = upcoming.filter { QueueItem.endsWork($0, grouped: runs.grouped, current: current) }.count
        let upNext = songHeaderHeight + 60 + CGFloat(upcoming.count) * rowHeight + CGFloat(heads) * headHeight
            + CGFloat(gaps) * Self.workGap
        return max(1, visibleHeight - upNext)
    }

    private final class ScrollState {
        var offset: CGFloat = 0
        var followsCurrent = true
        var samples: [(time: CFTimeInterval, offset: CGFloat)] = []

        // over the last tenth of a second, so a finger held still before lifting isn't a flick
        var velocity: CGFloat {
            let now = CACurrentMediaTime()
            guard let first = samples.first(where: { now - $0.time < 0.1 }), let last = samples.last,
                  last.time > first.time else { return 0 }
            return (last.offset - first.offset) / CGFloat(last.time - first.time)
        }
        var headerVisible = false
        var headerY: CGFloat = 0
        var listY: CGFloat = 0
        weak var scrollView: UIScrollView?
        weak var follower: TouchFollower?
    }

    // A drag starts on a row's handle, but the list recycles that row once the drag scrolls it out of
    // sight, which ends the row's own gesture without a word. This follows the same finger from the
    // list itself, so the drag keeps moving and is dropped when the finger lifts.
    private func followTouches(in scrollView: UIScrollView) {
        scroll.scrollView = scrollView
        let follower = scroll.follower ?? TouchFollower()
        if scroll.follower == nil {
            scrollView.addGestureRecognizer(follower)
            scroll.follower = follower
        }
        follower.moved = { dy in
            guard drag != nil, drag?.dropTop == nil else { return }
            drag?.translation = dy
            updateLanding()
        }
        follower.ended = { dropDragged() }
    }

    // The shared song header follows its slot in the list, measured while on screen.
    private func refreshSongHeader() {
        if scroll.headerVisible {
            updateSongHeaderState(for: scroll.listY - scroll.headerY + 1)
            return
        }
        // off screen: hidden if it left past the top, out of the way below otherwise
        updateSongHeaderState(for: scroll.headerY < scroll.listY ? songHeaderHeight : -visibleHeight)
    }

    // Like Apple Music: a scroll released between the current track and a screen of the tracks before it settles at one end.
    private func snap(_ proxy: ScrollViewProxy) {
        // measured, since row height estimates drift over a long queue
        guard scroll.headerVisible else { return }
        let below = scroll.headerY - scroll.listY - 1
        let top = min(visibleHeight, below + scroll.offset)
        guard below > 1, below < top - 1 else { return }
        let velocity = scroll.velocity
        let towardTop = abs(velocity) > 300 ? velocity < 0 : top - below < below
        if towardTop {
            if !scrollList(to: .bottom, animated: true) {
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(Self.currentAnchorID, anchor: .bottom) }
            }
        } else {
            scroll.followsCurrent = true
            if !scrollList(to: .top, animated: true) {
                withAnimation(.smooth(duration: 0.35)) { proxy.scrollTo(Self.currentAnchorID, anchor: .top) }
            }
        }
    }
    static let shownNotification = Notification.Name("NowPlayingQueuePageShown")

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        scroll.followsCurrent = true
        var t = Transaction()
        t.disablesAnimations = true
        DispatchQueue.main.async {
            if scrollList(to: .top, animated: false) { return }
            withTransaction(t) { proxy.scrollTo(Self.currentAnchorID, anchor: .top) }
        }
    }

    // The list scrolls straight to the current track's anchor. Asked through SwiftUI by id, it looks
    // through every row before it first, which stalls a long queue. False when the list isn't laid out
    // as expected, for the caller to fall back.
    // shortcut: finds the anchor's section by counting back from the end (anchor, Up Next, filler),
    // since the section of earlier tracks is only there when there are some; recount if the list gains a section
    private func scrollList(to place: UICollectionView.ScrollPosition, animated: Bool) -> Bool {
        guard let list = scroll.scrollView as? UICollectionView else { return false }
        let section = list.numberOfSections - 3
        guard section >= 0, list.numberOfItems(inSection: section) > 0 else { return false }
        list.scrollToItem(at: IndexPath(item: 0, section: section), at: place, animated: animated)
        return true
    }

    // What the list is built from depends only on the queue and the position in it, so it is worked
    // out once for those rather than on every redraw: with thousands of tracks each pass is slow.
    private final class Derived {
        var key: [Int] = []
        var runs: (heads: Set<Int>, grouped: Set<Int>)?
        var items: [QueueItem]?
        var previous: [UpcomingQueueEntry]?
        var upcoming: [UpcomingQueueEntry]?
        var lead: [LeadRow]?
    }

    @State private var derived = Derived()

    private var fresh: Derived {
        let key = [player.queueRevision, player.currentIndex]
        if derived.key != key {
            derived.key = key
            derived.runs = nil
            derived.items = nil
            derived.previous = nil
            derived.upcoming = nil
            derived.lead = nil
        }
        return derived
    }

    private var previousEntries: [UpcomingQueueEntry] {
        let d = fresh
        if let made = d.previous { return made }
        let made = makePreviousEntries()
        d.previous = made
        return made
    }

    private var upcomingEntries: [UpcomingQueueEntry] {
        let d = fresh
        if let made = d.upcoming { return made }
        let made = makeUpcomingEntries()
        d.upcoming = made
        return made
    }

    private func makePreviousEntries() -> [UpcomingQueueEntry] {
        guard player.currentIndex > 0 else { return [] }
        var occurrences: [String: Int] = [:]
        return (0 ..< min(player.currentIndex, player.queue.count)).map { index in
            let song = player.queue[index]
            let occurrence = occurrences[song.id, default: 0]
            occurrences[song.id] = occurrence + 1
            return UpcomingQueueEntry(
                id: UpcomingQueueEntry.ID(songID: "previous-" + song.id, occurrence: occurrence),
                queueIndex: index,
                song: song
            )
        }
    }

    private func makeUpcomingEntries() -> [UpcomingQueueEntry] {
        var occurrences: [String: Int] = [:]
        return player.unplayedQueueIndices.compactMap { index in
            guard player.queue.indices.contains(index) else {
                return nil
            }
            let song = player.queue[index]
            let occurrence = occurrences[song.id, default: 0]
            occurrences[song.id] = occurrence + 1
            return UpcomingQueueEntry(
                id: UpcomingQueueEntry.ID(
                    songID: song.id,
                    occurrence: occurrence
                ),
                queueIndex: index,
                song: song
            )
        }
    }

    private var bottomContentInset: CGFloat {
        presentation == .portrait
            ? NowPlayingBottomControls.coreHeight
            : 12
    }

    private func updateSongHeaderState(for offset: CGFloat) {
        guard presentation == .portrait else { return }

        onSongHeaderOffsetChange(
            -min(offset, max(songHeaderHeight, 0))
        )

        let isHidden =
            songHeaderHeight > 0
            && offset >= songHeaderHeight
        if isSongHeaderHidden != isHidden {
            isSongHeaderHidden = isHidden
            onSongHeaderHiddenChange(isHidden)
        }

        let isAtRest = abs(offset) <= 1
        if isSongHeaderAtRest != isAtRest {
            isSongHeaderAtRest = isAtRest
        }
    }


    // MARK: Reordering from the drag handle

    private struct QueueDrag {
        let item: QueueItem
        // Its place among the list's entries, how many of them it takes along (a header takes its
        // movements), and the height of them all.
        let at: Int
        let span: Int
        let height: CGFloat
        // half the height of the entry under the finger
        let probe: CGFloat
        let startTop: CGFloat
        let startOffset: CGFloat
        var translation: CGFloat = 0
        // where it would land: how many other entries end up above it
        var landing: Int
        var dropTop: CGFloat?
    }

    @State private var drag: QueueDrag?
    @State private var titleHeight: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var headHeight = QueueWorkHead.baseHeight

    private var runs: (heads: Set<Int>, grouped: Set<Int>) {
        let d = fresh
        if let made = d.runs { return made }
        let made = Track.workRuns(player.queue, current: player.currentIndex)
        d.runs = made
        return made
    }

    private var items: [QueueItem] {
        let d = fresh
        if let made = d.items { return made }
        let made = QueueItem.list(player.queue, current: player.currentIndex)
        d.items = made
        return made
    }

    // Space above a row that follows a work's movements without being one, so it doesn't read as part
    // of the work. A header brings its own space above it.
    private static let workGap: CGFloat = 14

    private func queueRow(_ entry: UpcomingQueueEntry, dimmed: Bool,
                          runs: (heads: Set<Int>, grouped: Set<Int>)) -> some View {
        let i = entry.queueIndex
        let current = player.currentIndex
        let head = runs.heads.contains(i) ? QueueItem.head(at: i, in: player.queue, current: current) : nil
        // Wrapped so the list can tell a row is one row without building it: scrolling to the current
        // track looks through every row before it, which froze a long queue when each had to be built.
        let row = NowPlayingQueueRow(
            entry: entry,
            dimmed: dimmed,
            gapAbove: QueueItem.endsWork(i, grouped: runs.grouped, current: current) ? Self.workGap : 0,
            head: head == nil ? nil : entry.song.work,
            grouped: runs.grouped.contains(i),
            headHidden: head.map(isDragged) ?? false,
            headOffset: head.map(shift(for:)) ?? 0,
            rowHidden: isDragged(.row(i)),
            rowOffset: shift(for: .row(i)),
            onHeadDrag: { top, dy in if let head { dragChanged(head, top: top, dy: dy) } },
            onDrag: { top, dy in dragChanged(.row(i), top: top, dy: dy) },
            onDrop: dropDragged,
            onMove: { to in player.moveQueueItem(from: i, to: to) },
            onRemove: { withAnimation(.smooth(duration: 0.28)) { player.removeQueueItem(at: i) } }
        )
        return VStack(spacing: 0) { row }
            .listRowInsets(.init())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private var draggedRow: some View {
        if let d = drag, player.queue.indices.contains(d.item.index) {
            VStack(spacing: 0) {
                if case .head(let first, let count) = d.item, let work = player.queue[first].work {
                    // a header is dragged with its movements under it
                    QueueWorkHead(work: work)
                    ForEach(first ..< min(first + count, player.queue.count), id: \.self) { i in
                        NowPlayingQueueRow(
                            entry: UpcomingQueueEntry(id: .init(songID: "dragged", occurrence: i), queueIndex: i, song: player.queue[i]),
                            dimmed: false, grouped: true
                        )
                    }
                } else {
                    NowPlayingQueueRow(
                        entry: UpcomingQueueEntry(id: .init(songID: "dragged", occurrence: 0), queueIndex: d.item.index,
                                                  song: player.queue[d.item.index]),
                        dimmed: false
                    )
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.thinMaterial)
                    .padding(.horizontal, -8)
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
            }
            .offset(y: d.dropTop ?? d.startTop + d.translation)
            .allowsHitTesting(false)
        }
    }

    // The current track's block: gap, header, mode controls and the Up Next title.
    private var middleHeight: CGFloat {
        (player.currentIndex > 0 ? 20 : 0) + 1 + (presentation == .portrait ? songHeaderHeight : 0) + 60 + titleHeight
    }

    private func height(_ item: QueueItem, _ grouped: Set<Int>) -> CGFloat {
        if item.isHead { return headHeight }
        // shortcut: a drag measures gaps as the queue stood when it began, so a drop can settle up to a gap off; recompute per landing if that shows
        return item.index == player.currentIndex ? middleHeight : rowHeight
            + (QueueItem.endsWork(item.index, grouped: grouped, current: player.currentIndex) ? Self.workGap : 0)
    }

    // Each entry's top in the list's content, from its height and those above it.
    private func tops(_ items: [QueueItem]) -> [CGFloat] {
        var top: CGFloat = 0
        let grouped = runs.grouped
        return items.map { item in
            defer { top += height(item, grouped) }
            return top
        }
    }

    private var middleShift: CGFloat { shift(for: .row(player.currentIndex)) }

    // Whether this entry is part of what is being dragged.
    private func isDragged(_ item: QueueItem) -> Bool {
        guard let d = drag, let p = items.firstIndex(of: item) else { return false }
        return p >= d.at && p < d.at + d.span
    }

    // Entries between the dragged block and where it would land step aside by its height.
    private func shift(for item: QueueItem) -> CGFloat {
        guard let d = drag, let p = items.firstIndex(of: item), p < d.at || p >= d.at + d.span else { return 0 }
        // its place among the entries that are not dragged
        let r = p < d.at ? p : p - d.span
        if d.landing > d.at, r >= d.at, r < d.landing { return -d.height }
        if d.landing < d.at, r >= d.landing, r < d.at { return d.height }
        return 0
    }

    // How many of the other entries the block is below. It passes an entry once its leading edge,
    // the top going up and the bottom going down, is half an entry past that entry's middle: for a
    // single row that is when their middles cross.
    private func landing(for d: QueueDrag) -> Int {
        let items = items
        let tops = tops(items)
        let grouped = runs.grouped
        guard tops.indices.contains(d.at) else { return d.at }
        let top = tops[d.at] + d.translation + scroll.offset - d.startOffset
        func passed(_ p: Int) -> Bool {
            let middle = tops[p] + height(items[p], grouped) / 2
            return p < d.at ? middle < top + d.probe : middle < top + d.height - d.probe
        }
        let work = player.queue.indices.contains(d.item.index) ? player.queue[d.item.index].work?.workhash : nil
        return items.indices.reduce(0) { n, p in
            guard p < d.at || p >= d.at + d.span else { return n }
            // Between another work's header and its first movement is the same queue position as above
            // the header, so the header is passed only together with that movement. A movement of the
            // same work can still be dropped under its own header, at the top of the work.
            if items[p].isHead, items.indices.contains(p + 1), !(p + 1 >= d.at && p + 1 < d.at + d.span),
               player.queue[items[p].index].work?.workhash != work {
                return passed(p + 1) ? n + 1 : n
            }
            return passed(p) ? n + 1 : n
        }
    }

    private func dragChanged(_ item: QueueItem, top: CGFloat, dy: CGFloat) {
        if drag == nil {
            guard let at = items.firstIndex(of: item), item.isHead || item.index != player.currentIndex else { return }
            let span = QueueItem.span(item)
            let block = items[at ..< min(at + span, items.count)]
            let grouped = runs.grouped
            drag = QueueDrag(item: item, at: at, span: block.count, height: block.reduce(0) { $0 + height($1, grouped) },
                             probe: height(item, grouped) / 2, startTop: top - scroll.listY, startOffset: scroll.offset, landing: at)
            scroll.followsCurrent = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            autoScroll()
        }
        guard drag?.dropTop == nil else { return }
        drag?.translation = dy
        updateLanding()
    }

    private func updateLanding() {
        guard let d = drag else { return }
        let f = landing(for: d)
        guard f != d.landing else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.smooth(duration: 0.2)) {
            drag?.landing = f
            refreshSongHeader()
        }
    }

    private func dropDragged() {
        guard var d = drag, d.dropTop == nil else { return }
        let items = items
        let tops = tops(items)
        guard tops.indices.contains(d.at) else { drag = nil; return }
        let f = d.landing
        // below the entries that end up above it
        var rest = items
        rest.removeSubrange(d.at ..< min(d.at + d.span, rest.count))
        let grouped = runs.grouped
        let finalTop = rest.prefix(f).reduce(0) { $0 + height($1, grouped) }
        d.dropTop = d.startTop + finalTop - tops[d.at] - (scroll.offset - d.startOffset)
        withAnimation(.smooth(duration: 0.2)) { drag = d }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            // animated: when the change is above the visible rows, the list keeps them in place and they slide back
            withAnimation(.smooth(duration: 0.25)) {
                if let m = QueueItem.move(items, at: d.at, landing: f, queueCount: player.queue.count) {
                    // one track at a time, each to before the same place: a work's movements keep their order
                    for k in 0 ..< m.count {
                        player.moveQueueItem(from: m.to > m.from ? m.from : m.from + k, to: m.to > m.from ? m.to : m.to + k)
                    }
                }
                drag = nil
                refreshSongHeader()
            }
        }
    }

    // Scrolls while the dragged track is held near the top or bottom edge.
    private func autoScroll() {
        Task { @MainActor in
            while let d = drag, d.dropTop == nil {
                if let sv = scroll.scrollView {
                    let center: CGFloat = d.startTop + d.translation + d.probe
                    let upper: CGFloat = (isSongHeaderHidden ? 60 : 0) + 50
                    let lower: CGFloat = visibleHeight - 50
                    var step: CGFloat = 0
                    if center < upper { step = -min(14, (upper - center) / 4 + 2) }
                    if center > lower { step = min(14, (center - lower) / 4 + 2) }
                    let minY: CGFloat = -sv.adjustedContentInset.top
                    let maxY: CGFloat = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
                    let y: CGFloat = min(max(sv.contentOffset.y + step, minY), maxY)
                    if y != sv.contentOffset.y {
                        sv.contentOffset.y = y
                        updateLanding()
                    }
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

// Watches a touch without ever claiming it or getting in another gesture's way.
private final class TouchFollower: UIGestureRecognizer {
    // how far the finger is from where it came down
    var moved: ((CGFloat) -> Void)?
    var ended: (() -> Void)?
    private var startY: CGFloat?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if startY == nil { startY = touches.first?.location(in: nil).y }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let startY, let touch = touches.first { moved?(touch.location(in: nil).y - startY) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish() }

    private func finish() {
        ended?()
        state = .failed
    }

    override func reset() { startY = nil }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

// The List's scroll view, for scrolling while a track is dragged.
// The List's scroll view, from behind the List: found before any of its rows are on screen.
private struct ListFinder: UIViewRepresentable {
    let known: Bool
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        guard !known else { return }
        DispatchQueue.main.async {
            // the nearest view above this one that has a list somewhere inside it
            var above = view.superview
            while let x = above {
                if let list = Self.list(in: x) { return found(list) }
                above = x.superview
            }
        }
    }

    private static func list(in view: UIView) -> UICollectionView? {
        if let list = view as? UICollectionView { return list }
        for sub in view.subviews { if let list = list(in: sub) { return list } }
        return nil
    }
}

private struct ScrollViewFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async {
            var v = view.superview
            while let x = v, !(x is UIScrollView) { v = x.superview }
            if let sv = v as? UIScrollView { found(sv) }
        }
    }
}

private struct NowPlayingQueueModeControls: View {
    @Environment(PlayerStore.self) private var player

    var body: some View {
        HStack(spacing: 14) {
            modeButton(
                systemImage: "shuffle",
                isSelected: player.isShuffled,
                accessibilityLabel:
                    player.isShuffled
                        ? "Turn off shuffle"
                        : "Turn on shuffle",
                action: toggleShuffle
            )

            modeButton(
                systemImage: player.repeatMode.systemImage,
                isSelected: player.repeatMode != .off,
                accessibilityLabel:
                    player.repeatMode.accessibilityTitle,
                action: cycleRepeatMode
            )
        }
        .disabled(player.isListenTogetherSessionActive)
        .accessibilityHint(
            player.isListenTogetherSessionActive
                ? ""
                : ""
        )
    }

    private func modeButton(
        systemImage: String,
        isSelected: Bool,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .contentTransition(
                    .symbolEffect(.replace.downUp.wholeSymbol)
                )
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .foregroundStyle(
                    isSelected
                        ? .black.opacity(0.62)
                        : .white.opacity(0.86)
                )
                .background(
                    .white.opacity(isSelected ? 0.7 : 0.12),
                    in: .rect(cornerRadius: 22)
                )
                .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggleShuffle() {
        withAnimation(.smooth(duration: 0.34)) {
            player.toggleShuffle()
        }
    }

    private func cycleRepeatMode() {
        withAnimation(.smooth(duration: 0.34)) {
            player.cycleRepeatMode()
        }
    }
}

private struct NowPlayingQueueRow: View {
    @Environment(PlayerStore.self) private var player

    let entry: UpcomingQueueEntry
    var dimmed = false
    var gapAbove: CGFloat = 0
    // the work to name above this row, the first of a run of its movements
    var head: QueueWork? = nil
    // under a work's header: the row names its performers, not the work again
    var grouped = false
    // The header and the row are separate entries to drag, as in the web client: each is hidden while
    // it is the one being dragged, and steps aside on its own while another is dragged past.
    var headHidden = false
    var headOffset: CGFloat = 0
    var rowHidden = false
    var rowOffset: CGFloat = 0
    var onHeadDrag: ((CGFloat, CGFloat) -> Void)?
    // top on screen, and how far the handle has been dragged
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onDrop: (() -> Void)?
    var onMove: ((Int) -> Void)?
    var onRemove: (() -> Void)?
    @State private var top: CGFloat = 0
    static let baseHeight: CGFloat = 56
    // fixed, so the page knows exactly how tall the tracks above the current one are
    @ScaledMetric(relativeTo: .body) private var height = baseHeight
    // matches TrackRow
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var detailSize: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        if let head {
            QueueWorkHead(work: head, onDrag: onHeadDrag, onDrop: onDrop)
                .opacity(headHidden ? 0 : dimmed ? 0.55 : 1)
                .offset(y: headOffset)
        }
        HStack(spacing: 0) {
        Button(action: play) {
            HStack(spacing: 12) {
                ArtworkImage(
                    url: entry.song.artworkURL,
                    cornerRadius: 6
                )
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.song.name)
                        .font(.system(size: titleSize))
                        .lineLimit(1)
                        .explicitBadge(entry.song.isExplicit)

                    Text(grouped ? entry.song.allArtists : entry.song.artistText)
                        .font(.system(size: detailSize))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }
            .frame(height: height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.55 : 1)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 44, height: height)
                .contentShape(.rect)
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .global).minY
                } action: { top = $0 }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { onDrag?(top, $0.translation.height) }
                        .onEnded { _ in onDrop?() }
                )
                .accessibilityHidden(true)
        }
        .pullActions(leading: removeAction, trailing: removeAction)
        .opacity(rowHidden ? 0 : 1)
        .offset(y: rowOffset)
        }
        .padding(.top, gapAbove)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if let onMove {
                if entry.queueIndex > 0 {
                    Button("Move Up") { onMove(entry.queueIndex - 1) }
                }
                if entry.queueIndex + 1 < player.queue.count {
                    Button("Move Down") { onMove(entry.queueIndex + 2) }
                }
            }
            if let onRemove {
                Button("Remove from Queue", action: onRemove)
            }
        }
        .listRowInsets(.init())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var removeAction: PullAction? {
        onRemove.map { PullAction(label: "Remove", icon: "trash", armedColor: .red, perform: $0) }
    }

    private func play() {
        Task {
            await player.playFromQueue(at: entry.queueIndex)
        }
    }
}

// A work's name above a run of its movements in the queue. Dragging it moves the whole work.
private struct QueueWorkHead: View {
    let work: QueueWork
    var onDrag: ((CGFloat, CGFloat) -> Void)?
    var onDrop: (() -> Void)?
    @State private var top: CGFloat = 0
    static let baseHeight: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var height = baseHeight
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var detailSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                if let composer = work.composer {
                    Text(composer)
                        .font(.system(size: detailSize, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
                Text(work.title)
                    .font(.system(size: titleSize, weight: .semibold))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.bottom, 4)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 44, height: height)
                .contentShape(.rect)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { onDrag?(top, $0.translation.height) }
                        .onEnded { _ in onDrop?() }
                )
                .accessibilityHidden(true)
        }
        .frame(height: height)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top = $0 }
    }
}

// The queue as its list lays it out, as in the web client: a work's header is an entry of its own,
// above the rows of its movements. `index` is the queue position of a row, or of a header's first movement.
enum QueueItem: Equatable {
    case head(Int, count: Int)
    case row(Int)

    var index: Int {
        switch self { case .head(let i, _), .row(let i): i }
    }

    var isHead: Bool {
        if case .head = self { true } else { false }
    }

    static func list(_ queue: [Track], current: Int) -> [QueueItem] {
        let heads = Track.workRuns(queue, current: current).heads
        var out: [QueueItem] = []
        for i in queue.indices {
            if heads.contains(i) { out.append(head(at: i, in: queue, current: current)) }
            out.append(.row(i))
        }
        return out
    }

    // The header of the work whose first movement is at `i`, counting the movements under it.
    static func head(at i: Int, in queue: [Track], current: Int) -> QueueItem {
        var n = 1
        while i + n < queue.count, i + n != current, queue[i + n].work?.workhash == queue[i].work?.workhash { n += 1 }
        return .head(i, count: n)
    }

    // Whether the row at `i` comes straight after a work's movements without being one itself.
    static func endsWork(_ i: Int, grouped: Set<Int>, current: Int) -> Bool {
        i != current && grouped.contains(i - 1) && !grouped.contains(i)
    }

    // How many of the list's entries are dragged with this one: a header takes its movements' rows.
    static func span(_ item: QueueItem) -> Int {
        if case .head(_, let n) = item { n + 1 } else { 1 }
    }

    // What dropping the entry at `at` does once `landing` of the entries not dragged are above it:
    // the tracks to move, and the queue position they go before, which is that of the entry now
    // below. Nil when nothing would change. A header takes its whole work.
    static func move(_ items: [QueueItem], at: Int, landing: Int, queueCount: Int) -> (from: Int, count: Int, to: Int)? {
        guard items.indices.contains(at) else { return nil }
        let item = items[at]
        var rest = items
        rest.removeSubrange(at ..< min(at + span(item), rest.count))
        let to = landing < rest.count ? rest[landing].index : queueCount
        var count = 1
        if case .head(_, let n) = item { count = n }
        guard to < item.index || to > item.index + count else { return nil }
        return (item.index, count, to)
    }
}

private struct UpcomingQueueEntry: Identifiable {
    struct ID: Hashable {
        let songID: String
        let occurrence: Int
    }

    let id: ID
    let queueIndex: Int
    let song: Song
}


