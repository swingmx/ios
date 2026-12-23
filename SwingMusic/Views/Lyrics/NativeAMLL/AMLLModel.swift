import SwiftUI

struct AMLLWord: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let start: Double
    let end: Double
    var dur: Double { max(0.08, end - start) }
    static func == (a: AMLLWord, b: AMLLWord) -> Bool { a.id == b.id }
}

struct AMLLLine: Identifiable, Equatable {
    let id = UUID()
    var words: [AMLLWord]
    var bg: [AMLLWord]
    var opposite: Bool
    var lineEnd: Double? = nil
    var start: Double { words.first?.start ?? 0 }
    var end: Double { lineEnd ?? Swift.max(words.last?.end ?? 0, bg.last?.end ?? 0) }
    static func == (a: AMLLLine, b: AMLLLine) -> Bool { a.id == b.id }
}

@MainActor
final class AMLLEngine: ObservableObject {
    @Published var lines: [AMLLLine] = []
    @Published var writers: [String] = []
    @Published var syncedBy: String?
    @Published var provider: String?
    @Published var state: State = .idle
    enum State { case idle, loading, ready, empty }

    private(set) var loadedID: String?
    private(set) var isFallback = false
    private var fallbackSignature = ""

    // Forgets the loaded track, for when lyrics aren't on screen.
    func reset() {
        loadedID = nil
        isFallback = false
        lines = []
        state = .idle
    }

    // Lyrics come from the server through AppState; `.empty` asks the view to load them.
    func load(for track: Track) {
        if loadedID == track.id, state == .ready { return }
        loadedID = track.id
        isFallback = false
        lines = []
        state = .empty
    }

    func useFallback(_ parsed: ParsedLyrics?, trackID: String) {
        guard state == .empty || isFallback, loadedID == nil || loadedID == trackID,
              let parsed, parsed.synced, !parsed.lines.isEmpty else { return }
        let src = parsed.lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        // The words count too: word-by-word timing arrives after the line timing, same lines.
        let signature = trackID + "|" + src.map { "\($0.time)|\($0.text)|\($0.words?.count ?? 0)" }.joined(separator: "\n")
        if isFallback, signature == fallbackSignature { return }
        var out: [AMLLLine] = []
        for (i, l) in src.enumerated() {
            let next = i + 1 < src.count ? src[i + 1].time : l.time + 6
            let end = max(l.time + 0.5, next)
            let words: [AMLLWord]
            if let ws = l.words, !ws.isEmpty {
                words = ws.enumerated().map { j, w in
                    // a word fills until the next one starts; the last one until the line's own end
                    let wEnd = j + 1 < ws.count ? ws[j + 1].time : min(end, l.end ?? w.time + 1)
                    return AMLLWord(text: w.text + (w.hasSpace ? " " : ""), start: w.time, end: max(w.time, wEnd))
                }
            } else {
                let parts = l.text.split(separator: " ", omittingEmptySubsequences: true)
                words = parts.map { AMLLWord(text: $0 + " ", start: l.time, end: l.time) }
            }
            var line = AMLLLine(words: words, bg: [], opposite: false)
            line.lineEnd = end
            out.append(line)
        }
        guard !out.isEmpty else { return }
        isFallback = true
        fallbackSignature = signature
        lines = out
        writers = []
        syncedBy = nil
        provider = nil
        state = .ready
        let timed = src.filter { $0.words?.isEmpty == false }.count
        print("🎤 AMLL: Lyrics der App (\(out.count) Zeilen, \(timed) Wort für Wort)")
    }

    func activeIndex(at t: Double) -> Int {
        guard !lines.isEmpty else { return 0 }
        var idx = 0
        for (i, l) in lines.enumerated() where l.start <= t + 0.02 { idx = i }
        return idx
    }
}
