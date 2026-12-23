import Foundation

struct Track: Codable, Identifiable, Equatable, Hashable {
    let trackhash: String
    let title: String
    let album: String
    let albumhash: String
    let duration: Int
    let filepath: String
    let image: String
    let trackno: Int?
    let disc: Int?
    let date: Int?
    let bitrate: Int?
    let genres: [Genre]?
    let artists: [TrackArtist]?
    let albumartists: [TrackArtist]?
    let artisthashes: [String]?
    let color: String?
    let blurhash: String?
    let explicit: Bool?
    // As of when the track was fetched; AppState.isTrackFavorite also accounts for later changes.
    let isFavorite: Bool?
    // A movement's name within its work ("II. Largo"), sent with a classical album's works.
    let movementTitle: String?
    // The same in two parts ("II" and "Largo"), sent with a work's recording.
    let movementNumber: String?
    let movementName: String?
    let isClassical: Bool?
    // The work this movement belongs to, added once the track is queued (see AudioPlayer.indexWorks).
    var work: QueueWork? = nil
    // How search labels a classical track: as a movement of its work.
    var classical: SearchMovement? = nil

    var isExplicit: Bool { explicit == true }
    var artist: String { artists?.first?.name ?? "Unknown Artist" }
    var artisthash: String { artisthashes?.first ?? artists?.first?.artisthash ?? "" }
    var allArtists: String {
        let names = (artists ?? []).map { $0.name }
        return names.isEmpty ? "Unknown Artist" : names.joined(separator: ", ")
    }

    var id: String { trackhash }
    static func == (lhs: Track, rhs: Track) -> Bool { lhs.trackhash == rhs.trackhash }
    func hash(into hasher: inout Hasher) { hasher.combine(trackhash) }

    enum CodingKeys: String, CodingKey {
        case trackhash, title, album, albumhash, duration, filepath, image
        case trackno = "track"
        case disc, date, bitrate, genres, artists, albumartists, artisthashes, color, blurhash, explicit
        case isFavorite = "is_favorite"
        case movementTitle = "movement_title"
        case movementNumber = "movement_number"
        case movementName = "movement_name"
        case isClassical = "is_classical"
        case work = "queue_work"
        case classical, extra
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trackhash = (try? c.decode(String.self, forKey: .trackhash)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        album = (try? c.decode(String.self, forKey: .album)) ?? ""
        albumhash = (try? c.decode(String.self, forKey: .albumhash)) ?? ""
        duration = (try? c.decode(Int.self, forKey: .duration)) ?? 0
        filepath = (try? c.decode(String.self, forKey: .filepath)) ?? ""
        image = (try? c.decode(String.self, forKey: .image)) ?? ""
        trackno = try? c.decode(Int.self, forKey: .trackno)
        disc = try? c.decode(Int.self, forKey: .disc)
        date = try? c.decode(Int.self, forKey: .date)
        bitrate = try? c.decode(Int.self, forKey: .bitrate)
        genres = try? c.decode([Genre].self, forKey: .genres)
        let rawArtists = try? c.decode([TrackArtist].self, forKey: .artists)
        let combined = TrackArtist.combinedEntries(in: rawArtists ?? [])
        artists = rawArtists?.filter { !combined.contains($0.artisthash) }
        albumartists = try? c.decode([TrackArtist].self, forKey: .albumartists)
        artisthashes = (try? c.decode([String].self, forKey: .artisthashes))?.filter { !combined.contains($0) }
        color = try? c.decode(String.self, forKey: .color)
        blurhash = try? c.decode(String.self, forKey: .blurhash)
        var ex: Bool?
        if let b = try? c.decode(Bool.self, forKey: .explicit) { ex = b }
        else if let i = try? c.decode(Int.self, forKey: .explicit) { ex = i != 0 }
        else if let s = try? c.decode(String.self, forKey: .explicit) {
            ex = ["1", "true", "yes", "explicit"].contains(s.lowercased())
        }
        if ex != true, let extra = try? c.decode(ExtraTags.self, forKey: .extra), extra.isExplicit {
            ex = true
        }
        explicit = ex
        isFavorite = try? c.decode(Bool.self, forKey: .isFavorite)
        movementTitle = try? c.decode(String.self, forKey: .movementTitle)
        movementNumber = try? c.decode(String.self, forKey: .movementNumber)
        movementName = try? c.decode(String.self, forKey: .movementName)
        isClassical = try? c.decode(Bool.self, forKey: .isClassical)
        work = try? c.decode(QueueWork.self, forKey: .work)
        classical = try? c.decode(SearchMovement.self, forKey: .classical)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(trackhash, forKey: .trackhash)
        try c.encode(title, forKey: .title)
        try c.encode(album, forKey: .album)
        try c.encode(albumhash, forKey: .albumhash)
        try c.encode(duration, forKey: .duration)
        try c.encode(filepath, forKey: .filepath)
        try c.encode(image, forKey: .image)
        try c.encodeIfPresent(trackno, forKey: .trackno)
        try c.encodeIfPresent(disc, forKey: .disc)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(bitrate, forKey: .bitrate)
        try c.encodeIfPresent(genres, forKey: .genres)
        try c.encodeIfPresent(artists, forKey: .artists)
        try c.encodeIfPresent(albumartists, forKey: .albumartists)
        try c.encodeIfPresent(artisthashes, forKey: .artisthashes)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(blurhash, forKey: .blurhash)
        try c.encodeIfPresent(explicit, forKey: .explicit)
        try c.encodeIfPresent(isFavorite, forKey: .isFavorite)
        try c.encodeIfPresent(movementTitle, forKey: .movementTitle)
        try c.encodeIfPresent(movementNumber, forKey: .movementNumber)
        try c.encodeIfPresent(movementName, forKey: .movementName)
        try c.encodeIfPresent(isClassical, forKey: .isClassical)
        try c.encodeIfPresent(work, forKey: .work)
    }
}

// The work a queued movement belongs to, as the queue and Now Playing name it.
struct QueueWork: Codable {
    let workhash: String
    let name: String
    var nickname: String? = nil
    var catalogue: String? = nil
    var composer: String? = nil
    var composerHash: String? = nil
    var movementTitle: String? = nil
    var movementName: String? = nil

