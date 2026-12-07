import Foundation

// Word-synced TTML from Pauli's lyrics server, reached through music.niederle.io, which forwards
// /catalog.json and /ttml/ to it. Nothing is cached, so edits show up right away.
actor LocalLyrics {
    static let shared = LocalLyrics()

    private var base: String {
        UserDefaults.standard.string(forKey: "localLyricsServer").flatMap { $0.isEmpty ? nil : $0 }
            ?? "https://music.niederle.io"
    }

    private struct Profile: Decodable {
        let name: String
        let avatar: String?
        let url: String?
    }
    private struct Song: Decodable {
        let title: String
        let artist: String
        let track_ids: [String]?
        let ttml: String
        let profile: Profile?
        // Set for a sync made by someone else: shown instead of "Synced by" and the profile.
        let provider: String?
    }
    private struct Catalog: Decodable {
        let synced_by: String?
        let provider: String?
        let profile: Profile?
        let songs: [Song]
    }

    private var catalog: (value: Catalog, fetched: Date)?
    private var unreachableUntil = Date.distantPast

    // False when the last lookup failed, so other lyrics shouldn't be kept in place of these.
    private(set) var reachable = true

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    func syllableDoc(title: String, artists: [String], spotifyID: String? = nil) async -> Data? {
        guard let catalog = await loadCatalog() else { reachable = false; return nil }
        reachable = true
        let t = Self.norm(title), names = artists.map(Self.norm)
        let byArtist = catalog.songs.filter { s in
            let a = Self.norm(s.artist)
            return names.contains { $0 == a || $0.contains(a) || a.contains($0) }
        }
        // Exact title first, then one that only differs by tags like "- Bonus Track" or "(Remastered)".
        let song = catalog.songs.first { s in spotifyID.map { s.track_ids?.contains($0) == true } ?? false }
            ?? byArtist.first { Self.norm($0.title) == t }
            ?? byArtist.first { LyricsMatcher.titleScore($0.title, title) >= 95 }
        guard let song, let url = URL(string: base + song.ttml) else { return nil }
        guard let (data, resp) = try? await Self.session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { reachable = false; return nil }
        let by = (catalog.synced_by ?? "").replacingOccurrences(of: "Synced by ", with: "")
        guard let doc = TTMLParser.syllableJSON(data, syncedBy: by.isEmpty || song.provider != nil ? nil : by) else { return nil }
        if let provider = song.provider {
            guard var obj = try? JSONSerialization.jsonObject(with: doc) as? [String: Any] else { return doc }
            obj["CreditStyle"] = "spicy"
            obj["Provider"] = provider
            return (try? JSONSerialization.data(withJSONObject: obj)) ?? doc
        }
        print("🏠 Synced by Pauli: „\(song.title)“")
        // With a profile in the catalog the credits look like Spicy Lyrics': provider, then the maker.
        guard let profile = song.profile ?? catalog.profile,
              var obj = try? JSONSerialization.jsonObject(with: doc) as? [String: Any] else { return doc }
        var p: [String: Any] = ["Label": "Made by", "Name": profile.name]
        if let a = profile.avatar { p["Avatar"] = a }
        if let u = profile.url { p["URL"] = u }
        obj["CreditStyle"] = "spicy"
        obj["Provider"] = catalog.provider ?? "Swing Music Lyrics DB"
        obj["Profiles"] = [p]
        return (try? JSONSerialization.data(withJSONObject: obj)) ?? doc
    }

    private func loadCatalog() async -> Catalog? {
        if let catalog, Date().timeIntervalSince(catalog.fetched) < 30 { return catalog.value }
        guard Date() >= unreachableUntil, let url = URL(string: base + "/catalog.json") else { return catalog?.value }
        // One retry, since the first request after the phone wakes up often fails.
        var got = try? await Self.session.data(from: url)
        if got == nil { got = try? await Self.session.data(from: url) }
        guard let (data, _) = got,
              let c = try? JSONDecoder().decode(Catalog.self, from: data) else {
            unreachableUntil = Date().addingTimeInterval(10)
            print("🏠 Lyrics-Katalog nicht erreichbar")
            return catalog?.value
        }
        catalog = (c, Date())
        return c
    }

    private static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}

