import XCTest
@testable import Swing_Music_Client

@MainActor
final class LyricsWordFillTests: XCTestCase {
    private func lines(_ json: String) throws -> [AMLLLine] {
        UserDefaults.standard.set(true, forKey: preferWordByWordKey)
        let response = try JSONDecoder().decode(LyricsResponse.self, from: Data(json.utf8))
        let engine = AMLLEngine()
        engine.state = .empty
        engine.useFallback(parseLyrics(response), trackID: "a")
        return engine.lines
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: preferWordByWordKey)
    }

    func testAWordFillsUntilTheNextOneStartsAndTheLastUntilTheLineEnds() throws {
        let out = try lines("""
        {"synced": true, "lyrics": [
          {"time": 10000, "text": "There was distortion", "end": 12500, "words": [
            {"time": 10000, "text": "There "}, {"time": 10400, "text": "was "}, {"time": 11600, "text": "distortion"}]},
          {"time": 20000, "text": "next line", "words": [{"time": 20000, "text": "next "}, {"time": 20300, "text": "line"}]},
          {"time": 21500, "text": ""}
        ]}
        """)

        guard out.count == 2 else { return XCTFail("expected 2 lines, got \(out.count)") }
        XCTAssertEqual(out[0].words.map(\.start), [10, 10.4, 11.6])
        XCTAssertEqual(out[0].words.map(\.end), [10.4, 11.6, 12.5])
        // no end in the lyrics: one second, like the web client
        XCTAssertEqual(out[1].words.map(\.end), [20.3, 21.3])
    }

    func testTheLastWordNeverFillsPastTheNextLine() throws {
        let out = try lines("""
        {"synced": true, "lyrics": [
          {"time": 10000, "text": "la la", "words": [{"time": 10000, "text": "la "}, {"time": 10500, "text": "la"}]},
          {"time": 11000, "text": "la", "words": [{"time": 11000, "text": "la"}]}
        ]}
        """)

        XCTAssertEqual(out.first?.words.map(\.end), [10.5, 11])
    }
}
