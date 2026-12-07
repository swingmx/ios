import SwiftUI

// Audio quality of the playing file, shown under the progress bar like Apple Music's
// "Lossless" / "Hi-Res Lossless" badge. FLAC bit depth and sample rate are read from the
// file's STREAMINFO header (only the first bytes are fetched), so it works on any Swing server.

struct AudioQualityInfo: Equatable {
    let format: String          // "FLAC", "MP3", "AAC", "ALAC", "WAV"
    let bitDepth: Int?
    let sampleRate: Int?
    let bitrate: Int?           // kbps

    var isLossless: Bool { ["FLAC", "ALAC", "WAV", "AIFF"].contains(format) }
    var isHiRes: Bool { isLossless && ((sampleRate ?? 0) > 48_000) }

    var badgeTitle: String {
        if isHiRes { return "Hi-Res Lossless" }
        if isLossless { return "Lossless" }
        if let b = bitrate, b > 0 { return "\(format) \(b)" }
        return format
    }

    var detail: String {
        if isLossless, let d = bitDepth, let s = sampleRate {
            return "\(d)-bit/\(Self.khz(s)) kHz \(format)"
        }
        if let b = bitrate, b > 0 { return "\(b) kbps \(format)" }
        return format
    }

    static func khz(_ rate: Int) -> String {
        let k = Double(rate) / 1000
        return k.rounded() == k ? String(Int(k)) : String(format: "%.1f", k)
    }
}

actor AudioQualityProbe {
    static let shared = AudioQualityProbe()
    private var cache: [String: AudioQualityInfo] = [:]

    /// What the file name alone tells (shown right away, before the header is read).
    nonisolated static func quick(_ track: Track) -> AudioQualityInfo {
        let ext = (track.filepath as NSString).pathExtension.lowercased()
        return AudioQualityInfo(format: formatName(ext, bitrate: track.bitrate), bitDepth: nil,
                                sampleRate: nil, bitrate: track.bitrate)
    }

    func cached(_ track: Track) -> AudioQualityInfo? { cache[track.trackhash] }

    func info(for track: Track) async -> AudioQualityInfo {
        if let hit = cache[track.trackhash] { return hit }
        var result = Self.quick(track)
        if result.format == "FLAC", let header = await fetchHeader(track), let si = Self.streamInfo(header) {
            result = AudioQualityInfo(format: "FLAC", bitDepth: si.bits, sampleRate: si.rate, bitrate: track.bitrate)
            cache[track.trackhash] = result
        }
        return result
    }

    nonisolated private static func formatName(_ ext: String, bitrate: Int?) -> String {
        switch ext {
        case "flac": return "FLAC"
        case "mp3": return "MP3"
        case "m4a", "mp4": return (bitrate ?? 0) > 500 ? "ALAC" : "AAC"
        case "aac": return "AAC"
        case "wav": return "WAV"
        case "aif", "aiff": return "AIFF"
        default: return ext.uppercased()
        }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 8
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// Fetches only the first 4 KB: a Range request on the range-capable /file endpoint.
    private func fetchHeader(_ track: Track) async -> Data? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        guard let enc = track.filepath.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: API.shared.base + "/file/\(track.trackhash)?filepath=\(enc)&quality=original")
        else { return nil }
        var req = URLRequest(url: url)
        req.setValue("bytes=0-4095", forHTTPHeaderField: "Range")
        if let token = API.shared.token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }

        // Servers that ignore Range answer 200 with the whole file: read only the start, then stop.
        guard let (bytes, resp) = try? await Self.session.bytes(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        var data = Data()
        data.reserveCapacity(4096)
        do {
            for try await b in bytes {
                data.append(b)
                if data.count >= 4096 { break }
            }
        } catch {}
        bytes.task.cancel()
        return data.isEmpty ? nil : data
    }

    /// FLAC: "fLaC" + metadata block header (4 bytes) + STREAMINFO.
    static func streamInfo(_ d: Data) -> (rate: Int, bits: Int)? {
        let b = [UInt8](d)
        guard let start = Self.find(Array("fLaC".utf8), in: b), b.count >= start + 26 else { return nil }
        let si = start + 8
        // bytes 10..17 of STREAMINFO: 20-bit sample rate, 3-bit channels-1, 5-bit bps-1, 36-bit samples
        var x: UInt64 = 0
        for i in 10..<18 { x = (x << 8) | UInt64(b[si + i]) }
        let rate = Int(x >> 44)
        let bits = Int((x >> 36) & 0x1F) + 1
        guard rate > 0 else { return nil }
        return (rate, bits)
    }

    private static func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        guard hay.count >= needle.count else { return nil }
        for i in 0...(hay.count - needle.count) where Array(hay[i..<i + needle.count]) == needle { return i }
        return nil
    }
}

struct AudioQualityBadge: View {
    let song: Song
    @State private var info: AudioQualityInfo?
    @State private var showDetail = false

    var body: some View {
        // A ZStack with a placeholder, not a bare Group: with nothing inside, the view never appeared,
        // so the task that fills in `info` never ran and the badge stayed empty.
        ZStack {
            Color.clear.frame(width: 1, height: 1)
            if let info {
                Button { showDetail = true } label: {
                    // Like Apple Music's "Dolby Atmos" / "Lossless" marks: only the word, in a
                    // rounded, slightly wide medium weight, lit by the background instead of painted
                    // on it (plus-lighter), so it takes on the colors behind it.
                    Text(info.badgeTitle)
                        .font(.system(size: 17, weight: .medium, design: .rounded))
                        .tracking(0.3)
                        .foregroundStyle(.white.opacity(info.isLossless ? 0.42 : 0.3))
                        .blendMode(.plusLighter)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showDetail) { detail(info) }
                .transition(.opacity)
                .accessibilityLabel("Audio quality \(info.badgeTitle), \(info.detail)")
            }
        }
        .animation(.easeOut(duration: 0.2), value: info)
        .task(id: song.trackhash) {
            info = AudioQualityProbe.quick(song)
            let full = await AudioQualityProbe.shared.info(for: song)
            if !Task.isCancelled { info = full }
        }
    }

    private func detail(_ info: AudioQualityInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(info.badgeTitle).font(.headline)
            Text(info.detail).font(.subheadline)
            if info.isLossless {
                Text(info.isHiRes
                     ? "Streamed as the original file. Your device or headphones may play it at a lower sample rate."
                     : "Streamed as the original file, bit for bit.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: 280, alignment: .leading)
        .presentationCompactAdaptation(.popover)
    }
}
