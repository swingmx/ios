import Testing
@testable import Swing_Music_Client

struct ShuffleToggleTests {
    private let base = ["a", "b", "c", "d", "e"].map { Fixtures.track($0) }
    private func hashes(_ tracks: [Track]) -> [String] { tracks.map(\.trackhash) }

    @Test func onThePlayingTrackMovesToTheTopAndEveryOtherTrackFollowsOnce() {
        let result = AudioPlayer.toggledShuffle(queue: base, index: 3, base: base, on: true)

        #expect(result.index == 0)
        #expect(result.queue.first?.trackhash == "d")
        #expect(hashes(result.queue).sorted() == ["a", "b", "c", "d", "e"])
    }

    @Test func offTheWholeQueueReturnsToItsOrderAndThePlayingTrackToItsPlace() {
        let shuffled = ["d", "b", "e", "a", "c"].map { Fixtures.track($0) }

        // "e" is playing, at index 2 of the shuffled queue
        let result = AudioPlayer.toggledShuffle(queue: shuffled, index: 2, base: base, on: false)

        #expect(hashes(result.queue) == ["a", "b", "c", "d", "e"])
        #expect(result.index == 4)
    }

    @Test func offTracksQueuedSinceGoLastAndRemovedOnesStayOut() {
        // "b" was removed and "x" queued while shuffled
        let shuffled = ["d", "e", "x", "a", "c"].map { Fixtures.track($0) }

        let result = AudioPlayer.toggledShuffle(queue: shuffled, index: 0, base: base, on: false)

        #expect(hashes(result.queue) == ["a", "c", "d", "e", "x"])
        #expect(result.index == 2)
    }

    @Test func offATrackQueuedTwiceIsRestoredTwice() {
        let twice = ["a", "b", "a"].map { Fixtures.track($0) }
        let shuffled = ["a", "a", "b"].map { Fixtures.track($0) }

        let result = AudioPlayer.toggledShuffle(queue: shuffled, index: 2, base: twice, on: false)

        #expect(hashes(result.queue) == ["a", "b", "a"])
        #expect(result.index == 1)
    }
}
