import SwiftUI

struct AMLLDoc: Decodable {
    let type: String
    let Content: [Line]
    let SongWriters: [String]?
    let SyncedBy: String?
    let Provider: String?
    let CreditStyle: String?
    let Note: String?
    let Profiles: [Profile]?

    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case Content, SongWriters, SyncedBy, Provider, CreditStyle, Note, Profiles
    }

    struct Profile: Decodable { let Label: String; let Name: String; let Avatar: String?; let URL: String? }

    var spicyCredits: AMLLCredits.Spicy? {
        guard CreditStyle == "spicy" else { return nil }
        return .init(note: Note, profiles: (Profiles ?? []).map {
            .init(label: $0.Label, name: $0.Name, avatar: $0.Avatar.flatMap(Foundation.URL.init(string:)),
                  url: $0.URL.flatMap(Foundation.URL.init(string:)))
        })
    }

    struct Syl: Decodable { let Text: String; let StartTime: Double; let EndTime: Double; let IsPartOfWord: Bool }
    struct Vocal: Decodable { let StartTime: Double; let EndTime: Double; let Syllables: [Syl] }
    struct Line: Decodable {
        let Lead: Vocal
        let Background: [Vocal]?
        let OppositeAligned: Bool?
    }
}

// What the lyrics view shows under the last line.
struct AMLLCredits: Equatable {
    // Laid out like the Spicy Lyrics extension: provider, community note, then maker and uploader.
    struct Spicy: Equatable {
        var note: String?
        var profiles: [Profile]
    }
    struct Profile: Equatable {
        let label: String
        let name: String
        let avatar: URL?
        let url: URL?
    }

    var writers: String?
    var lines: [String] = []
    var spicy: Spicy?

    var isEmpty: Bool { writers == nil && lines.isEmpty && spicy == nil }
}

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

enum AMLLParser {
    private static func toWords(_ v: AMLLDoc.Vocal) -> [AMLLWord] {
        v.Syllables.map {
            AMLLWord(text: $0.Text + ($0.IsPartOfWord ? "" : " "),
                     start: $0.StartTime, end: max($0.EndTime, $0.StartTime))
        }
    }
    static func parse(_ doc: AMLLDoc) -> [AMLLLine] {
        doc.Content.compactMap { c in
            let words = toWords(c.Lead)
            guard !words.isEmpty else { return nil }
            let bg = (c.Background ?? []).flatMap(toWords)
            var line = AMLLLine(words: words, bg: bg, opposite: c.OppositeAligned ?? false)
            // Line-synced lyrics have no word durations, so the line lasts as long as the doc says.
            if words.allSatisfy({ $0.start == $0.end }), c.Lead.EndTime > c.Lead.StartTime {
                line.lineEnd = c.Lead.EndTime
            }
            return line
        }
    }
}

@MainActor
private final class InAppResult {
    var data: Data?
    var done = false
}

@MainActor
final class AMLLEngine: ObservableObject {
    @Published var lines: [AMLLLine] = []
    @Published var writers: [String] = []
    @Published var syncedBy: String?
    @Published var provider: String?
    @Published var spicyCredits: AMLLCredits.Spicy?
    private var pendingCredits: (writers: [String], syncedBy: String?, provider: String?)?

    struct Credits: Decodable { let SongWriters: [String]?; let SyncedBy: String?; let Provider: String? }
    @Published var state: State = .idle
    enum State { case idle, loading, ready, empty }

    private(set) var loadedID: String?
    private var loadTask: Task<Void, Never>?
    private var inAppTask: Task<Data?, Never>?
    private var isFallback = false
    private var fallbackSignature = ""
    private static var cache: [String: (lines: [AMLLLine], writers: [String], syncedBy: String?, provider: String?, spicy: AMLLCredits.Spicy?)] = [:]

    static var lyricsServer: String { lyricsServers.first ?? "" }