    // "Symphony No. 3 “Eroica”", or with its catalogue number when it has no nickname.
    var title: String {
        nickname.map { "\(name) “\($0)”" } ?? [name, catalogue].compactMap { $0 }.joined(separator: ", ")
    }
}

extension Track {
    // A queued movement's two lines, by the web client's rule: its name, then its composer's surname
    // and its work. A movement that is the whole work takes the work as its name.
    var workLines: (title: String, detail: String)? {
        guard let work else { return nil }
        let workName = work.title
        let movement = work.movementTitle ?? ""
        let whole = isWholeWork
        let name = whole ? workName : (work.movementName ?? movement)
        let detail = [work.composer.map(Track.surname), whole ? nil : workName].compactMap { $0 }
        return (name.isEmpty ? title : name, detail.isEmpty ? allArtists : detail.joined(separator: " · "))
    }

    // A track that is its whole work, not one movement of it: its movement title reads the same as
    // the work's name without case, accents or punctuation ("Fur Elise" and "Für Elise").
    var isWholeWork: Bool {
        func key(_ text: String) -> String {
            String(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber })
        }
        guard let work, let movement = work.movementTitle, !movement.isEmpty else { return false }
        return key(movement) == key(work.name)
    }

    // "Ludwig van Beethoven" → "Beethoven", "Johann Strauss Jr" → "Strauss Jr".
    static func surname(_ name: String) -> String {
        let words = name.replacingOccurrences(of: ",", with: " ").split(separator: " ")
        var end = words.count
        while end > 1, ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv"].contains(words[end - 1].lowercased()) { end -= 1 }
        return words.suffix(from: max(end - 1, 0)).joined(separator: " ")
    }

    // These tracks with the works they are movements of noted on them.
    static func stamped(_ tracks: [Track], with works: [ClassicalWork]) -> [Track] {
        var byTrack = [String: QueueWork]()
        for work in works {
            guard let workhash = work.workhash else { continue }
            for m in work.movements {
                byTrack[m.trackhash] = QueueWork(
                    workhash: workhash, name: work.name, nickname: work.nickname ?? work.subtitle,
                    catalogue: work.catalogueIds?.first?.name, composer: work.composer,
                    composerHash: work.composerHash, movementTitle: m.movementTitle, movementName: m.movementName)
            }
        }
        return tracks.map { track in
            guard let work = byTrack[track.trackhash] else { return track }
            var track = track
            track.work = work
            return track
        }
    }

    // Where the queue shows a work's header, as the web client does: above every run of its movements,
    // even a run of one, so a movement moved away from its work takes a header of its own with it.
    // Two runs have none: one that carries on from the playing track, since Now Playing already names
    // the work, and a single track that is its whole work, whose row is named as the work.
    // `grouped` are the movements under a header or carrying on from the playing track, whose rows
    // then leave the work out.
    static func workRuns(_ queue: [Track], current: Int) -> (heads: Set<Int>, grouped: Set<Int>) {
        var heads = Set<Int>(), grouped = Set<Int>()
        func hash(_ i: Int) -> String? { queue.indices.contains(i) ? queue[i].work?.workhash : nil }
        for i in queue.indices where i != current {
            guard let work = hash(i) else { continue }
            let alone = work != hash(i - 1) && (work != hash(i + 1) || i + 1 == current)
            if alone, queue[i].isWholeWork { continue }
            grouped.insert(i)
            if work != hash(i - 1) { heads.insert(i) }
        }
        return (heads, grouped)
    }

    // The same tracks with their works in a new order: each work's movements stay together, in order.
    static func shufflingWorks(_ tracks: [Track]) -> [Track] {
        var runs: [[Track]] = []
        for track in tracks {
            if let hash = track.work?.workhash, runs.last?.last?.work?.workhash == hash {
                runs[runs.count - 1].append(track)
            } else {
                runs.append([track])
            }
        }
        return runs.shuffled().flatMap { $0 }
    }
}

private struct ExtraTags: Decodable {
    let isExplicit: Bool

