import Foundation

extension API {
    func recentlyAdded(_ limit: Int = 20) async throws -> [Album] {
        struct R: Decodable { let items: [Album] }
        return try await (get("/getall/albums", q: ["limit": "\(limit)", "sortby": "created_date", "reverse": "1"]) as R).items
    }

    func randomTracks(_ limit: Int = 1000) async throws -> [Track] {
        struct R: Decodable { let tracks: [Track] }
        return try await (get("/track/random", q: ["limit": "\(limit)"]) as R).tracks
    }

    func recentlyPlayed(_ limit: Int = 20) async throws -> [Album] {
        struct R: Decodable { let items: [Album] }
        return try await (get("/getall/albums", q: ["limit": "\(limit)", "sortby": "lastplayed", "reverse": "1"]) as R).items
    }

    func albums(start: Int = 0, limit: Int = 100) async throws -> AlbumsResponse {
        try await get("/getall/albums", q: ["start": "\(start)", "limit": "\(limit)", "sortby": "created_date", "reverse": "1"])
    }

    func artists(start: Int = 0, limit: Int = 100) async throws -> ArtistsResponse {
        try await get("/getall/artists", q: ["start": "\(start)", "limit": "\(limit)"])
    }

    // `limit` caps each "More from" row. With `classical_view` a classical album comes as works; any
    // other album comes back as it would without it.
    func album(_ hash: String) async throws -> AlbumDetail {
        struct B: Encodable { let albumhash: String; let limit = 12; let classical_view = true }
        return try await post("/album", body: B(albumhash: hash))
    }

    // Albums by artists similar to the given one, a random pick each time; empty when the server
    // hasn't found similar artists for it.
    func similarAlbums(artisthash: String, limit: Int = 12) async throws -> [Album] {
        try await get("/album/similar", q: ["artisthash": artisthash, "limit": "\(limit)"])
    }

    func albumTracks(_ hash: String) async throws -> [Track] {
        try Self.decodeAlbumTracks(try await getData("/album/\(hash)/tracks"))
    }

    static func decodeAlbumTracks(_ data: Data) throws -> [Track] {
        struct Wrapped: Decodable { let tracks: [Track] }
        if let tracks = try? JSONDecoder().decode([Track].self, from: data) { return tracks }
        return try JSONDecoder().decode(Wrapped.self, from: data).tracks
    }

    static let artistQuery = ["tracklimit": "5", "all": "true"]

    func artist(_ hash: String) async throws -> ArtistDetail {
        try await get("/artist/\(hash)", q: Self.artistQuery)
    }

    // A composer's or performer's works: all of them, or those `filter` leaves, a query key and its value.
    func personWorks(_ hash: String, filter: (key: String, slug: String)? = nil) async throws -> [WorkRow] {
        (try await get("/artist/\(hash)/works", q: filter.map { [$0.key: $0.slug] } ?? [:]) as PersonWorks).works
    }

    // The raw responses behind the artist screen, saved as-is for offline use.
    func artistSnapshot(_ hash: String) async throws -> (detail: Data, tracks: Data) {
        async let detail = getData("/artist/\(hash)", q: Self.artistQuery)
        async let tracks = getData("/artist/\(hash)/tracks")
        return try await (detail, tracks)
    }

    // A plain list for an artist. For a composer or performer the server sends their works instead,
    // and the tracks are those works' movements, in order, each with its work noted.
    func artistTracks(_ hash: String) async throws -> [Track] {
        struct ByWork: Decodable { let works: [ClassicalWork] }
        let data = try await getData("/artist/\(hash)/tracks")
        if let tracks = try? JSONDecoder().decode([Track].self, from: data) { return tracks }
        let works = try JSONDecoder().decode(ByWork.self, from: data).works
        return Track.stamped(works.flatMap(\.movements), with: works)
    }

