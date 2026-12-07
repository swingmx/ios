import Foundation

// Unison (community syncs from Better Lyrics), the AMLL TTML DB, lrc.red and LRCLIB's word syncs.
// None of them needs a key.
// Each returns a Syllable document for the lyrics view, or nil when it has nothing for the track.
enum CommunityLyrics {
    private static let userAgent = "SwingMusicClient/1.1 (+https://github.com/swingmx/ios)"

    fileprivate static func get(_ url: URL, json: Bool = false) async -> Data? {
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if json { req.setValue("application/json", forHTTPHeaderField: "Accept") }
        guard let (data, resp) = try? await LyricsHTTP.session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        return data
    }

    // Adds credit fields to a document made by TTMLParser.
    private static func credited(_ doc: Data?, _ extra: [String: Any]) -> Data? {
        guard let doc, var obj = try? JSONSerialization.jsonObject(with: doc) as? [String: Any] else { return nil }
        obj["SyncedBy"] = nil
        for (k, v) in extra { obj[k] = v }
        return try? JSONSerialization.data(withJSONObject: obj)
    }

    // MARK: Unison

    static func unison(_ t: LDDCLyrics.Track) async -> Data? {
        guard let artist = t.artists.first, !artist.isEmpty,
              var c = URLComponents(string: "https://unison.boidu.dev/lyrics") else { return nil }
        c.queryItems = [URLQueryItem(name: "song", value: t.title), URLQueryItem(name: "artist", value: artist)]
        if !t.album.isEmpty { c.queryItems?.append(URLQueryItem(name: "album", value: t.album)) }
        if t.duration > 0 { c.queryItems?.append(URLQueryItem(name: "duration", value: String(t.duration))) }
        guard let url = c.url, let data = await get(url, json: true),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["success"] as? Bool == true, let e = obj["data"] as? [String: Any],
              let text = e["lyrics"] as? String, !text.isEmpty else { return nil }
        // Unison answers with its closest song, so it is checked like any other search hit.
        let hit = LyricsCandidate(source: .unison, id: "\(e["id"] ?? "")", title: e["song"] as? String ?? "",
                                  artists: [e["artist"] as? String ?? ""], album: e["album"] as? String ?? "",
                                  durationMs: Int("\(e["duration"] ?? "")").map { $0 * 1000 } ?? 0)
        let q = LyricsMatcher.Query(title: t.title, artists: t.artists, album: t.album, durationMs: t.duration * 1000)
        guard LyricsMatcher.score(q, hit) != nil else { return nil }

        let submitter = (e["submitter"] as? [String: Any])?["displayName"] as? String
        var extra: [String: Any] = ["Provider": "Unison"]
        if let submitter, !submitter.isEmpty { extra["SyncedBy"] = "\(submitter) on Unison" }
        let doc: Data?
        if (e["format"] as? String)?.lowercased() == "ttml" {
            doc = TTMLParser.syllableJSON(Data(text.utf8), syncedBy: nil)
        } else if (e["syncType"] as? String)?.lowercased() == "plain" {
            return nil
        } else {
            doc = lrcDocument(text)
        }
        print("🤝 Unison: „\(hit.title)“ (\(e["syncType"] ?? "?"))")
        return credited(doc, extra)
    }