    private struct Key: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func value(_ k: Key) -> String? {
            if let a = try? c.decode([String].self, forKey: k) { return a.first }
            if let s = try? c.decode(String.self, forKey: k) { return s }
            if let i = try? c.decode(Int.self, forKey: k) { return String(i) }
            if let b = try? c.decode(Bool.self, forKey: k) { return b ? "1" : "0" }
            return nil
        }
        var explicit = false
        for k in c.allKeys {
            let name = k.stringValue.lowercased()
            guard let v = value(k)?.trimmingCharacters(in: .whitespaces).lowercased() else { continue }
            switch name {
            case "itunesadvisory", "advisory", "rtng", "contentrating":
                if v == "1" || v == "4" || v == "explicit" { explicit = true }
            case "explicit", "explicit_lyrics", "parental_advisory":
                if ["1", "true", "yes", "explicit"].contains(v) { explicit = true }
            default:
                break
            }
        }
        isExplicit = explicit
    }
}

struct Genre: Codable, Hashable {
    let name: String
    let genrehash: String
}

struct TrackArtist: Codable, Hashable {
    let name: String
    let artisthash: String

    // Hashes of entries like "Charli xcx feat. Lizzo" whose every part is already its own entry
    // ("Charli xcx", "Lizzo"): the server lists the whole tag as one more artist, which only repeats them.
    static func combinedEntries(in artists: [TrackArtist]) -> Set<String> {
        guard artists.count > 2 else { return [] }
        let names = Set(artists.map { $0.name.lowercased().trimmingCharacters(in: .whitespaces) })
        let separators = try! NSRegularExpression(
            pattern: #"\s+(?:feat\.?|ft\.?|featuring|with|x|&|and)\s+|\s*[,;/]\s*"#, options: .caseInsensitive)
        var out: Set<String> = []
        for a in artists {
            let n = a.name.lowercased()
            let marked = separators.stringByReplacingMatches(in: n, range: NSRange(n.startIndex..., in: n), withTemplate: "\u{1}")
            let parts = marked.split(separator: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if parts.count > 1, parts.allSatisfy(names.contains) { out.insert(a.artisthash) }
        }
        return out
    }
}

struct Album: Codable, Identifiable, Hashable {
    let albumhash: String
    let title: String
    let image: String
    let date: Int?
    let duration: Int?
    let trackcount: Int?
    let albumartists: [TrackArtist]?
    let color: String?
    let blurhash: String?
    let copyright: String?
    // Sent with an album's own page; absent on cards.
    var isFavorite: Bool? = nil
    // The editions the full title names ("deluxe", "remaster", …). The server takes them out of the
    // title, so this is the only thing telling two editions of an album apart. Absent on older servers.
    var versions: [String]? = nil

    enum CodingKeys: String, CodingKey {
        case albumhash, title, image, date, duration, trackcount, albumartists, color, blurhash, copyright
        case isFavorite = "is_favorite"
        case versions
    }

    var artist: String { albumartists?.first?.name ?? "Unknown Artist" }
    var artisthash: String { albumartists?.first?.artisthash ?? "" }

    var id: String { albumhash }
    static func == (lhs: Album, rhs: Album) -> Bool { lhs.albumhash == rhs.albumhash }
    func hash(into hasher: inout Hasher) { hasher.combine(albumhash) }
}

struct Artist: Codable, Identifiable, Hashable {
    let artisthash: String
    let name: String
    let image: String
    let trackcount: Int?
    let albumcount: Int?
    let duration: Int?
    let genres: [Genre]?
    let color: String?
    // Sent with an artist's own page; absent on cards.
    var isFavorite: Bool? = nil
    // The stylized name shown on the artist's own page; absent on cards.
    var displayName: String? = nil

    enum CodingKeys: String, CodingKey {
        case artisthash, name, image, trackcount, albumcount, duration, genres, color
        case isFavorite = "is_favorite"
        case displayName = "display_name"
    }

    // The name to show on the artist's own page.
    var pageName: String { displayName ?? name }

    var id: String { artisthash }
    static func == (lhs: Artist, rhs: Artist) -> Bool { lhs.artisthash == rhs.artisthash }
    func hash(into hasher: inout Hasher) { hasher.combine(artisthash) }
}

extension Artist {
    // The server names an artist's image after the artist. Stubs built from a track use this rather
    // than the track's album art, which the artist screen would otherwise show as the portrait.
    static func imageFile(for hash: String) -> String { "\(hash).webp" }

    init(stub hash: String, name: String) {
        self.init(stub: hash, name: name, image: Artist.imageFile(for: hash))
    }

    init(stub hash: String, name: String, image: String) {
        self.init(artisthash: hash, name: name, image: image,
                  trackcount: nil, albumcount: nil, duration: nil, genres: nil, color: nil)
    }
}

extension Album {
    init(stub hash: String, title: String, image: String, date: Int?, albumartists: [TrackArtist]?) {
        self.init(albumhash: hash, title: title, image: image, date: date,
                  duration: nil, trackcount: nil, albumartists: albumartists,
                  color: nil, blurhash: nil, copyright: nil)
    }
}

struct PlaylistImage: Codable, Hashable {
    let image: String?

    private enum CodingKeys: String, CodingKey { case image }

    init(image: String?) { self.image = image }

    // /playlists sends {"image": "<hash>.webp", "color": …}; the home feed sends just "<hash>.webp".
    init(from decoder: Decoder) throws {
        if let hash = try? decoder.singleValueContainer().decode(String.self) {
            image = hash
        } else {
            image = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .image)
        }
    }
}

struct Playlist: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let image: String?
    let images: [PlaylistImage]?
    let trackcount: Int
    let duration: Int
    let pinned: Bool
    let hasImage: Bool?

