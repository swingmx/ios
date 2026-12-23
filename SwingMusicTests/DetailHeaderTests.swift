import Foundation
import Testing
import UIKit
@testable import Swing_Music_Client

// Album and artist screens draw their header from what they were opened with, before the server answers.
struct DetailHeaderTests {
    // A stub built from a track must not carry the track's album art as the artist's portrait.
    @Test func artistStubsUseTheArtistsOwnImage() {
        let a = Artist(stub: "ar1", name: "Adele")

        #expect(a.image == "ar1.webp")
        #expect(a.image == Artist.imageFile(for: "ar1"))
    }

    @Test func theAlbumYearIsMissingWithoutADate() {
        // 2015-11-20, mid-day UTC so the year is the same in every time zone.
        let album = Album(stub: "al1", title: "25", image: "", date: 1_448_020_800, albumartists: nil)
        let undated = Album(stub: "al2", title: "?", image: "", date: nil, albumartists: nil)

        #expect(AlbumDetailView.year(album) == "2015")
        #expect(AlbumDetailView.year(undated) == nil)
    }

    // Shaped like POST /album with classical_view: no tracks, works in their place, copyright beside info.
    @Test func aClassicalAlbumsTracksAreItsWorksMovements() throws {
        let json = """
        {"info": {"albumhash": "al1", "title": "Airs", "image": "al1.webp"},
         "tracks": [], "copyright": "(P) 1966", "shared_performers": true,
         "performers": [{"artisthash": "p1", "name": "Eugene Ormandy", "roles": "Conductor"}],
         "works": [
           {"name": "Für Elise", "composer": "Ludwig van Beethoven", "nickname": null, "subtitle": "Für Therese",
            "excerpt": null, "arrangement": "arr. W. Smith", "catalogue_ids": [{"name": "WoO 59"}], "duration": 202,
            "movements": [{"trackhash": "t2", "title": "Bagatelle", "track": 2, "movement_title": "Für Elise"}]},
           {"name": "Water Music", "composer": null, "catalogue_ids": [], "duration": 250,
            "movements": [{"trackhash": "t5", "title": "Air", "track": 5, "movement_title": "III. Air"},
                          {"trackhash": "t6", "title": "Hornpipe", "track": 6, "movement_title": "V. Hornpipe"}]},
           {"name": "Bare", "movements": [{"trackhash": "t7", "title": "Bare"}]}
         ]}
        """
        let d = try JSONDecoder().decode(AlbumDetail.self, from: Data(json.utf8))
        let works = try #require(d.works)

        #expect(d.tracks.map(\.trackhash) == ["t2", "t5", "t6", "t7"])
        #expect(d.tracks[1].movementTitle == "III. Air")
        #expect(d.copyright == "(P) 1966")
        #expect(d.performers?.first?.roles == "Conductor")
        #expect(AlbumDetailView.rowDetail(works[0]) == "Ludwig van Beethoven · WoO 59 · arr. W. Smith")
        #expect(AlbumDetailView.headerDetail(works[0]) == "Ludwig van Beethoven · WoO 59")
        // Nothing known about the work: no line under its header.
        #expect(AlbumDetailView.headerDetail(works[1]) == nil)
        // A work the server knows nothing more about still shows, with no line under it.
        #expect(AlbumDetailView.rowDetail(works[2]) == nil)
    }

    @Test func anOrdinaryAlbumKeepsItsTracksAndHasNoWorks() throws {
        let json = #"{"info": {"albumhash": "al1", "title": "25", "image": ""}, "tracks": [{"trackhash": "t1", "title": "Hello"}], "copyright": ""}"#
        let d = try JSONDecoder().decode(AlbumDetail.self, from: Data(json.utf8))

        #expect(d.tracks.map(\.trackhash) == ["t1"])
        #expect(d.works == nil)
        #expect(d.performers == nil)
    }

