import SwiftUI

enum ImageDiskCache {
    private static let browseDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("ImageCache", isDirectory: true)
        // Cached pictures never expire, so a fixed one on the server (artist photos that were only
        // Deezer's gray placeholder) needs the browse cache emptied once. It refills as pages open.
        if UserDefaults.standard.integer(forKey: "imageCacheVersion") < 2 {
            try? FileManager.default.removeItem(at: d)
            UserDefaults.standard.set(2, forKey: "imageCacheVersion")
        }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static let offlineDir: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = docs.appendingPathComponent("OfflineMusic/Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private static func key(for url: URL) -> String {
        let raw = url.path + (url.query.map { "?\($0)" } ?? "")
        var hash: UInt64 = 5381
        for b in raw.utf8 { hash = (hash &* 33) ^ UInt64(b) }
        return String(hash, radix: 16)
    }

    static func image(for url: URL) -> UIImage? {
        let name = key(for: url)
        if let data = try? Data(contentsOf: offlineDir.appendingPathComponent(name)), let ui = UIImage(data: data) { return ui }
        if let data = try? Data(contentsOf: browseDir.appendingPathComponent(name)), let ui = UIImage(data: data) { return ui }
        return nil
    }

    // The first of these images that can be had, each from its saved copy before the network is
    // asked, so a download's artwork shows without a connection. For artwork drawn outside Img: the
    // mini player, the lock screen, a screen's background.
    static func fetch(_ urls: [URL], token: String?, timeout: TimeInterval? = nil) async -> Data? {
        for url in urls {
            let saved = await Task.detached(priority: .userInitiated) { () -> Data? in
                let name = key(for: url)
                return [offlineDir, browseDir].lazy
                    .compactMap { try? Data(contentsOf: $0.appendingPathComponent(name)) }
                    .first { UIImage(data: $0) != nil }
            }.value
            if let saved { return saved }
            var req = URLRequest(url: url)
            if let timeout { req.timeoutInterval = timeout }
            if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            guard let (data, resp) = try? await Net.session.data(for: req),
                  (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false,
                  UIImage(data: data) != nil else { continue }
            return data
        }
        return nil
    }

    static func prefetch(_ urls: [URL], token: String?) {
        Task.detached(priority: .utility) {
            for url in urls where !FileManager.default.fileExists(atPath: browseDir.appendingPathComponent(key(for: url)).path)
                && !hasOffline(for: url) {
                var req = URLRequest(url: url)
                if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                guard let (data, resp) = try? await Net.session.data(for: req),
                      (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false else { continue }
                storeBrowse(data, for: url)
            }
        }
    }

    static func storeBrowse(_ data: Data, for url: URL) {
        try? data.write(to: browseDir.appendingPathComponent(key(for: url)), options: .atomic)
    }

    static func storeOffline(_ data: Data, for url: URL) {
        try? data.write(to: offlineDir.appendingPathComponent(key(for: url)), options: .atomic)
    }

    static func hasOffline(for url: URL) -> Bool {
        FileManager.default.fileExists(atPath: offlineDir.appendingPathComponent(key(for: url)).path)
    }

    static func removeOffline(for url: URL) {
        try? FileManager.default.removeItem(at: offlineDir.appendingPathComponent(key(for: url)))
    }
}

// Decoded images by URL. NSCache lets iOS drop them under memory pressure, which the plain
// dictionary used before never did.
final class ImageMemoryCache: @unchecked Sendable {
    static let shared = ImageMemoryCache()
    private let images = NSCache<NSString, UIImage>()

    init() { images.totalCostLimit = 150 * 1024 * 1024 }

    subscript(key: String) -> UIImage? {
        get { images.object(forKey: key as NSString) }
        set {
            if let newValue {
                images.setObject(newValue, forKey: key as NSString, cost: Self.cost(of: newValue))
            } else {
                images.removeObject(forKey: key as NSString)
            }
        }
    }

    // Bytes the decoded bitmap takes.
    static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}

// Reading and decoding images off the main thread. UIImage(data:) only decodes when the image is
// first drawn, which happened on the main thread mid-scroll and made lists stutter.
enum ImageDecoding {
    static func decoded(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { UIImage(data: data).map(prepared) }.value
    }

    static func cached(_ urls: [URL]) async -> (exact: UIImage?, preview: UIImage?) {
        await Task.detached(priority: .userInitiated) {
            Img.cachedImage(for: urls,
                            memory: { ImageMemoryCache.shared[$0.absoluteString] },
                            disk: { ImageDiskCache.image(for: $0).map(prepared) })
        }.value
    }

    // Decodes at full size. preparingForDisplay() does the same, but logs "Error -17102 decompressing
    // image" for every WebP (the server's thumbnail format) even though it succeeds.
    static func prepared(_ image: UIImage) -> UIImage { image.preparingThumbnail(of: image.size) ?? image }
}

struct Img: View {
    static var cache: ImageMemoryCache { .shared }

    let urls: [URL]
    var radius: CGFloat = 8
    var blurhash: String? = nil
    var placeholderColor: String? = nil
    // Shown in place of the placeholder once it is known there is no image to load.
    var fallback: AnyView? = nil

    @State private var img: UIImage?
    @State private var loading = true

    private var primaryKey: String? { urls.first?.absoluteString }

    init(url: URL?, radius: CGFloat = 8, blurhash: String? = nil, placeholderColor: String? = nil) {
        self.urls = [url].compactMap { $0 }
        self.radius = radius
        self.blurhash = blurhash
        self.placeholderColor = placeholderColor
        _img = State(initialValue: url.flatMap { Img.cache[$0.absoluteString] })
    }

    init(urls: [URL], radius: CGFloat = 8, blurhash: String? = nil, placeholderColor: String? = nil) {
        self.urls = urls
        self.radius = radius
        self.blurhash = blurhash
        self.placeholderColor = placeholderColor
        _img = State(initialValue: urls.first.flatMap { Img.cache[$0.absoluteString] })
    }

    var body: some View {
        Color.clear
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                        .transition(.opacity.animation(.easeIn(duration: 0.25)))
                } else if !loading, let fallback {
                    fallback
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .task(id: primaryKey) { await load() }
    }

    @ViewBuilder
    private var placeholder: some View {
        if let bh = blurhash, let blur = BlurHash.image(bh) {
            Image(uiImage: blur).resizable().scaledToFill()
        } else if let c = placeholderColor.flatMap({ Color(rgbString: $0) }) {
            c.opacity(0.55)
        } else {
            Rectangle().fill(.white.opacity(0.06))
                .overlay { if !loading { Image(systemName: "music.note").foregroundStyle(.white.opacity(0.2)) } }
        }
    }

    // Images are cached under the URL they came from, so a smaller fallback size is never served
    // when the first (preferred) URL is asked for. A smaller size already on hand is only used when
    // no listed size can be fetched (offline); online the preferred one shows directly, without a
    // visible swap from low to high resolution.
    nonisolated static func cachedImage(for urls: [URL], memory: (URL) -> UIImage?, disk: (URL) -> UIImage?)
        -> (exact: UIImage?, preview: UIImage?) {
        guard let primary = urls.first else { return (nil, nil) }
        if let exact = memory(primary) ?? disk(primary) { return (exact, nil) }
        for url in urls.dropFirst() {
            if let preview = memory(url) ?? disk(url) { return (nil, preview) }
        }
        return (nil, nil)
    }

    private func load() async {
        guard let primaryKey else { loading = false; return }
        if let hit = Img.cache[primaryKey] { img = hit; loading = false; return }
        let cached = await ImageDecoding.cached(urls)
        if let exact = cached.exact {
            Img.cache[urls[0].absoluteString] = exact
            img = exact
            loading = false
            return
        }
        loading = img == nil

        var token: String? { API.shared.token }
        for url in urls {
            var req = URLRequest(url: url)
            if let t = token { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
            guard let (data, resp) = try? await Net.session.data(for: req) else { continue }
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) { continue }
            guard let ui = await ImageDecoding.decoded(data) else { continue }
            Img.cache[url.absoluteString] = ui
            ImageDiskCache.storeBrowse(data, for: url)
            withAnimation { img = ui; loading = false }
            return
        }
        if img == nil, let fallback = cached.preview { img = fallback }
        loading = false
    }
}

struct AlbumArt: View {
    let track: Track
    var size: CGFloat = 48
    var body: some View {
        let sizes = size > 200 ? ["original", "", "medium"] : ["medium", "small"]
        Img(urls: sizes.compactMap { API.shared.img(track.image, size: $0) },
            radius: size > 100 ? 12 : 6,
            blurhash: track.blurhash,
            placeholderColor: track.color)
            .frame(width: size, height: size)
    }
}

struct AlbumCover: View {
    let album: Album
    var size: CGFloat = 160
    var body: some View {
        // Headers use the 1200px original, cards the 512px large size (""), list rows the small sizes.
        let sizes = size > 200 ? ["original", "", "medium"] : size > 100 ? ["", "medium"] : ["small", "medium"]
        Img(urls: sizes.compactMap { API.shared.img(album.image, size: $0) },
            radius: size > 100 ? 12 : 8,
            blurhash: album.blurhash,
            placeholderColor: album.color)
            .frame(width: size, height: size)
    }
}

struct UserAvatar: View {
    @Environment(AppState.self) var state
    var size: CGFloat
    var photoSize: CGFloat? = nil
    var symbol = "person.crop.circle"

    @State private var photo: UIImage?

    private var url: URL? {
        guard state.hasUserImage, let image = state.user?.image else { return nil }
        return API.shared.userImg(image)
    }

    var body: some View {
        let frame = url == nil ? size : (photoSize ?? size)
        Group {
            if let photo, url != nil {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: frame, height: frame)
                    .clipShape(Circle())
            } else {
                Image(systemName: symbol).resizable().scaledToFit()
                    .frame(width: size, height: size)
            }
        }
        .frame(width: frame, height: frame)
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { photo = nil; return }
        if let hit = Img.cache[url.absoluteString] ?? ImageDiskCache.image(for: url) { photo = hit; return }

        var req = URLRequest(url: url)
        if let t = API.shared.token { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        guard let (data, resp) = try? await Net.session.data(for: req),
              (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false,
              let ui = await ImageDecoding.decoded(data) else { return }

        Img.cache[url.absoluteString] = ui
        ImageDiskCache.storeOffline(data, for: url)
        photo = ui
    }
}

// The colours of a work's tile and of a portrait drawn from initials, one set per tint the server
// picks for a composer, and grey without one. The web client's palette.
enum ClassicalTint {
    private static let palette: [(UInt32, UInt32, UInt32)] = [
        (0x232D25, 0x141815, 0x9EBEA4), (0x2F2730, 0x19161A, 0xC3AAC8), (0x232B34, 0x14171C, 0x9FB6D4),
        (0x332723, 0x1B1614, 0xD2AA9F), (0x2F291F, 0x191712, 0xC3B290), (0x1E2D2E, 0x121919, 0x8FBEC1),
    ]
    private static let neutral: (UInt32, UInt32, UInt32) = (0x2A2A2C, 0x161617, 0xB4B4B8)

    static func colors(_ tint: Int?) -> (fill: LinearGradient, label: Color) {
        let (top, bottom, label) = tint.flatMap { palette.indices.contains($0) ? palette[$0] : nil } ?? neutral
        return (LinearGradient(colors: [color(top), color(bottom)], startPoint: .top, endPoint: .bottom), color(label))
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

// A composer's or performer's portrait: their image, or their initials when they have none or it
// can't be loaded.
struct PersonAvatar: View {
    let name: String
    let image: String?
    var tint: Int? = nil
    var size: CGFloat = 56

    var body: some View {
        let colors = ClassicalTint.colors(tint)
        let initials = Text(Self.initials(name))
            .font(.system(size: size * 0.34, design: .serif))
            .foregroundStyle(colors.label)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.fill)
        Group {
            if let image, !image.isEmpty {
                let sizes = size > 100 ? ["", "medium"] : ["medium", "small"]
                let img: Img = {
                    var i = Img(urls: sizes.compactMap { API.shared.artistImg(image, size: $0) }, radius: size / 2)
                    i.fallback = AnyView(initials)
                    return i
                }()
                img
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    // The first letters of the first and last names, leaving out particles and suffixes:
    // "Ludwig van Beethoven" is "LB", "Johann Strauss Jr" is "JS". The web client's rule.
    nonisolated static func initials(_ name: String) -> String {
        let suffixes: Set<String> = ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv"]
        let words = name.replacingOccurrences(of: ",", with: " ").split(separator: " ")
            .filter { !suffixes.contains($0.lowercased()) }
        let capitals = words.filter { $0.first.map { String($0) != String($0).lowercased() } ?? false }
        let names = capitals.isEmpty ? words : capitals
        guard let first = names.first?.first else { return "" }
        return (names.count > 1 ? "\(first)\(names.last!.first!)" : "\(first)").uppercased()
    }
}

struct ArtistAvatar: View {
    let artist: Artist
    var size: CGFloat = 100
    var body: some View {
        let sizes = size > 100 ? ["", "medium"] : ["medium", "small"]
        Img(urls: sizes.compactMap { API.shared.artistImg(artist.image, size: $0) }, radius: size / 2)
            .frame(width: size, height: size).clipShape(Circle())
    }
}