    // The uploaded cover's file name. The server sends "None" when there is none, and
    // has_image false when the file is missing, in which case it would answer with an SVG fallback.
    var customImage: String? {
        guard let image, !image.isEmpty, image != "None", hasImage != false else { return nil }
        return image
    }

    enum CodingKeys: String, CodingKey {
        case id, name, image, images, trackcount, duration, pinned, count
        case hasImage = "has_image"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? container.decode(Int.self, forKey: .id) {
            self.id = String(intID)
        } else {
            self.id = try container.decode(String.self, forKey: .id)
        }
        name = try container.decode(String.self, forKey: .name)
        image = try? container.decode(String.self, forKey: .image)
        images = try? container.decode([PlaylistImage].self, forKey: .images)
        trackcount = (try? container.decode(Int.self, forKey: .trackcount)) ?? (try? container.decode(Int.self, forKey: .count)) ?? 0
        duration = (try? container.decode(Int.self, forKey: .duration)) ?? 0
        pinned = (try? container.decode(Bool.self, forKey: .pinned)) ?? false
        hasImage = try? container.decode(Bool.self, forKey: .hasImage)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(image, forKey: .image)
        try container.encode(images, forKey: .images)
        try container.encode(trackcount, forKey: .trackcount)
        try container.encode(duration, forKey: .duration)
        try container.encode(pinned, forKey: .pinned)
        try container.encodeIfPresent(hasImage, forKey: .hasImage)
    }

    static func == (lhs: Playlist, rhs: Playlist) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// A work on a classical album. Only its name and movements are certain; the server leaves out what it
// doesn't know.
struct ClassicalWork: Codable {
    let name: String
    let movements: [Track]
    var composer: String? = nil
    var nickname: String? = nil
    var subtitle: String? = nil
    var excerpt: String? = nil
    var arrangement: String? = nil
    var catalogueIds: [CatalogueID]? = nil
    var duration: Int? = nil
    var workhash: String? = nil
    var composerHash: String? = nil

    struct CatalogueID: Codable { let name: String }

    enum CodingKeys: String, CodingKey {
        case name, movements, composer, nickname, subtitle, excerpt, arrangement, duration, workhash
        case catalogueIds = "catalogue_ids"
        case composerHash = "composer_hash"
    }
}

// Someone credited on a recording, or listed on a composer's or performer's page: with their roles,
// and how many works or albums they share with the page's person, as far as the server says.
struct Performer: Codable {
    let name: String
    let artisthash: String
    var roles: String? = nil
    var works: Int? = nil
    var albums: Int? = nil
}

// A work as a row on a composer's or performer's page.
struct WorkRow: Decodable, Identifiable {
    let workhash: String
    let name: String
    var albumhash: String?
    var nickname: String?
    var subtitle: String?
    // The tile's text: the work's first catalogue number, else initials.
    var mark: String?
    var meta: String?
    // A performer's page names each work's composer.
    var composer: String?
    var yearComposed: Int?
    var recordingCount: Int?

    var id: String { workhash }

    enum CodingKeys: String, CodingKey {
        case workhash, name, albumhash, nickname, subtitle, mark, meta, composer
        case yearComposed = "year_composed"
        case recordingCount = "recording_count"
    }
}

// What the artist endpoint sends for a composer or performer, in place of an artist and tracks.
struct ClassicalPerson: Decodable {
    let artisthash: String
    let name: String
    // "composer" or "performer".
    let type: String
    var image: String?
    var kicker: [String]?
    var years: String?
    var chips: [String]?
    // The server's pick from the tile palette; a performer has none.
    var tint: Int?
    var bio: String?
    var wikipediaUrl: String?
    var workCount: Int?
    var albumCount: Int?
    var isFavorite: Bool?
    var works: [WorkRow]?
    var worksTotal: Int?
    // What the works can be narrowed by, and the query key that does it: a composer's by category,
    // a performer's by composer.
    var filters: [Filter]?
    var filterKey: String?
    var interpreters: [Performer]?
    var composers: [Performer]?
    var performsWith: [Performer]?

    struct Filter: Decodable, Hashable {
        let name: String
        let slug: String
    }

    var isComposer: Bool { type == "composer" }