    @Test func aWorkShowsOnlyWhatTheServerKnows() throws {
        let json = """
        {"name": "Für Elise", "workhash": "w1", "subtitle": "Für Therese", "catalogue_ids": [{"name": "WoO 59"}],
         "duration": 202, "is_favorite": true, "key": "A minor", "year_composed": 1810, "dedication": null,
         "recording": {"albumhash": "a1", "album": {"title": "Airs", "year": 1971},
                       "movements": [{"trackhash": "t1", "movement_number": "I", "movement_name": "Für Elise"}]}}
        """
        let w = try JSONDecoder().decode(WorkDetail.self, from: Data(json.utf8))
        #expect(w.isFavorite == true)
        #expect(w.recording?.movements.first?.movementNumber == "I")
        #expect(WorkDetailView.meta(w) == "WoO 59 · 1810 · 3 min")
        #expect(WorkDetailView.facts(w).map(\.0) == ["Key", "Catalogue", "Composed"])
        let bare = try JSONDecoder().decode(WorkDetail.self, from: Data(#"{"name": "Air", "workhash": "w2"}"#.utf8))
        #expect(WorkDetailView.meta(bare).isEmpty && WorkDetailView.facts(bare).isEmpty)
    }

    @Test func aComposerComesWithoutAnArtistOrTracks() throws {
        let json = """
        {"artisthash": "c1", "name": "Ludwig van Beethoven", "type": "composer", "years": "1770 – 1827",
         "chips": ["Pianist", "Conductor"], "tint": 1, "album_count": 6, "is_favorite": true, "filter_key": "category",
         "filters": [{"name": "Symphony", "slug": "symphony"}],
         "works": [{"workhash": "w1", "albumhash": "a1", "name": "Für Elise", "mark": "WoO 59", "meta": "WoO 59 · Piece",
                    "year_composed": 1810, "recording_count": 4}],
         "interpreters": [{"artisthash": "p1", "name": "Yondani Butt", "roles": "Conductor", "works": 17}],
         "albums": {"classical": [{"albumhash": "a1", "title": "Symphonies", "image": "a1.webp"}], "albums": []},
         "listening": {"playduration": 60, "playcount": 1, "top_work": {"title": "Eroica", "playduration": 30}}}
        """
        let d = try JSONDecoder().decode(ArtistDetail.self, from: Data(json.utf8))
        let p = try #require(d.person)
        #expect(d.artist.name == "Ludwig van Beethoven" && d.artist.isFavorite == true && d.tracks.isEmpty)
        #expect(d.albumSections.map(\.title) == ["Albums"])
        #expect(d.listening?.topWork?.title == "Eroica")
        #expect(ArtistDetailView.personKicker(p) == "Pianist and Conductor")
        var bare = p
        bare.chips = nil
        #expect(ArtistDetailView.personKicker(bare) == "Composer")
        bare.chips = ["A", "B", "C", "D"]
        #expect(ArtistDetailView.personKicker(bare) == "A, B and C")
        #expect(PersonWorksList.detail(p.works![0]) == "WoO 59 · Piece · 1810 · 4 recordings")
        #expect(PerformersRow.detail(p.interpreters![0]) == "Conductor · 17 works")
    }

    @Test func aPersonWithoutAPortraitShowsInitials() {
        #expect(PersonAvatar.initials("Ludwig van Beethoven") == "LB")
        #expect(PersonAvatar.initials("Johann Strauss Jr") == "JS")
        #expect(PersonAvatar.initials("London Symphony Chorus") == "LC")
        #expect(PersonAvatar.initials("Voces8") == "V")
    }

    @Test func aPerformerGetsACardPerRole() {
        let people = [Performer(name: "A", artisthash: "a", roles: "Conductor, piano"),
                      Performer(name: "B", artisthash: "b", roles: "Performer"),
                      Performer(name: "C", artisthash: "c")]
        #expect(PerformersRow.cards(people).map { "\($0.name) \($0.roles ?? "-")" }
                == ["A Conductor", "A Piano", "B -", "C -"])
    }

    @Test func workTilesMixColours() {
        let tints = Set(["1f740e9828c79ceb", "74bd7f5e6f61376f", "a0e3c0ba6c78ec31", "44916b51241ae0a6",
                         "84d948e36853d933"].map(WorkTile.tint))
        #expect(tints.count > 2 && tints.allSatisfy { (0..<6).contains($0) })
    }

    @Test func anOfflinePlaylistCoverIsItsTracksArtwork() {
        let tracks = ["a", "a", "", "b", "c", "d", "e"].enumerated().map { Fixtures.track("t\($0)", image: $1) }
        #expect(PlaylistDetailView.coverImages(tracks).map(\.image) == ["a", "b", "c", "d"])
    }

    @Test func savedArtworkIsUsedWithoutTheNetwork() async throws {
        // Nothing listens on this port, so only a saved copy can answer.
        let missing = try #require(URL(string: "http://127.0.0.1:9/img/thumbnail/original/offline-test.webp"))
        let saved = try #require(URL(string: "http://127.0.0.1:9/img/thumbnail/medium/offline-test.webp"))
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }.pngData())
        ImageDiskCache.storeOffline(png, for: saved)
        defer { ImageDiskCache.removeOffline(for: saved) }
        #expect(await ImageDiskCache.fetch([missing, saved], token: nil, timeout: 2) == png)
        #expect(await ImageDiskCache.fetch([missing], token: nil, timeout: 2) == nil)
    }

    @Test func aDownloadedPlaylistKeepsItsCover() throws {
        typealias Group = DownloadManager.DownloadGroup
        let group = Group(id: "playlist:1", kind: .playlist, name: "Mine", image: "t.webp", trackHashes: [], cover: "1.webp")
        let back = try JSONDecoder().decode(Group.self, from: JSONEncoder().encode(group))
        #expect(back.cover == "1.webp" && back.coverURL?.path.hasSuffix("/img/playlist/1.webp") == true)
        // A group saved before covers were kept still loads.
        let old = #"{"id": "playlist:2", "kind": "playlist", "name": "Old", "image": "", "trackHashes": []}"#
        #expect(try JSONDecoder().decode(Group.self, from: Data(old.utf8)).cover == nil)
    }

    @Test func aQueuedMovementIsNamedByItsWork() throws {
        let json = #"""
        [{"workhash": "w1", "name": "Symphony No. 3", "nickname": "Eroica", "composer": "Ludwig van Beethoven",
          "composer_hash": "c1", "catalogue_ids": [{"name": "Op. 55"}],
          "movements": [{"trackhash": "a", "movement_title": "I. Allegro con brio", "movement_name": "Allegro con brio"},
                        {"trackhash": "b", "movement_title": "II. Marcia funebre"}]},
         {"workhash": "w2", "name": "Für Elise", "composer": "Johann Strauss Jr", "catalogue_ids": [{"name": "WoO 59"}],
          "movements": [{"trackhash": "c", "movement_title": "Fur Elise"}]}]
        """#
        let works = try JSONDecoder().decode([ClassicalWork].self, from: Data(json.utf8))
        let tracks = Track.stamped(["a", "b", "c", "d"].map { Fixtures.track($0) }, with: works)

        #expect(tracks[0].name == "Allegro con brio")
        #expect(tracks[0].artistText == "Beethoven · Symphony No. 3 “Eroica”")
        #expect(tracks[1].name == "II. Marcia funebre")
        // A movement that is the whole work takes the work's name.
        #expect(tracks[2].name == "Für Elise, WoO 59" && tracks[2].artistText == "Strauss Jr")
        #expect(tracks[3].work == nil && tracks[3].name == "Track d")
        // The work survives the queue being saved and restored.
        let back = try JSONDecoder().decode([Track].self, from: JSONEncoder().encode(tracks))
        #expect(back[0].work?.workhash == "w1" && back[0].work?.composerHash == "c1")

        let shuffled = Track.shufflingWorks(tracks).map(\.trackhash)
        #expect(shuffled.sorted() == ["a", "b", "c", "d"])
        #expect(shuffled.firstIndex(of: "b") == shuffled.firstIndex(of: "a")! + 1)
    }

    @Test func aRunOfMovementsGetsOneWorkHeader() {
        func track(_ hash: String, _ work: String?, whole: Bool = false) -> Track {
            var t = Fixtures.track(hash)
            t.work = work.map { QueueWork(workhash: $0, name: $0, movementTitle: whole ? $0 : "I. Allegro") }
            return t
        }
        // a song, two movements of A, the playing movement of B, B's next movement, one of C alone,
        // an overture that is its whole work, two of A
        let queue = [track("s", nil), track("a1", "A"), track("a2", "A"), track("b1", "B"), track("b2", "B"),
                     track("c1", "C"), track("o", "O", whole: true), track("a3", "A"), track("a4", "A")]
        let runs = Track.workRuns(queue, current: 3)
        // c1, away from the rest of its work, has a header of its own; the overture's row needs none
        #expect(runs.heads == [1, 5, 7])
        // b2 carries on from the playing track: grouped, with no header of its own
        #expect(runs.grouped == [1, 2, 4, 5, 7, 8])

        // The list: headers are entries of their own. s, [A], a1, a2, b1(playing), b2, [C], c1, o, [A], a3, a4
        let items = QueueItem.list(queue, current: 3)
        #expect(items == [.row(0), .head(1, count: 2), .row(1), .row(2), .row(3), .row(4), .head(5, count: 1), .row(5),
                          .row(6), .head(7, count: 2), .row(7), .row(8)])
        // Only the overture follows a work's movements without being one; the playing track has its own space.
        #expect(queue.indices.filter { QueueItem.endsWork($0, grouped: runs.grouped, current: 3) } == [6])
        func drop(_ at: Int, _ landing: Int) -> [Int]? {
            QueueItem.move(items, at: at, landing: landing, queueCount: queue.count).map { [$0.from, $0.count, $0.to] }
        }
        // a2 dropped just above or just below its work's header goes before a1 either way
        #expect(drop(3, 1) == [2, 1, 1] && drop(3, 2) == [2, 1, 1])
        // the song dropped after a1, and to the very end
        #expect(drop(0, 2) == [0, 1, 2] && drop(0, 11) == [0, 1, 9])
        // A header is dragged with its movements, so only the other entries count as above it:
        // the first A one entry down (past the playing track), to before the overture, and the second A to the top.
        #expect(drop(1, 2) == [1, 2, 4] && drop(1, 5) == [1, 2, 6] && drop(9, 0) == [7, 2, 0])
        // nothing moves when it is dropped where it was
        #expect(drop(3, 3) == nil && drop(0, 0) == nil && drop(1, 1) == nil)

        // a2 moved in between the overture and the second run of A joins that run: one header, three rows
        var moved = queue
        moved.move(fromOffsets: [2], toOffset: 7)
        #expect(Track.workRuns(moved, current: 2).heads == [1, 4, 6])
    }
}