    // LRC, with <mm:ss.xx> word stamps when the line has them.
    private static func lrcDocument(_ lrc: String) -> Data? {
        let stamp = try! NSRegularExpression(pattern: #"[\[<](\d+):(\d+(?:\.\d+)?)[\]>]"#)
        func secs(_ m: NSTextCheckingResult, _ s: String) -> Double {
            let mm = Double(s[Range(m.range(at: 1), in: s)!]) ?? 0
            return mm * 60 + (Double(s[Range(m.range(at: 2), in: s)!]) ?? 0)
        }
        var lines: [(start: Double, words: [(String, Double, Double?)])] = []
        for raw in lrc.components(separatedBy: .newlines) {
            let ms = stamp.matches(in: raw, range: NSRange(raw.startIndex..., in: raw))
            guard let first = ms.first, first.range.location == 0 else { continue }
            let start = secs(first, raw)
            var words: [(String, Double, Double?)] = []
            for (i, m) in ms.enumerated() {
                let from = Range(m.range, in: raw)!.upperBound
                let to = i + 1 < ms.count ? Range(ms[i + 1].range, in: raw)!.lowerBound : raw.endIndex
                let piece = raw[from..<to].trimmingCharacters(in: .whitespaces)
                let at = secs(m, raw)
                let next = i + 1 < ms.count ? secs(ms[i + 1], raw) : nil
                if ms.count == 1 {
                    words += piece.split(separator: " ").map { (String($0), start, nil) }
                } else if !piece.isEmpty {
                    words.append((piece, at, next))
                }
            }
            if !words.isEmpty { lines.append((start, words)) }
        }
        guard !lines.isEmpty else { return nil }
        let content: [[String: Any]] = lines.enumerated().map { i, l in
            let next = i + 1 < lines.count ? lines[i + 1].start : l.start + 5
            let syl: [[String: Any]] = l.words.map { w in
                ["Text": w.0, "StartTime": w.1, "EndTime": max(w.2 ?? w.1, w.1), "IsPartOfWord": false]
            }
            return ["Lead": ["StartTime": l.start, "EndTime": max(next, l.start), "Syllables": syl],
                    "OppositeAligned": false]
        }
        return try? JSONSerialization.data(withJSONObject: ["Type": "Syllable", "Content": content])
    }

    // MARK: lrc.red

    // The document, and whether it is timed per word (otherwise per line).
    static func lrcRed(_ t: LDDCLyrics.Track) async -> (doc: Data, word: Bool)? {
        let q = LyricsMatcher.Query(title: t.title, artists: t.artists, album: t.album, durationMs: t.duration * 1000)
        var shaped = [("track", t.title)]
        if let a = t.artists.first { shaped.append(("artist", a)) }
        if t.duration > 0 { shaped.append(("duration", String(t.duration))) }
        let plain = [("q", "\(t.artists.first ?? "") - \(t.title)")]

        for params in [shaped, plain] {
            guard var c = URLComponents(string: "https://lrc.red/api/v1") else { return nil }
            c.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
            guard let url = c.url, let data = await get(url, json: true),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = obj["results"] as? [[String: Any]] else { continue }
            var best: (url: URL, score: Double, word: Bool, title: String)?
            for r in results {
                guard let s = r["lyricsUrl"] as? String, let u = URL(string: s), u.scheme == "https" else { continue }
                let c = LyricsCandidate(source: .lrcRed, id: r["id"] as? String ?? "", title: r["track_name"] as? String ?? "",
                                        artists: [r["artist_name"] as? String ?? ""], album: r["album_name"] as? String ?? "",
                                        durationMs: ((r["duration"] as? NSNumber)?.intValue ?? 0) * 1000)
                guard let score = LyricsMatcher.score(q, c) else { continue }
                let timing = (r["timing_type"] as? String)?.lowercased()
                // "none" is Apple's unsynced text: every line would start at 0.
                guard timing == "word" || timing == "line" else { continue }
                let word = timing == "word"
                // The same recording, word-timed files first.
                if best == nil || (word && !best!.word) || (word == best!.word && score > best!.score) {
                    best = (u, score, word, c.title)
                }
            }
            guard let best else { continue }
            guard let ttml = await get(best.url) else { return nil }
            print("🍎 lrc.red: „\(best.title)“ (\(best.word ? "Wort" : "Zeile"))")
            guard let doc = credited(TTMLParser.syllableJSON(ttml, syncedBy: nil), ["Provider": "Apple Music via lrc.red"])
            else { return nil }
            return (doc, best.word)
        }
        return nil
    }

    // MARK: LRCLIB word syncs

    // LRCLIB's word-timed lyrics ("lyricsfile", YAML). Its plain line syncs are left to the app's own
    // LRCLIB search, which runs when nothing word-timed turns up.
    static func lrclibWords(_ t: LDDCLyrics.Track) async -> Data? {
        guard let artist = t.artists.first, !artist.isEmpty,
              var c = URLComponents(string: "https://lrclib.net/api/get") else { return nil }
        c.queryItems = [URLQueryItem(name: "artist_name", value: artist), URLQueryItem(name: "track_name", value: t.title)]
        if !t.album.isEmpty { c.queryItems?.append(URLQueryItem(name: "album_name", value: t.album)) }
        if t.duration > 0 { c.queryItems?.append(URLQueryItem(name: "duration", value: String(t.duration))) }
        guard let url = c.url, let data = await get(url, json: true),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["hasWordSync"] as? Bool == true, let file = obj["lyricsfile"] as? String else { return nil }
        let hit = LyricsCandidate(source: .lrclib, id: "\(obj["id"] ?? "")", title: obj["trackName"] as? String ?? "",
                                  artists: [obj["artistName"] as? String ?? ""], album: obj["albumName"] as? String ?? "",
                                  durationMs: Int(((obj["duration"] as? NSNumber)?.doubleValue ?? 0) * 1000))
        let q = LyricsMatcher.Query(title: t.title, artists: t.artists, album: t.album, durationMs: t.duration * 1000)
        guard LyricsMatcher.score(q, hit) != nil, let doc = lyricsfileDocument(file) else { return nil }
        print("📜 LRCLIB: „\(hit.title)“ (Wort)")
        return credited(doc, ["Provider": "LRCLIB"])
    }

    // Reads the lines and words of a lyricsfile. Only the keys it needs are read; the format is a
    // fixed, shallow YAML, so a full YAML parser isn't needed.
    static func lyricsfileDocument(_ yaml: String) -> Data? {
        struct Word { var text = ""; var start = -1.0; var end: Double? }
        struct Line { var start = -1.0; var end: Double?; var words: [Word] = [] }
        var lines: [Line] = []
        var inLines = false, inWords = false

        func value(_ raw: Substring) -> String {
            let v = raw.trimmingCharacters(in: .whitespaces)
            if v.count >= 2, v.hasPrefix("'"), v.hasSuffix("'") {
                return String(v.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
            }
            if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\""),
               let s = try? JSONSerialization.jsonObject(with: Data("[\(v)]".utf8)) as? [String] {
                return s.first ?? ""
            }
            return v
        }
        for raw in yaml.components(separatedBy: .newlines) {
            let indent = raw.prefix { $0 == " " }.count
            var body = raw.drop { $0 == " " }
            if indent == 0, !body.hasPrefix("-") { inLines = body.hasPrefix("lines:"); inWords = false; continue }
            guard inLines else { continue }
            let item = body.hasPrefix("- ")
            if item { body = body.dropFirst(2) }
            guard let colon = body.firstIndex(of: ":") else { continue }
            let key = body[..<colon], val = body[body.index(after: colon)...]
            if indent == 0, item { lines.append(Line()); inWords = false }
            guard !lines.isEmpty else { continue }
            let level = item ? indent : indent - 2
            if level == 0 {
                switch key {
                case "start_ms": lines[lines.count - 1].start = (Double(value(val)) ?? -1000) / 1000
                case "end_ms": lines[lines.count - 1].end = Double(value(val)).map { $0 / 1000 }
                case "words": inWords = true
                case "text", "": break
                default: inWords = false
                }
            } else if inWords {
                if item { lines[lines.count - 1].words.append(Word()) }
                guard !lines[lines.count - 1].words.isEmpty else { continue }
                let w = lines[lines.count - 1].words.count - 1
                switch key {
                case "text": lines[lines.count - 1].words[w].text = value(val)
                case "start_ms": lines[lines.count - 1].words[w].start = (Double(value(val)) ?? -1000) / 1000
                case "end_ms": lines[lines.count - 1].words[w].end = Double(value(val)).map { $0 / 1000 }
                default: break
                }
            }
        }
        let timed = lines.filter { $0.start >= 0 && !$0.words.isEmpty && $0.words.allSatisfy { $0.start >= 0 } }
        guard !timed.isEmpty else { return nil }
        let content: [[String: Any]] = timed.enumerated().map { i, l in
            let lineEnd = l.end ?? (i + 1 < timed.count ? timed[i + 1].start : l.start + 5)
            let syl: [[String: Any]] = l.words.enumerated().map { j, w in
                let next = j + 1 < l.words.count ? l.words[j + 1].start : lineEnd
                let text = w.text.trimmingCharacters(in: .whitespaces)
                // A word without a trailing space runs into the next one (a split word).
                let joined = j + 1 < l.words.count && !w.text.hasSuffix(" ")
                return ["Text": text, "StartTime": w.start, "EndTime": max(w.end ?? next, w.start),
                        "IsPartOfWord": joined]
            }
            return ["Lead": ["StartTime": l.start, "EndTime": max(lineEnd, l.start), "Syllables": syl],
                    "OppositeAligned": false]
        }
        return try? JSONSerialization.data(withJSONObject: ["Type": "Syllable", "Content": content])
    }

    // MARK: AMLL TTML DB

    struct AMLLEntry: Codable {
        let names: [String]
        let artists: [String]
        let file: String
        let author: String?
    }

    fileprivate static let amllIndexURL = URL(string:
        "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/metadata/raw-lyrics-index.jsonl")!
    fileprivate static let amllIndexFile = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("amll-ttml-db-index.json")

    static func amllDB(_ t: LDDCLyrics.Track) async -> Data? {
        guard let index = await AMLLIndex.shared.entries() else { return nil }
        // The index lists every submission oldest first, so the newest version of a song wins.
        let hit = index.last { e in
            e.names.contains { LyricsMatcher.titleScore($0, t.title) >= 95 }
                && LyricsMatcher.artistScore(t.artists, e.artists) >= 70
        }
        guard let hit,
              let url = URL(string: "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/raw-lyrics/\(hit.file)"),
              let ttml = await get(url) else { return nil }
        print("🧩 AMLL TTML DB: „\(hit.names.first ?? "?")“ von @\(hit.author ?? "?")")
        var extra: [String: Any] = ["Provider": "AMLL TTML DB"]
        if let a = hit.author, !a.isEmpty { extra["SyncedBy"] = "@\(a) on AMLL TTML DB" }
        return credited(TTMLParser.syllableJSON(ttml, syncedBy: nil), extra)
    }

    // The index is about 1.6 MB, so it is kept on disk for a day.
    private actor AMLLIndex {
        static let shared = AMLLIndex()
        private var cached: [AMLLEntry]?
        private var loading: Task<[AMLLEntry]?, Never>?

        func entries() async -> [AMLLEntry]? {
            if let cached { return cached }
            if let loading { return await loading.value }
            let task = Task { await Self.load() }
            loading = task
            let result = await task.value
            loading = nil
            cached = result
            return result
        }

        private static func load() async -> [AMLLEntry]? {
            let file = CommunityLyrics.amllIndexFile
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
            let fresh = (attrs?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) < 24 * 3600 } ?? false
            if fresh, let d = try? Data(contentsOf: file), let e = try? JSONDecoder().decode([AMLLEntry].self, from: d) {
                return e
            }
            guard let raw = await CommunityLyrics.get(CommunityLyrics.amllIndexURL) else {
                // Offline: an old index is better than none.
                return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([AMLLEntry].self, from: $0) }
            }
            var out: [AMLLEntry] = []
            for line in raw.split(separator: UInt8(ascii: "\n")) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let file = obj["rawLyricFile"] as? String,
                      let meta = obj["metadata"] as? [[Any]] else { continue }
                var m: [String: [String]] = [:]
                for pair in meta where pair.count == 2 {
                    if let k = pair[0] as? String, let v = pair[1] as? [String] { m[k] = v }
                }
                guard let names = m["musicName"], !names.isEmpty else { continue }
                out.append(AMLLEntry(names: names, artists: m["artists"] ?? [], file: file,
                                     author: m["ttmlAuthorGithubLogin"]?.first))
            }
            if let d = try? JSONEncoder().encode(out) { try? d.write(to: file) }
            print("🧩 AMLL TTML DB: Index mit \(out.count) Einträgen geladen")
            return out
        }
    }
}