    enum CodingKeys: String, CodingKey {
        case artisthash, name, type, image, kicker, years, chips, tint, bio, works, filters, interpreters, composers
        case wikipediaUrl = "wikipedia_url"
        case workCount = "work_count"
        case albumCount = "album_count"
        case isFavorite = "is_favorite"
        case worksTotal = "works_total"
        case filterKey = "filter_key"
        case performsWith = "performs_with"
    }
}

// Opens the full list of a person's works.
struct PersonWorksRoute: Hashable {
    let person: ClassicalPerson
    static func == (a: Self, b: Self) -> Bool { a.person.artisthash == b.person.artisthash }
    func hash(into hasher: inout Hasher) { hasher.combine(person.artisthash) }
}

// A person's works, all of them or those a filter leaves.
struct PersonWorks: Decodable {
    let works: [WorkRow]
}

// What a work's screen opens: the work, and the album whose recording of it to show. Without an album
// the server picks a recording.
struct WorkRoute: Hashable {
    let workhash: String
    var albumhash: String? = nil
}

// A work as a card with a tile, as the server sends it for the home page.
struct WorkCardItem: Decodable, Hashable {
    let workhash: String
    var albumhash: String?
    var tint: Int?
    var mark: String?
    var label: String?
    let name: String
    var nickname: String?
    var subtitle: String?
    var byline: String?
}

// A work with one recording of it. Only its name and hash are certain.
struct WorkDetail: Decodable {
    let name: String
    let workhash: String
    var composerHash: String?
    var composer: String?
    var nickname: String?
    var subtitle: String?
    var key: String?
    var dedication: String?
    var instrumentation: String?
    var catalogueIds: [ClassicalWork.CatalogueID]?
    var duration: Int?
    var isFavorite: Bool?
    var yearComposed: Int?
    var yearPublished: Int?
    var instruments: [String]?
    var otherRecordings: [OtherRecording]?
    var recording: Recording?

    struct Recording: Decodable {
        let albumhash: String
        let album: AlbumInfo
        let movements: [Track]
        var performers: [Performer]?
    }

    struct AlbumInfo: Decodable {
        let title: String
        var image: String?
        var year: Int?
    }

    // The same work on another album.
    struct OtherRecording: Decodable {
        let album: String
        let albumhash: String
        let workhash: String
        var image: String?
        var byline: String?
    }

    enum CodingKeys: String, CodingKey {
        case name, workhash, composer, nickname, subtitle, key, dedication, instrumentation, duration
        case composerHash = "composer_hash"
        case instruments, recording
        case catalogueIds = "catalogue_ids"
        case isFavorite = "is_favorite"
        case yearComposed = "year_composed"
        case yearPublished = "year_published"
        case otherRecordings = "other_recordings"
    }
}

struct AlbumDetail: Codable {
    let info: Album
    // For a classical album these are its works' movements in order: the server sends no tracks then.
    let tracks: [Track]
    var copyright: String? = nil
    // Classical albums only.
    var works: [ClassicalWork]? = nil
    var performers: [Performer]? = nil
    var listening: Listening? = nil
    // The same album's other editions by the same artist, as cards.
    var otherVersions: [Album]? = nil
    // Each album artist's other albums, keyed by artist hash.
    var moreFrom: [String: [Album]]? = nil

    enum CodingKeys: String, CodingKey {
        case info, tracks, copyright, works, performers, listening
        case otherVersions = "other_versions"
        case moreFrom = "more_from"
    }

    // The "More from" rows in album artist order, as the web client lists them, leaving out empty ones.
    var moreFromSections: [(artist: TrackArtist, albums: [Album])] {
        guard let moreFrom else { return [] }
        return (info.albumartists ?? []).compactMap { a in
            guard let albums = moreFrom[a.artisthash], !albums.isEmpty else { return nil }
            return (a, albums)
        }
    }
}

extension AlbumDetail {
    // In an extension so the memberwise initializer stays. A malformed edition is dropped rather than
    // failing the whole album.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        info = try c.decode(Album.self, forKey: .info)
        let plain = try c.decode([Track].self, forKey: .tracks)
        works = try? c.decodeIfPresent([ClassicalWork].self, forKey: .works)
        tracks = plain.isEmpty ? (works ?? []).flatMap(\.movements) : plain
        copyright = try? c.decodeIfPresent(String.self, forKey: .copyright)
        performers = try? c.decodeIfPresent([Performer].self, forKey: .performers)
        listening = try? c.decodeIfPresent(Listening.self, forKey: .listening)
        otherVersions = (try? c.decodeIfPresent([LossyAlbum].self, forKey: .otherVersions))?.compactMap(\.album)
        moreFrom = (try? c.decodeIfPresent([String: [LossyAlbum]].self, forKey: .moreFrom))?
            .mapValues { $0.compactMap(\.album) }
    }

    private struct LossyAlbum: Decodable {
        let album: Album?
        init(from decoder: Decoder) throws { album = try? Album(from: decoder) }
    }
}

extension Album {
    // A card's second line. On an artist's page, as the web client does: the year, then the first other
    // album artist ("2019 · Drake"), or just the year when the album is that artist's alone.
    // Elsewhere, the album artist.
    func cardSubtitle(onArtistPage artisthash: String? = nil) -> String {
        guard let artisthash else { return artist }
        let year = date.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.dateTime.year()) }
        let other = albumartists?.first { $0.artisthash != artisthash }?.name
        return [year, other].compactMap { $0 }.joined(separator: " · ")
    }
}

// Which of an album's editions to show, and how.
enum AlbumVersions {
    // Explicit already has its own badge next to the title.
    static func shown(_ album: Album) -> [String] {
        (album.versions ?? []).filter { !$0.isEmpty && $0.lowercased() != "explicit" }
    }