    // The works these queued tracks are movements of, each with those tracks' movement titles.
    func queueWorks(_ trackhashes: [String]) async throws -> [ClassicalWork] {
        struct Body: Encodable { let trackhashes: [String] }
        struct Reply: Decodable { let works: [ClassicalWork] }
        return (try await post("/classical/queue-works", body: Body(trackhashes: trackhashes)) as Reply).works
    }

    func similarArtists(_ hash: String, limit: Int = 12) async throws -> [Artist] {
        try await get("/artist/\(hash)/similar", q: ["limit": "\(limit)"])
    }

    func playlists() async throws -> [Playlist] {
        struct RData: Decodable { let data: [Playlist] }
        struct RPlaylists: Decodable { let playlists: [Playlist] }
        struct RItems: Decodable { let items: [Playlist] }

        let body = try await API.shared.getData("/playlists")
        let dec = JSONDecoder()
        if let r = try? dec.decode(RData.self, from: body) { return r.data }
        if let r = try? dec.decode(RPlaylists.self, from: body) { return r.playlists }
        if let r = try? dec.decode(RItems.self, from: body) { return r.items }
        if let direct = try? dec.decode([Playlist].self, from: body) { return direct }
        return []
    }

    func playlist(_ id: String) async throws -> PlaylistDetail {
        try await get("/playlists/\(id)", q: ["limit": "500"])
    }

    func collection(_ id: Int) async throws -> CollectionDetail {
        try await get("/collections/\(id)")
    }

    func collectionTracks(_ id: Int) async throws -> [Track] {
        struct R: Decodable { let tracks: [Track] }
        let r: R = try await get("/collections/\(id)/tracks")
        return r.tracks
    }

    func addTrackToPlaylist(_ id: String, hash: String) async throws {
        struct B: Encodable { let itemhash: String; let itemtype = "tracks" }
        struct E: Decodable {}
        let _: E = try await post("/playlists/\(id)/add", body: B(itemhash: hash))
    }

    func createPlaylist(_ name: String) async throws -> Playlist {
        struct B: Encodable { let name: String }
        return try await post("/playlists/new", body: B(name: name))
    }

    func lyrics(hash: String, path: String) async throws -> LyricsResponse {
        struct B: Encodable { let trackhash: String; let filepath: String }
        return try await post("/lyrics", body: B(trackhash: hash, filepath: path))
    }

