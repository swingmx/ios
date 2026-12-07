import Foundation

// Word-synced lyrics from the Spicy Lyrics API (developers.spicylyrics.org).
// The API only takes Spotify track ids, so the track is matched on Spotify first.
// Keys come in at build time (SPICY_LYRICS_KEY, SPOTIFY_CLIENT_ID, SPOTIFY_CLIENT_SECRET) and never live in the repo.
actor SpicyLyrics {
    static let shared = SpicyLyrics()

    private static func info(_ key: String) -> String {
        let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
        return v.hasPrefix("$(") ? "" : v
    }
    private let apiKey = info("SpicyLyricsKey")
    private let spotifyID = info("SpotifyClientID")
    private let spotifySecret = info("SpotifyClientSecret")

    private var token: (value: String, expires: Date)?
    private var pausedUntil = Date.distantPast

    // A Syllable document for the lyrics view, or nil when Spicy Lyrics has nothing timed.
    func syllableDoc(for t: LDDCLyrics.Track) async -> Data? {
        guard !apiKey.isEmpty, !spotifyID.isEmpty, Date() >= pausedUntil else { return nil }
        guard let id = await spotifyTrackID(t) else {
            print("🌶️ Spicy: kein Spotify-Treffer für „\(t.title)“")
            return nil
        }
        var req = URLRequest(url: URL(string: "https://api.spicylyrics.org/v1/lyrics/\(id)")!)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await LyricsHTTP.session.data(for: req),
              let http = resp as? HTTPURLResponse else { return nil }
        if http.statusCode == 429 {
            let wait = Double(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
            pausedUntil = Date().addingTimeInterval(wait)
            return nil
        }
        guard http.statusCode == 200,
              let env = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = env["Body"] as? [String: Any] else {
            print("🌶️ Spicy: \(http.statusCode) für \(id)")
            return nil
        }
        print("🌶️ Spicy: \(body["Type"] ?? "?") von \(body["source"] ?? "?")")
        return Self.document(body)
    }

    // Converts the API body to the app's Syllable format, with attribution as the API requires.
    static func document(_ body: [String: Any]) -> Data? {
        let type = body["Type"] as? String
        var content: [[String: Any]] = []
        if type == "Syllable" {
            for line in body["Content"] as? [[String: Any]] ?? [] {
                guard let lead = vocal(line["Lead"]) else { continue }
                var entry: [String: Any] = ["Lead": lead, "OppositeAligned": line["OppositeAligned"] as? Bool ?? false]
                let bg = (line["Background"] as? [Any] ?? []).compactMap(vocal)
                if !bg.isEmpty { entry["Background"] = bg }
                content.append(entry)
            }
        } else if type == "Line" {
            // Line syncs have no word timings: every word starts with its line, so the view shows whole lines.
            for line in body["Content"] as? [[String: Any]] ?? [] {
                let start = num(line["StartTime"]), end = max(num(line["EndTime"]), start)
                let words = (line["Text"] as? String ?? "").split(separator: " ").map {
                    ["Text": String($0), "StartTime": start, "EndTime": start, "IsPartOfWord": false] as [String: Any]
                }
                guard !words.isEmpty else { continue }
                content.append(["Lead": ["StartTime": start, "EndTime": end, "Syllables": words],
                                "OppositeAligned": line["OppositeAligned"] as? Bool ?? false])
            }
        }
        guard !content.isEmpty else { return nil }

        var doc: [String: Any] = ["Type": "Syllable", "Content": content]
        if let w = body["SongWriters"] as? [String], !w.isEmpty { doc["SongWriters"] = w }
        // Credits are shown like the Spicy Lyrics extension does: provider, then for community syncs a
        // note and the maker and uploader with their picture, linking to their profile.
        doc["CreditStyle"] = "spicy"
        switch body["source"] as? String {
        case "spicy_lyrics":
            doc["Provider"] = "Spicy Lyrics"
            let att = body["UploadAttribution"] as? [String: Any]
            let maker = att?["Maker"] as? [String: Any], uploader = att?["Uploader"] as? [String: Any]
            var profiles: [[String: Any]] = []
            if let p = profile(maker, label: "Made by") { profiles.append(p) }
            if let p = profile(uploader, label: maker?["username"] != nil ? "Uploaded by" : "Made by") { profiles.append(p) }
            doc["Note"] = "These lyrics have been provided by our community"
            doc["Profiles"] = profiles
        case "apple_music": doc["Provider"] = "Apple Music via Spicy Lyrics"
        case "spotify": doc["Provider"] = "Spotify via Spicy Lyrics"
        default: doc["Provider"] = "Spicy Lyrics"
        }
        return try? JSONSerialization.data(withJSONObject: doc)
    }

    private static func profile(_ p: [String: Any]?, label: String) -> [String: Any]? {
        guard let p, let name = p["username"] as? String, !name.isEmpty else { return nil }
        var out: [String: Any] = ["Label": label, "Name": name]
        if let a = p["avatar"] as? String { out["Avatar"] = a }
        if let u = p["url"] as? String {
            out["URL"] = u
        } else if let id = p["id"] as? String, let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            out["URL"] = "https://spicylyrics.org/uid/\(enc)"
        }
        return out
    }

    private static func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? 0 }

    private static func vocal(_ v: Any?) -> [String: Any]? {
        guard let v = v as? [String: Any] else { return nil }
        let syl: [[String: Any]] = (v["Syllables"] as? [[String: Any]] ?? []).compactMap { s in
            guard let text = s["Text"] as? String else { return nil }
            let start = num(s["StartTime"])
            return ["Text": text, "StartTime": start, "EndTime": max(num(s["EndTime"]), start),
                    "IsPartOfWord": s["IsPartOfWord"] as? Bool ?? false]
        }
        guard let first = syl.first, let last = syl.last else { return nil }
        return ["StartTime": v["StartTime"] ?? first["StartTime"]!, "EndTime": v["EndTime"] ?? last["EndTime"]!,
                "Syllables": syl]
    }

    // MARK: Spotify matching

    private static let idsKey = "spicySpotifyIDs"

    private func spotifyTrackID(_ t: LDDCLyrics.Track) async -> String? {
        let cacheKey = "\(t.title.lowercased())|\(t.artists.first?.lowercased() ?? "")|\(t.duration)"
        var known = UserDefaults.standard.dictionary(forKey: Self.idsKey) as? [String: String] ?? [:]
        if let hit = known[cacheKey] { return hit }

        let q = LyricsMatcher.Query(title: t.title, artists: t.artists, album: t.album, durationMs: t.duration * 1000)
        var best: (id: String, score: Double)?
        for query in ["track:\(t.title) artist:\(t.artists.first ?? "")", "\(t.artists.first ?? "") \(t.title)"] {
            for item in await search(query) {
                let c = LyricsCandidate(source: .spotify, id: item.id, title: item.name, artists: item.artists,
                                        album: item.album, durationMs: item.durationMs)
                if let s = LyricsMatcher.score(q, c), s > (best?.score ?? -1) { best = (item.id, s) }
            }
            if best != nil { break }
        }
        guard let best else { return nil }
        known[cacheKey] = best.id
        UserDefaults.standard.set(known, forKey: Self.idsKey)
        return best.id
    }

    private struct Item { let id, name, album: String; let artists: [String]; let durationMs: Int }

    private func search(_ query: String) async -> [Item] {
        guard let token = await accessToken(),
              var c = URLComponents(string: "https://api.spotify.com/v1/search") else { return [] }
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "type", value: "track"),
                        URLQueryItem(name: "limit", value: "10")]
        var req = URLRequest(url: c.url!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let json = try? await LyricsHTTP.json(req),
              let items = (json["tracks"] as? [String: Any])?["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { i in
            guard let id = i["id"] as? String, let name = i["name"] as? String else { return nil }
            return Item(id: id, name: name,
                        album: (i["album"] as? [String: Any])?["name"] as? String ?? "",
                        artists: (i["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String },
                        durationMs: (i["duration_ms"] as? NSNumber)?.intValue ?? 0)
        }
    }

    private func accessToken() async -> String? {
        if let token, token.expires > Date() { return token.value }
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let basic = Data("\(spotifyID):\(spotifySecret)".utf8).base64EncodedString()
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        req.httpBody = Data("grant_type=client_credentials".utf8)
        guard let json = try? await LyricsHTTP.json(req), let value = json["access_token"] as? String else {
            print("🌶️ Spicy: Spotify-Token fehlgeschlagen")
            return nil
        }
        let ttl = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        token = (value, Date().addingTimeInterval(ttl - 60))
        return value
    }
}