    // The one tag a card has room for. Next to another edition (on its album screen), the first
    // version that edition lacks, so a row of editions doesn't repeat the one they share.
    static func cardLabel(_ album: Album, comparedTo other: Album? = nil) -> String? {
        let own = shown(album)
        let theirs = Set(other.map(shown) ?? [])
        return own.first { !theirs.contains($0) } ?? own.first
    }
}

struct Listening: Codable, Hashable {
    let playduration: Int
    let playcount: Int
    let lastplayedAgo: String?
    let rank: Rank?
    let topAlbum: Top?
    let topTrack: Top?
    // A composer's or performer's most played work.
    var topWork: Top? = nil

    struct Rank: Codable, Hashable {
        let position: Int
        let total: Int
        let of: String
    }

    struct Top: Codable, Hashable {
        let title: String
        let image: String?
        let playduration: Int
    }

    enum CodingKeys: String, CodingKey {
        case playduration, playcount, rank
        case lastplayedAgo = "lastplayed_ago"
        case topAlbum = "top_album"
        case topTrack = "top_track"
        case topWork = "top_work"
    }
}

struct ArtistDetail: Decodable {
    let artist: Artist
    let tracks: [Track]
    let listening: Listening?
    let albumSections: [ArtistAlbumSection]
    // Set for a composer or performer, whose page the server sends flat, without an artist or tracks.
    var person: ClassicalPerson? = nil

    enum CodingKeys: String, CodingKey { case artist, tracks, listening, albums }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.artist) {
            artist = try c.decode(Artist.self, forKey: .artist)
        } else {
            let p = try ClassicalPerson(from: decoder)
            person = p
            artist = Artist(artisthash: p.artisthash, name: p.name, image: p.image ?? "", trackcount: nil,
                            albumcount: p.albumCount, duration: nil, genres: nil, color: nil, isFavorite: p.isFavorite)
        }
        tracks = (try? c.decode([Track].self, forKey: .tracks)) ?? []
        listening = try? c.decode(Listening.self, forKey: .listening)
        let artisthash = artist.artisthash
        albumSections = ((try? c.decode(ArtistAlbumGroups.self, forKey: .albums))?.sections ?? []).map {
            ArtistAlbumSection(title: $0.title, albums: $0.albums, artisthash: artisthash)
        }
    }
}

private struct ArtistAlbumGroups: Decodable {
    // A composer's or performer's classical albums, which come first.
    let classical: [Album]?
    let albums: [Album]?
    let singles_and_eps: [Album]?
    let appearances: [Album]?
    let compilations: [Album]?

    var sections: [ArtistAlbumSection] {
        // With nothing else to set them apart, classical albums are just "Albums", as in the web client.
        let others = [albums, singles_and_eps, appearances, compilations].contains { !($0 ?? []).isEmpty }
        return [(others ? "Classical Albums" : "Albums", classical), ("Albums", albums), ("Singles & EPs", singles_and_eps), ("Appearances", appearances), ("Compilations", compilations)]
            .compactMap { title, list in
                guard let list, !list.isEmpty else { return nil }
                return ArtistAlbumSection(title: title, albums: list)
            }
    }
}

struct PlaylistDetail: Codable {
    let info: Playlist
    let tracks: [Track]
}

struct AlbumsResponse: Codable {
    let items: [Album]
    let total: Int
}

struct FavoritesSummary: Decodable {
    struct Count: Decodable {
        let tracks: Int
        let albums: Int
        let artists: Int
    }
    let count: Count
    // newest favorites of every kind; kinds the app can't show (such as works) are left out
    let recents: [RecentFavorite]?

    enum CodingKeys: String, CodingKey { case count, recents }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = try c.decode(Count.self, forKey: .count)
        recents = (try? c.decode([Lenient<RecentFavorite>].self, forKey: .recents))?.compactMap(\.value)
    }
}

enum RecentFavorite: Decodable, Identifiable {
    case album(Album)
    case artist(Artist)
    case track(Track)

    var id: String {
        switch self {
        case .album(let a): "al:\(a.albumhash)"
        case .artist(let a): "ar:\(a.artisthash)"
        case .track(let t): "tr:\(t.trackhash)"
        }
    }

    private enum CodingKeys: String, CodingKey { case type, item }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "album": self = .album(try c.decode(Album.self, forKey: .item))
        case "artist": self = .artist(try c.decode(Artist.self, forKey: .item))
        case "track": self = .track(try c.decode(Track.self, forKey: .item))
        default: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unsupported recent")
        }
    }
}

// Decodes to nil instead of failing the whole list.
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct FavoriteTracksPage: Decodable {
    let tracks: [Track]
    let total: Int
    enum CodingKeys: String, CodingKey { case tracks, total }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tracks = (try? c.decode([Track].self, forKey: .tracks)) ?? []
        total = (try? c.decode(Int.self, forKey: .total)) ?? tracks.count
    }
}

struct FavoriteAlbumsPage: Decodable {
    let albums: [Album]
    let total: Int
    enum CodingKeys: String, CodingKey { case albums, total }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        albums = (try? c.decode([Album].self, forKey: .albums)) ?? []
        total = (try? c.decode(Int.self, forKey: .total)) ?? albums.count
    }
}