    func lyricsRaw(hash: String, path: String) async throws -> Data {
        struct B: Encodable { let trackhash: String; let filepath: String }
        var r = URLRequest(url: URL(string: base + "/lyrics")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(B(trackhash: hash, filepath: path))
        if let t = token { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await Net.session.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw APIError.server(h.statusCode) }
        return data
    }

    func fetchLyricsFromServer(hash: String, title: String, artist: String, album: String, path: String, wbw: Bool = false) async throws -> LyricsResponse {
        struct B: Encodable {
            let trackhash: String
            let title: String
            let artist: String
            let album: String
            let filepath: String
            let wbw: Bool
        }
        return try await post("/plugins/lyrics/search", body: B(trackhash: hash, title: title, artist: artist, album: album, filepath: path, wbw: wbw))
    }

    func search(_ q: String) async throws -> SearchResult {
        try await get("/search/top", q: ["q": q, "limit": "20", "classical": "true"])
    }

    // One kind of result on its own: "tracks", "movements" or "works".
    func searchItems<T: Decodable>(_ type: String, _ q: String) async throws -> [T] {
        (try await get("/search/", q: ["itemtype": type, "q": q, "start": "0", "limit": "30", "classical": "true"]) as SearchPage<T>).results
    }

    func albumColor(_ hash: String) async throws -> String? {
        (try await get("/colors/album/\(hash)") as ColorResponse).color
    }

    // `albumhash` is for a work: the album whose recording it was favorited from.
    func toggleFavorite(hash: String, type: String, add: Bool, albumhash: String? = nil) async throws {
        struct B: Encodable { let hash: String; let type: String; let albumhash: String? }
        struct E: Decodable {}
        let _: E = try await post(add ? "/favorites/add" : "/favorites/remove",
                                  body: B(hash: hash, type: type, albumhash: albumhash))
    }

    func work(_ route: WorkRoute) async throws -> WorkDetail {
        try await get("/classical/work/\(route.workhash)", q: route.albumhash.map { ["albumhash": $0] } ?? [:])
    }

    func checkFavorite(hash: String, type: String) async throws -> Bool {
        (try await get("/favorites/check", q: ["hash": hash, "type": type]) as FavoriteCheckResponse).is_favorite
    }

    func currentUser() async throws -> User {
        try await get("/auth/user")
    }

    func topTracks(_ period: String = "month", limit: Int = 25) async throws -> [Track] {
        struct R: Decodable { let tracks: [Track] }
        return try await (get("/logger/top-tracks", q: ["duration": period, "limit": "\(limit)"]) as R).tracks
    }

    func logPlay(hash: String, ts: Int, dur: Int, source: String) async throws {
        struct B: Encodable { let trackhash: String; let timestamp: Int; let duration: Int; let source: String }
        struct E: Decodable {}
        let _: E = try await post("/logger/track/log", body: B(trackhash: hash, timestamp: ts, duration: dur, source: source))
    }

    func favoritesSummary() async throws -> FavoritesSummary {
        // the recents come only from within these limits
        try await get("/favorites", q: ["track_limit": "15", "album_limit": "15", "artist_limit": "15"])
    }

    func favoriteTracks(start: Int = 0, limit: Int = 50) async throws -> FavoriteTracksPage {
        try await get("/favorites/tracks", q: ["start": "\(start)", "limit": "\(limit)"])
    }

    // Every favorite track, newest first: the server returns all of them for limit -1 from the start.
    func allFavoriteTracks() async throws -> [Track] {
        try await favoriteTracks(start: 0, limit: -1).tracks
    }

    func favoriteAlbums(start: Int = 0, limit: Int = 50) async throws -> FavoriteAlbumsPage {
        try await get("/favorites/albums", q: ["start": "\(start)", "limit": "\(limit)"])
    }

    func favoriteArtists(start: Int = 0, limit: Int = 50) async throws -> FavoriteArtistsPage {
        try await get("/favorites/artists", q: ["start": "\(start)", "limit": "\(limit)"])
    }

    func folder(_ path: String, limit: Int = 500) async throws -> FolderResponse {
        struct B: Encodable { let folder: String; let limit: Int; let start: Int; let tracks_only: Bool }
        return try await post("/folder", body: B(folder: path, limit: limit, start: 0, tracks_only: false))
    }

    func folderTracks(_ path: String) async throws -> [Track] {
        struct R: Decodable { let tracks: [Track] }
        return try await (get("/folder/tracks/all", q: ["path": path]) as R).tracks
    }

    struct MixContent: Decodable {
        let tracks: [Track]
        let saved: Bool?
    }

    func mixContent(id: String, sourcehash: String, ogSourcehash: String) async throws -> MixContent {
        try await get("/plugins/mixes/", q: [
            "mixid": id, "sourcehash": sourcehash, "og_sourcehash": ogSourcehash
        ])
    }

    func savedMixes() async throws -> [Mix] {
        try await get("/plugins/mixes/saved")
    }

    func toggleSavedMix(_ mix: Mix) async throws {
        struct B: Encodable { let type: String; let mixid: String; let sourcehash: String }
        struct R: Decodable {}
        let type = mix.extra.type ?? "artist"
        let _: R = try await post("/plugins/mixes/save", body: B(
            type: type, mixid: mix.id, sourcehash: type == "artist" ? mix.sourcehash : mix.ogSourcehash))
    }

    func homeData(limit: Int = 12) async throws -> Data {
        var c = URLComponents(string: base + "/nothome/")!
        c.queryItems = [URLQueryItem(name: "limit", value: "\(limit)")]
        var r = URLRequest(url: c.url!)
        if let t = token { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await Net.session.data(for: r)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw APIError.server(h.statusCode) }
        return data
    }

}

private struct SearchPage<T: Decodable>: Decodable { let results: [T] }
