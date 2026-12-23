typealias Song = Track

extension Track {
    var name: String { workLines?.title ?? title }
    var artistText: String { workLines?.detail ?? allArtists }
}

extension Track {
    var durationMS: Int { duration * 1000 }
    var isPodcastProgram: Bool { false }
}