struct FavoriteArtistsPage: Decodable {
    let artists: [Artist]
    let total: Int
    enum CodingKeys: String, CodingKey { case artists, total }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artists = (try? c.decode([Artist].self, forKey: .artists)) ?? []
        total = (try? c.decode(Int.self, forKey: .total)) ?? artists.count
    }
}

struct ArtistsResponse: Codable {
    let items: [Artist]
    let total: Int
}

struct SearchResult: Codable {
    let tracks: [Track]?
    let albums: [Album]?
    let artists: [Artist]?
    let top_result: TopResult?
    // Sent in place of tracks when works match.
    var works: [WorkTileRow]? = nil
}

// A classical track's search row: its composer, movement title, and the work it is from.
struct SearchMovement: Decodable, Hashable {
    var composer: String?
    var title: String?
    var sub: String?
}

// A work as a search row with a tile, on one recording.
struct WorkTileRow: Codable, Identifiable, Hashable {
    let workhash: String
    var albumhash: String?
    var tint: Int?
    var mark: String?
    var composer: String?
    let name: String
    var nickname: String?
    var subtitle: String?
    var catalogue: String?
    var movement_count: Int?

    var id: String { workhash }
}

struct TopResult: Codable, Hashable {
    let type: String
    let artisthash: String?
    let albumhash: String?
    let trackhash: String?
    let name: String?
    let title: String?
    let image: String?
    let color: String?
    // A classical result: "composer" and "performer" are people, "work" and "movement" are on a recording.
    var workhash: String? = nil
    var tint: Int? = nil
    var mark: String? = nil
    var composer: String? = nil
    var work: String? = nil
    var nickname: String? = nil
    var subtitle: String? = nil
    var catalogue: String? = nil
    var duration: Int? = nil
    var years: String? = nil
    var era: String? = nil
    var work_count: Int? = nil
    var track_count: Int? = nil
    var album_count: Int? = nil
    var movement_count: Int? = nil
    var recording_count: Int? = nil
    var track: Track? = nil

    var displayName: String { name ?? title ?? "" }
}

struct AuthResponse: Codable {
    let accesstoken: String?
    var refreshtoken: String? = nil
    let msg: String?
}

struct User: Codable {
    let username: String
    let image: String?
}

struct ColorResponse: Codable {
    let color: String?
}

struct FavoriteCheckResponse: Codable {
    let is_favorite: Bool
}

struct ArtistAlbumSection: Decodable, Hashable {
    let title: String
    let albums: [Album]
    // The artist whose page these albums are on, so their cards can leave that artist out.
    var artisthash: String? = nil
}

struct Folder: Decodable, Identifiable, Hashable {
    let name: String
    let path: String
    let trackcount: Int?
    let foldercount: Int?

    enum CodingKeys: String, CodingKey {
        case name, path, foldercount
        case trackcount, count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        path = (try? c.decode(String.self, forKey: .path)) ?? ""
        trackcount = (try? c.decode(Int.self, forKey: .trackcount)) ?? (try? c.decode(Int.self, forKey: .count))
        foldercount = try? c.decode(Int.self, forKey: .foldercount)
    }

    var id: String { path }
    static func == (lhs: Folder, rhs: Folder) -> Bool { lhs.path == rhs.path }
    func hash(into hasher: inout Hasher) { hasher.combine(path) }
}

extension Folder {
    init(path: String, name: String, trackcount: Int? = nil, foldercount: Int? = nil) {
        self.path = path
        self.name = name
        self.trackcount = trackcount
        self.foldercount = foldercount
    }
}

extension Playlist {
    init(stub id: String, name: String, image: String?, images: [PlaylistImage]? = nil) {
        self.id = id
        self.name = name
        self.image = image
        self.images = images
        self.trackcount = 0
        self.duration = 0
        self.pinned = false
        self.hasImage = nil
    }
}

extension Mix {
    init(stub id: String, title: String, image: String, sourcehash: String = "") {
        self.id = id
        self.title = title
        self.sourcehash = sourcehash
        self.trackcount = nil
        self.extra = Extra(type: nil, og_sourcehash: nil,
                           image: MixImageRef(image: image, color: nil), images: nil)
        self.tagline = nil
        self.time = nil
    }
}

struct FolderResponse: Decodable {
    let folders: [Folder]
    let tracks: [Track]
    let path: String?
}