    static var lyricsServers: [String] {
        var out: [String] = []
        if let s = UserDefaults.standard.string(forKey: "lyricsServer"), !s.isEmpty { out.append(s) }
        if let s = UserDefaults.standard.string(forKey: "server"),
           var c = URLComponents(string: s), let host = c.host, host != "localhost", host != "127.0.0.1" {
            c.port = 3000; c.path = ""; c.query = nil
            if let u = c.string { out.append(u) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    // Stops any search in flight and forgets the loaded track, for when lyrics aren't on screen.
    func reset() {
        loadTask?.cancel(); loadTask = nil
        inAppTask?.cancel(); inAppTask = nil
        loadedID = nil
        isFallback = false
        lines = []
        state = .idle
    }

    func load(for track: Track) {
        if loadedID == track.id, state == .ready || state == .loading { return }
        loadTask?.cancel()
        inAppTask?.cancel()
        loadedID = track.id
        isFallback = false

        #if LRCLIB_ONLY
        // Test build: only LRCLIB's word syncs, nothing saved or cached, to see how they look.
        state = .loading; lines = []; writers = []; syncedBy = nil; provider = nil; spicyCredits = nil; pendingCredits = nil
        let lrclibID = track.id
        let lrclibInfo = LDDCLyrics.Track(title: track.title, artists: (track.artists ?? []).map(\.name),
                                          album: track.album, duration: track.duration)
        loadTask = Task { [weak self] in
            let data = await CommunityLyrics.lrclibWords(lrclibInfo)
            guard let self, !Task.isCancelled, self.loadedID == lrclibID else { return }
            guard let data, let doc = try? JSONDecoder().decode(AMLLDoc.self, from: data) else { self.state = .empty; return }
            let parsed = AMLLParser.parse(doc)
            guard !parsed.isEmpty else { self.state = .empty; return }
            self.show(doc, parsed, writers: [])
        }
        return
        #endif

        if let hit = Self.cache[track.id] {
            lines = hit.lines; writers = hit.writers; syncedBy = hit.syncedBy; provider = hit.provider
            spicyCredits = hit.spicy
            state = .ready
            return
        }
        state = .loading; lines = []; writers = []; syncedBy = nil; provider = nil; spicyCredits = nil; pendingCredits = nil

        // Lyrics saved on the phone show right away; the search below still runs and replaces them if they changed.
        let saved = Self.readSaved(track.id)
        if let saved, let doc = try? JSONDecoder().decode(AMLLDoc.self, from: saved) {
            let parsed = AMLLParser.parse(doc)
            if !parsed.isEmpty { show(doc, parsed, writers: doc.SongWriters ?? []) }
        }

        let urls: [URL] = Self.lyricsServers.compactMap { base in
            guard var c = URLComponents(string: base) else { return nil }
            c.path = "/api/lyrics/for"
            c.queryItems = [
                URLQueryItem(name: "title", value: track.title),
                URLQueryItem(name: "artist", value: track.artist),
            ]
            return c.url
        }
        let id = track.id

        let info = LDDCLyrics.Track(title: track.title, artists: (track.artists ?? []).map(\.name),
                                    album: track.album, duration: track.duration)
        let inApp = InAppResult()
        let inAppTask = Task {
            inApp.data = await LDDCLyrics.shared.syllableDoc(for: info)
            inApp.done = true
            return inApp.data
        }
        self.inAppTask = inAppTask

        loadTask = Task { [weak self] in
            // Lyrics synced on the local lyrics server come first, and aren't cached so edits show up.
            var localDoc: AMLLDoc?
            var docData: Data?
            if let data = await LocalLyrics.shared.syllableDoc(title: info.title, artists: info.artists) {
                localDoc = try? JSONDecoder().decode(AMLLDoc.self, from: data)
                if localDoc != nil { docData = data }
            }
            var result: (Data, URLResponse)?
            for attempt in 0..<(urls.isEmpty || localDoc != nil ? 0 : urls.count + 1) {
                let url = urls[attempt % urls.count]
                var req = URLRequest(url: url)
                req.timeoutInterval = 6
                do {
                    result = try await URLSession.shared.data(for: req)
                    break
                } catch {
                    print("⚠️ Lyrics-Server nicht erreichbar (\(attempt + 1)): \(error.localizedDescription)")
                    if Task.isCancelled { return }
                    if inApp.done, inApp.data != nil { break }
                    if attempt % urls.count == urls.count - 1 { try? await Task.sleep(for: .seconds(2)) }
                }
            }
            guard let self, !Task.isCancelled, self.loadedID == id else { return }
            if let (d, r) = result, (r as? HTTPURLResponse)?.statusCode == 200,
               let c = try? JSONDecoder().decode(Credits.self, from: d) {
                self.pendingCredits = (c.SongWriters ?? [], c.SyncedBy, c.Provider)
            }
            var doc: AMLLDoc? = localDoc
            if doc != nil {
                inAppTask.cancel()
            } else if let (data, resp) = result, (resp as? HTTPURLResponse)?.statusCode == 200,
               let d = try? JSONDecoder().decode(AMLLDoc.self, from: data), d.type == "Syllable" {
                doc = d
                docData = data
            } else if let data = await inAppTask.value,
                      let d = try? JSONDecoder().decode(AMLLDoc.self, from: data) {
                doc = d
                docData = data
                print("🎤 AMLL: Wort-Lyrics aus der App (\(d.Provider ?? "?"))")
            }
            guard !Task.isCancelled, self.loadedID == id else { return }
            // Offline or nothing found this time: the saved lyrics stay.
            if doc == nil, saved != nil, self.state == .ready { return }
            guard let doc else {
                if result == nil, !urls.isEmpty { self.loadedID = nil }
                self.state = .empty
                return
            }
            let parsed = AMLLParser.parse(doc)
            guard !parsed.isEmpty else { self.state = .empty; return }
            let writers = (doc.SongWriters ?? []).isEmpty ? (self.pendingCredits?.writers ?? []) : doc.SongWriters!
            if localDoc == nil, await LocalLyrics.shared.reachable {
                Self.cache[id] = (parsed, writers, doc.SyncedBy, doc.Provider, doc.spicyCredits)
            }
            if let docData {
                let toSave = Self.withWriters(docData, writers)
                // The same as what's on screen: keep it, so the view doesn't start over.
                if toSave == saved, self.state == .ready { return }
                Self.save(toSave, for: id)
            }
            self.show(doc, parsed, writers: writers)
            print("🎤 AMLL: \(parsed.count) Zeilen geladen")
        }
    }

    private func show(_ doc: AMLLDoc, _ parsed: [AMLLLine], writers: [String]) {
        lines = parsed
        self.writers = writers
        syncedBy = doc.SyncedBy
        provider = doc.Provider
        spicyCredits = doc.spicyCredits
        state = .ready
    }

    // The last lyrics found for each song, kept on the phone so they show at once and without a connection.
    private static let savedDir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("saved-lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static func savedURL(_ id: String) -> URL {
        let name = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
        return savedDir.appendingPathComponent(name + ".json")
    }

    private static func readSaved(_ id: String) -> Data? { try? Data(contentsOf: savedURL(id)) }

    private static func save(_ data: Data, for id: String) {
        try? data.write(to: savedURL(id), options: .atomic)
    }

    // Writers that came from the lyrics server's credits go into the saved copy, so they show offline too.
    // Keys are sorted so the same lyrics always give the same bytes to compare against.
    private static func withWriters(_ data: Data, _ writers: [String]) -> Data {
        guard var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return data }
        if !writers.isEmpty, (obj["SongWriters"] as? [String] ?? []).isEmpty { obj["SongWriters"] = writers }
        return (try? JSONSerialization.data(withJSONObject: obj, options: .sortedKeys)) ?? data
    }

    func useFallback(_ parsed: ParsedLyrics?, trackID: String) {
        guard state == .empty || isFallback, loadedID == nil || loadedID == trackID,
              let parsed, parsed.synced, !parsed.lines.isEmpty else { return }
        let src = parsed.lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        let signature = trackID + "|" + src.map { "\($0.time)|\($0.text)" }.joined(separator: "\n")
        if isFallback, signature == fallbackSignature { return }
        var out: [AMLLLine] = []
        for (i, l) in src.enumerated() {
            let next = i + 1 < src.count ? src[i + 1].time : l.time + 6
            let end = max(l.time + 0.5, next)
            let words: [AMLLWord]
            if let ws = l.words, !ws.isEmpty {
                words = ws.enumerated().map { j, w in
                    let wEnd = j + 1 < ws.count ? ws[j + 1].time : end
                    return AMLLWord(text: w.text + (w.hasSpace ? " " : ""), start: w.time, end: max(w.time, wEnd))
                }
            } else {
                let parts = l.text.split(separator: " ", omittingEmptySubsequences: true)
                words = parts.map { AMLLWord(text: $0 + " ", start: l.time, end: l.time) }
            }
            var line = AMLLLine(words: words, bg: [], opposite: false)
            if let last = line.words.last, last.end < end {
                line.words[line.words.count - 1] = AMLLWord(text: last.text, start: last.start, end: last.start == last.end ? last.end : end)
            }
            line.lineEnd = end
            out.append(line)
        }
        guard !out.isEmpty else { return }
        isFallback = true
        fallbackSignature = signature
        lines = out
        writers = pendingCredits?.writers ?? []
        syncedBy = pendingCredits?.syncedBy
        provider = pendingCredits?.provider
        spicyCredits = nil
        state = .ready
        print("🎤 AMLL: Zeilen-Lyrics der App als Ersatz (\(out.count) Zeilen)")
    }

    func activeIndex(at t: Double) -> Int {
        guard !lines.isEmpty else { return 0 }
        var idx = 0
        for (i, l) in lines.enumerated() where l.start <= t + 0.02 { idx = i }
        return idx
    }
}