// Apple-style word TTML (<p> lines of <span> words, x-bg spans for background vocals, agent v2 for the
// second voice) to the app's Syllable format.
final class TTMLParser: NSObject, XMLParserDelegate {
    private struct Syl { var text: String; var start: Double; var end: Double; var partOfWord: Bool }
    private struct Line {
        var start = 0.0, end = 0.0; var opposite = false; var lead: [Syl] = []; var bg: [Syl] = []
        var text = ""; var lineOnly = false
    }

    private var lines: [Line] = []
    private var line: Line?
    private var bgDepth: Int?
    private var depth = 0
    private var wordStart: Double?, wordEnd = 0.0
    private var text = ""

    static func syllableJSON(_ data: Data, syncedBy: String?) -> Data? {
        let p = TTMLParser()
        let xml = XMLParser(data: data)
        xml.delegate = p
        guard xml.parse() else { return nil }
        let content: [[String: Any]] = p.lines.compactMap { l in
            guard let lead = vocal(l.lead, end: l.lineOnly ? l.end : nil) else { return nil }
            var entry: [String: Any] = ["Lead": lead, "OppositeAligned": l.opposite]
            if let bg = vocal(l.bg) { entry["Background"] = [bg] }
            return entry
        }
        guard !content.isEmpty else { return nil }
        var doc: [String: Any] = ["Type": "Syllable", "Content": content, "_source": "lyrics-local"]
        if let syncedBy { doc["SyncedBy"] = syncedBy }
        return try? JSONSerialization.data(withJSONObject: doc)
    }

    private static func vocal(_ s: [Syl], end: Double? = nil) -> [String: Any]? {
        guard let first = s.first, let last = s.last else { return nil }
        return ["StartTime": first.start, "EndTime": max(end ?? last.end, last.end), "Syllables": s.map {
            ["Text": $0.text, "StartTime": $0.start, "EndTime": $0.end, "IsPartOfWord": $0.partOfWord]
        }]
    }

    // "mm:ss.fff", "hh:mm:ss.fff" or "12.5s".
    private static func time(_ s: String?) -> Double? {
        guard var s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if s.hasSuffix("s") { s.removeLast(); return Double(s) }
        return s.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        depth += 1
        if name == "p" {
            line = Line(start: Self.time(a["begin"]) ?? 0, end: Self.time(a["end"]) ?? 0,
                        opposite: a["ttm:agent"] == "v2")
        } else if name == "span", line != nil {
            if a["ttm:role"] == "x-bg" {
                bgDepth = depth
            } else if let start = Self.time(a["begin"]) {
                closeWord(partOfWord: true)
                wordStart = start
                wordEnd = Self.time(a["end"]) ?? start
                text = ""
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) {
        guard line != nil else { return }
        if wordStart != nil {
            text += s
        } else {
            if bgDepth == nil { line?.text += s }
            if s.contains(where: \.isWhitespace) { markSpace() }
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1 }
        if name == "span" {
            if bgDepth == depth { closeWord(partOfWord: false); bgDepth = nil; return }
            finishWord()
        } else if name == "p" {
            closeWord(partOfWord: false)
            guard var l = line else { return }
            // Line-synced TTML has the text right in the <p>: every word starts with the line.
            if l.lead.isEmpty {
                l.lead = l.text.split(whereSeparator: \.isWhitespace).map {
                    Syl(text: String($0), start: l.start, end: l.start, partOfWord: false)
                }
                l.lineOnly = true
            }
            if let last = l.lead.indices.last { l.lead[last].partOfWord = false }
            if let last = l.bg.indices.last { l.bg[last].partOfWord = false }
            if !l.lead.isEmpty { lines.append(l) }
            line = nil
        }
    }

    // A word's span has closed; it is added once we know whether a space follows it.
    private var pending: Syl?
    private var pendingBG = false

    private func finishWord() {
        guard let start = wordStart else { return }
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let inBG = bgDepth != nil
        if inBG { t = t.trimmingCharacters(in: CharacterSet(charactersIn: "()")) }
        wordStart = nil
        guard !t.isEmpty else { return }
        closeWord(partOfWord: true)
        pending = Syl(text: t, start: start, end: max(wordEnd, start), partOfWord: true)
        pendingBG = inBG
        if text.last?.isWhitespace == true { markSpace() }
    }

    private func markSpace() { closeWord(partOfWord: false) }

    private func closeWord(partOfWord: Bool) {
        guard var s = pending else { return }
        s.partOfWord = partOfWord
        if pendingBG { line?.bg.append(s) } else { line?.lead.append(s) }
        pending = nil
    }
}