struct Mix: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let sourcehash: String
    let trackcount: Int?
    let extra: Extra
    let tagline: String?
    let time: String?
    var saved: Bool? = nil

    struct Extra: Codable, Hashable {
        let type: String?
        let og_sourcehash: String?
        let image: MixImageRef?
        let images: [MixImageRef]?
    }
    struct MixImageRef: Codable, Hashable {
        let image: String?
        let color: String?
        // "artist" images come from the artist image endpoint, anything else from track thumbnails.
        var type: String? = nil
    }

    var imageFile: String? { extra.image?.image ?? extra.images?.first?.image }
    var ogSourcehash: String { extra.og_sourcehash ?? sourcehash }

    enum CodingKeys: String, CodingKey {
        case id, title, sourcehash, trackcount, extra, time, saved
        case tagline = "description"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s }
        else { id = String(try c.decode(Int.self, forKey: .id)) }
        title = (try? c.decode(String.self, forKey: .title)) ?? "Mix"
        sourcehash = (try? c.decode(String.self, forKey: .sourcehash)) ?? ""
        trackcount = try? c.decode(Int.self, forKey: .trackcount)
        extra = (try? c.decode(Extra.self, forKey: .extra)) ?? Extra(type: nil, og_sourcehash: nil, image: nil, images: nil)
        tagline = try? c.decode(String.self, forKey: .tagline)
        time = try? c.decode(String.self, forKey: .time)
        saved = try? c.decode(Bool.self, forKey: .saved)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(sourcehash, forKey: .sourcehash)
        try c.encodeIfPresent(trackcount, forKey: .trackcount)
        try c.encode(extra, forKey: .extra)
        try c.encodeIfPresent(tagline, forKey: .tagline)
        try c.encodeIfPresent(time, forKey: .time)
        try c.encodeIfPresent(saved, forKey: .saved)
    }

    static func == (lhs: Mix, rhs: Mix) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// Your favorite songs as one item, as Recently Played shows them after playing from favorites.
struct FavoritesItem: Codable, Hashable {
    // The last favorited track's artwork.
    let image: String?
    let count: Int?
}

struct LibraryItem: Codable, Hashable {
    let count: Int?
}

// A collection of albums and artists, as its card shows it.
struct MusicCollection: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let image: String?
    var albumCount = 0
    var artistCount = 0

    enum CodingKeys: String, CodingKey {
        case id, name, image
        case albumCount = "album_count"
        case artistCount = "artist_count"
    }

    // "2 albums · 1 artist", leaving out a kind it has none of.
    var countText: String {
        [(albumCount, "album"), (artistCount, "artist")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            .joined(separator: " · ")
    }
}

// A collection's page: its albums and artists in the order the server shows them.
struct CollectionDetail: Decodable {
    let name: String
    let items: [Item]
    let extra: Extra?

    struct Extra: Decodable {
        let description: String?
        let image: String?
    }

    enum Item: Decodable, Hashable, Identifiable {
        case album(Album)
        case artist(Artist)

        var id: String {
            switch self {
            case .album(let a): "al:\(a.albumhash)"
            case .artist(let a): "ar:\(a.artisthash)"
            }
        }

        private enum CodingKeys: String, CodingKey { case type }

        init(from decoder: Decoder) throws {
            let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)
            self = type == "artist" ? .artist(try Artist(from: decoder)) : .album(try Album(from: decoder))
        }
    }
}

enum HomeItem: Identifiable, Hashable {
    case album(Album)
    case artist(Artist)
    case track(Track)
    case playlist(Playlist)
    case mix(Mix)
    case favorites(FavoritesItem)
    case library(LibraryItem)
    case folder(Folder)
    case collection(MusicCollection)
    case work(WorkCardItem)

    var id: String {
        switch self {
        case .album(let a): "al:\(a.albumhash)"
        case .artist(let a): "ar:\(a.artisthash)"
        case .track(let t): "tr:\(t.trackhash)"
        case .playlist(let p): "pl:\(p.id)"
        case .mix(let m): "mix:\(m.id)"
        case .favorites: "favorites"
        case .library: "library"
        case .folder(let f): "fo:\(f.path)"
        case .collection(let c): "co:\(c.id)"
        case .work(let w): "wk:\(w.workhash)"
        }
    }

    // One item of a home section, from its "type" and "item" JSON; nil for kinds the app doesn't show.
    static func decode(type: String, json: Data) -> HomeItem? {
        let d = JSONDecoder()
        switch type {
        case "album": return (try? d.decode(Album.self, from: json)).map(HomeItem.album)
        case "artist": return (try? d.decode(Artist.self, from: json)).map(HomeItem.artist)
        case "track": return (try? d.decode(Track.self, from: json)).map(HomeItem.track)
        case "playlist": return (try? d.decode(Playlist.self, from: json)).map(HomeItem.playlist)
        case "mix": return (try? d.decode(Mix.self, from: json)).map(HomeItem.mix)
        case "favorite": return (try? d.decode(FavoritesItem.self, from: json)).map(HomeItem.favorites)
        case "library": return (try? d.decode(LibraryItem.self, from: json)).map(HomeItem.library)
        case "collection": return (try? d.decode(MusicCollection.self, from: json)).map(HomeItem.collection)
        case "work": return (try? d.decode(WorkCardItem.self, from: json)).map(HomeItem.work)
        case "folder":
            // Sent as {path, count}: the name is the path's last component.
            guard let f = try? d.decode(Folder.self, from: json), !f.path.isEmpty else { return nil }
            let name = f.name.isEmpty ? (f.path as NSString).lastPathComponent : f.name
            return .folder(Folder(path: f.path, name: name, trackcount: f.trackcount))
        default: return nil
        }
    }
}

struct HomeSection: Identifiable, Hashable {
    let id: String
    let title: String
    let description: String?
    let items: [HomeItem]
    var labels: [String: String] = [:]
}
