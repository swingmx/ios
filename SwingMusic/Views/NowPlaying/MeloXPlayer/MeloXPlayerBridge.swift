import Combine
import SwiftUI
import CoreMotion
import LNPopupUI
import Observation
import AVFoundation
import MediaToolbox
import os

struct PlaybackBeatTimeline: Equatable {
    func vignettePulse(at time: TimeInterval) -> Double { 0 }
}

// Listens to the bass of the playing item and notes how strongly each moment hits, so the player
// background can pulse with the music. It runs in the audio render path, so it only keeps a one-pole
// low-pass and two running averages: no FFT, no allocation, no extra download.
final class BeatTap: @unchecked Sendable {
    private static let size = 256
    private let lock = OSAllocatedUnfairLock()
    private var times = [Double](repeating: -10, count: BeatTap.size)
    private var levels = [Float](repeating: 0, count: BeatTap.size)
    private var head = 0

    // Audio-thread state.
    fileprivate var usable = false
    fileprivate var interleaved = false
    fileprivate var channels = 1
    fileprivate var sampleRate = 44_100.0
    fileprivate var alpha: Float = 0.02
    fileprivate var low: Float = 0
    fileprivate var fast: Float = 0
    fileprivate var slow: Float = 0

    // How strongly the music hits at playback time t, 0…1. A kick swells in over a tenth of a second
    // and ebbs away over about a second, so the background breathes with the beat instead of flashing.
    func pulse(at t: Double) -> Double {
        lock.withLock {
            var best = 0.0
            for i in 0..<Self.size {
                let dt = t - times[i]
                guard dt >= 0, dt < 1.6 else { continue }
                let rise = min(dt / 0.12, 1)
                let swell = rise * rise * (3 - 2 * rise)
                best = max(best, Double(levels[i]) * swell * exp(-max(dt - 0.12, 0) / 0.45))
            }
            return best
        }
    }

    fileprivate func push(_ t: Double, _ level: Float) {
        lock.withLock {
            times[head] = t; levels[head] = level
            head = (head + 1) % Self.size
        }
    }

    fileprivate func configure(_ f: AudioStreamBasicDescription) {
        usable = f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
        print("🥁 Beat-Tap bereit: \(f.mSampleRate) Hz, \(f.mChannelsPerFrame) Kanäle, float \(usable), interleaved \(f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0)")
        interleaved = f.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        channels = max(1, Int(f.mChannelsPerFrame))
        sampleRate = f.mSampleRate > 0 ? f.mSampleRate : 44_100
        // Kick drums and bass live below ~150 Hz.
        alpha = Float(1 - exp(-2 * Double.pi * 150 / sampleRate))
        low = 0; fast = 0; slow = 0
    }

    // Reads ~23 ms at a time: the energy of the bass against its average over the last second and a
    // half, so loud and quiet songs pulse alike and a held bass note fades back to calm.
    fileprivate func analyze(_ abl: UnsafeMutableAudioBufferListPointer, frames: Int, start: Double) {
        guard usable, frames > 0, let data = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return }
        let stride = interleaved ? channels : 1
        let chunk = 1024
        let slowK = Float(1 - exp(-Double(chunk) / sampleRate / 1.5))
        var from = 0
        while from < frames {
            let n = min(chunk, frames - from)
            var sum: Float = 0
            for i in from..<(from + n) {
                low += alpha * (data[i * stride] - low)
                sum += low * low
            }
            let e = (sum / Float(n)).squareRoot()
            fast = e
            slow = slow == 0 ? e : slow + (e - slow) * slowK
            var level: Float = 0
            if slow > 0.002 { level = min(1, max(0, (fast / slow - 1.2) / 1.0)) }
            push(start + Double(from) / sampleRate, level)
            from += n
        }
    }

    private static var key: UInt8 = 0

    static func tap(of item: AVPlayerItem) -> BeatTap? {
        objc_getAssociatedObject(item, &key) as? BeatTap
    }

    // Puts a tap on the item's audio track. Taps don't work on HLS, but every stream here is a file.
    @MainActor
    static func attach(to item: AVPlayerItem) {
        guard tap(of: item) == nil else { return }
        let beat = BeatTap()
        objc_setAssociatedObject(item, &key, beat, .OBJC_ASSOCIATION_RETAIN)
        Task { @MainActor in
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else {
                print("🥁 Beat-Tap: keine Audiospur")
                return
            }
            var callbacks = MTAudioProcessingTapCallbacks(
                version: kMTAudioProcessingTapCallbacksVersion_0,
                clientInfo: Unmanaged.passRetained(beat).toOpaque(),
                init: { _, info, storage in storage.pointee = info },
                finalize: { tap in
                    Unmanaged<BeatTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
                },
                prepare: { tap, _, format in
                    Unmanaged<BeatTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                        .configure(format.pointee)
                },
                unprepare: nil,
                process: { tap, frames, _, buffers, framesOut, flagsOut in
                    var range = CMTimeRange()
                    guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) == noErr
                    else { return }
                    let beat = Unmanaged<BeatTap>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    let start = range.start.seconds
                    guard start.isFinite else { return }
                    beat.analyze(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee), start: start)
                })
            var out: MTAudioProcessingTap?
            guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                             kMTAudioProcessingTapCreationFlag_PreEffects, &out) == noErr,
                  let out else {
                Unmanaged.passUnretained(beat).release()
                print("🥁 Beat-Tap: konnte nicht angelegt werden")
                return
            }
            let params = AVMutableAudioMixInputParameters(track: track)
            params.audioTapProcessor = out
            let mix = AVMutableAudioMix()
            mix.inputParameters = [params]
            item.audioMix = mix
            print("🥁 Beat-Tap angehängt")
        }
    }
}

extension PlayerStore {
    private var p: AudioPlayer { AudioPlayer.shared }

    var duration: TimeInterval { p.total }
    var isLoading: Bool { handingOff }
    func togglePlayback() { p.toggle() }
    func next() async { p.next() }
    func previous() async { p.prev() }

    var isShuffled: Bool { shuffleOn }
    func toggleShuffle() { p.toggleShuffle() }
    var repeatMode: RepeatMode {
        switch loopMode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }
    func cycleRepeatMode() { p.cycleLoop() }

    var queueModeBadgeSystemImage: String? {
        if shuffleOn { return "shuffle" }
        if loopMode != .off { return repeatMode.systemImage }
        return nil
    }

    var queue: [Song] { queueTracks }
    var currentIndex: Int { queueIndex }
    var unplayedQueueIndices: [Int] {
        guard queueIndex + 1 < queueTracks.count else { return [] }
        return Array((queueIndex + 1) ..< queueTracks.count)
    }

    func playFromQueue(at index: Int) async { p.jump(to: index) }

    // `to` as in Array.move; a track can pass the current one, which keeps playing.
    func moveQueueItem(from: Int, to: Int) {
        let c = p.index
        guard p.queue.indices.contains(from), from != c, (0 ... p.queue.count).contains(to) else { return }
        RemoteControl.shared.move(from: from, to: to)
        var q = p.queue
        q.move(fromOffsets: [from], toOffset: to)
        setQueue(q, index: Self.indexAfterMove(current: c, from: from, to: to))
    }

    nonisolated static func indexAfterMove(current c: Int, from: Int, to: Int) -> Int {
        c - (from < c ? 1 : 0) + (to <= c ? 1 : 0)
    }

    func removeQueueItem(at i: Int) {
        let c = p.index
        guard p.queue.indices.contains(i), i != c else { return }
        RemoteControl.shared.remove(at: i)
        var q = p.queue
        q.remove(at: i)
        setQueue(q, index: i < c ? c - 1 : c)
    }

    // The list's copy updates now, not on the next run loop pass: a late update after a drop crashed the list.
    private func setQueue(_ q: [Track], index: Int) {
        p.queue = q
        p.index = index
        queueTracks = q
        queueIndex = index
    }

    func addToPlaybackQueue(_ song: Song) {
        p.addLast(song)
    }

    var isHeartModeActive: Bool { false }
    func disableHeartMode() {}
    var isListenTogetherSessionActive: Bool { false }
    var availablePlaybackQualities: [MusicQuality] { [] }
    var effectivePlaybackQuality: MusicQuality? { nil }
    func reloadCurrentSongForQualityChange() async {}
    var currentBeatTimeline: PlaybackBeatTimeline? { nil }
    func analyzeCurrentSongBeats() async {}
    func clearCurrentSongBeatAnalysis() {}
}

extension AppSettings {
    var lyricsStyle: LyricsStyle { .appleMusic }
    var playerBackgroundStyle: PlayerBackgroundStyle { .flowingLight }
    var playerScreenAwakeMode: PlayerScreenAwakeMode { .lyrics }
    var shrinksPausedArtwork: Bool { true }
    var appleMusicLyricsInterfaceAutoHideDelay: Double { 5.0 }
    var beatNetDebugEnabled: Bool { false }
    var playerBackgroundBeatEffectsEnabled: Bool { false }
    var playerBackgroundMotionIntensity: Double { 1.0 }
    var playerBackgroundSaturation: Double { 0.82 }
    var playerBackgroundBlur: Double { 90 }
    var rememberNowPlayingPage: Bool { false }
    var rememberedNowPlayingPage: String {
        get { NowPlayingPage.artwork.rawValue }
        set {}
    }
    var quality: MusicQuality {
        get { MusicQuality.allCases.first! }
        set {}
    }
}

@MainActor
@Observable
final class LyricsStore {
    static let shared = LyricsStore()

    var lyrics: [MXLyricLine] = []
    var errorMessage: String?

    func update(from parsed: ParsedLyrics?) {
        lyrics = parsed?.meloXLines ?? []
        errorMessage = nil
    }
}

struct ArtworkImage: View {
    let url: URL?
    var cornerRadius: CGFloat = 0
    var isPopupTransitionTarget: Bool = false

    var body: some View {
        Group {
            if let url {
                Img(urls: [url], radius: 0)
                    .popupTransitionTargetIf(isPopupTransitionTarget)
            } else {
                Color.white.opacity(0.08)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

private extension View {
    @ViewBuilder
    func popupTransitionTargetIf(_ isTarget: Bool) -> some View {
        if isTarget { popupTransitionTarget() } else { self }
    }
}

extension Track {
    var artworkURL: URL? {
        API.shared.img(image, size: "medium") ?? API.shared.img(image)
    }

    var largeArtworkURL: URL? {
        API.shared.img(image, size: "original") ?? artworkURL
    }
}

struct HeartModeNowPlayingBadge: View { var body: some View { EmptyView() } }
struct ListenTogetherNowPlayingBadge: View { var body: some View { EmptyView() } }
struct FloatingLyricsButton: View { var body: some View { EmptyView() } }

extension View {
    func keepsScreenAwake(_ isEnabled: Bool) -> some View {
        onChange(of: isEnabled, initial: true) { _, enabled in
            UIApplication.shared.isIdleTimerDisabled = enabled
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

// The album's moving cover over the still one on the player screen, looping while the song plays.
// It fades in once the video is on the phone; until then, or with "Animated Covers" off, the
// still cover shows.
struct MotionArtworkOverlay: View {
    let albumhash: String
    let isPlaying: Bool
    var cornerRadius: CGFloat = 0
    @AppStorage(AnimatedCover.settingKey) private var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var url: URL?

    var body: some View {
        ZStack {
            if enabled, !reduceMotion, let url {
                LoopingVideo(url: url, isPlaying: isPlaying)
                    .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.6), value: url)
        .task(id: albumhash + (enabled ? "1" : "0")) {
            url = nil
            guard enabled else { return }
            url = await AnimatedCover.serverVideo(albumhash: albumhash, square: true)
        }
    }
}

struct LoopingVideo: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var looper: AVPlayerLooper?
        var url: URL?
    }

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.playerLayer.videoGravity = .resizeAspectFill
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        if v.url != url {
            v.url = url
            // Silent and separate from the music: no audio, no sleep prevention, no AirPlay.
            let player = AVQueuePlayer()
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.allowsExternalPlayback = false
            player.audiovisualBackgroundPlaybackPolicy = .pauses
            v.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            v.playerLayer.player = player
        }
        if isPlaying { v.playerLayer.player?.play() } else { v.playerLayer.player?.pause() }
    }

    static func dismantleUIView(_ v: PlayerView, coordinator: ()) {
        v.playerLayer.player?.pause()
        v.looper = nil
        v.playerLayer.player = nil
    }
}

// Whether the player screen shows the moving cover across the whole top, like Apple Music; the
// square cover hides then.
@Observable
@MainActor
final class MotionCoverState {
    static let shared = MotionCoverState()
    // The album whose moving cover fills the top; only that album's square cover steps aside, so
    // the next track's cover stays in sight until its own moving one is ready.
    var fullScreenAlbum: String?
    // How far the cover carousel has been swiped from the playing track, in pages (signed). The
    // moving cover goes along, like the square one it stands in for.
    var swipe: CGFloat = 0
}

// The phone's tilt, for the 3D cover on the player screen: how far it leans left/right and
// forward/back from the angle it has been held at lately, so any holding angle is the rest point.
@Observable
@MainActor
final class DeviceTilt {
    static let shared = DeviceTilt()
    private(set) var x: Double = 0
    private(set) var y: Double = 0
    @ObservationIgnored private let manager = CMMotionManager()
    @ObservationIgnored private var users = 0
    @ObservationIgnored private var restX = 0.0
    @ObservationIgnored private var restY = 0.0
    @ObservationIgnored private var started = false

    func start() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        started = false
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            if !self.started { self.restX = g.x; self.restY = g.y; self.started = true }
            // The rest point follows slowly, so the cover settles back when the phone is held still.
            self.restX += (g.x - self.restX) * 0.01
            self.restY += (g.y - self.restY) * 0.01
            let tx = max(-1, min(1, (g.x - self.restX) / 0.25))
            let ty = max(-1, min(1, (g.y - self.restY) / 0.25))
            self.x += (tx - self.x) * 0.2
            self.y += (ty - self.y) * 0.2
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        x = 0; y = 0
    }
}

// The album cover across the top of the player screen, edge to edge, reaching down behind the
// title and fading into the background, like Apple Music. It is three-dimensional: with the
// depth map the server made, near parts move more than far ones as the phone tilts. On the way
// to lyrics or the queue it softens and fades out.
struct FullScreenMotionCover: View {
    let albumhash: String
    var image: String = ""
    let isPlaying: Bool
    let visible: Bool
    @AppStorage(AnimatedCover.settingKey) private var enabled = true
    @AppStorage(OnDeviceDepth.settingKey) private var onDevice = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cover: UIImage?
    @State private var depth: UIImage?
    // The album the loaded pictures belong to: a new track's album never shows the last one's.
    @State private var loadedFor: String?

    var body: some View {
        let ready = enabled && cover != nil && depth != nil && loadedFor == albumhash
        let shows = ready && visible
        GeometryReader { proxy in
            if let cover, let depth, ready {
                TiltedCover(cover: cover, depth: depth, width: proxy.size.width, tilts: shows && !reduceMotion)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.6),
                            .init(color: .black.opacity(0.5), location: 0.8),
                            .init(color: .clear, location: 1),
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .offset(x: -MotionCoverState.shared.swipe * proxy.size.width)
                    .opacity(shows ? 1 : 0)
                    .blur(radius: shows ? 0 : 24)
                    .scaleEffect(shows ? 1 : 1.08, anchor: .top)
                    .animation(shows ? .smooth(duration: 0.55) : .smooth(duration: 0.38), value: shows)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: shows, initial: true) { _, now in MotionCoverState.shared.fullScreenAlbum = now ? albumhash : nil }
        .onDisappear { MotionCoverState.shared.fullScreenAlbum = nil }
        .task(id: albumhash + (enabled ? "1" : "0") + (onDevice ? "d" : "")) {
            cover = nil; depth = nil
            guard enabled else { return }
            if onDevice, let made = await OnDeviceDepth.pair(albumhash: albumhash, image: image) {
                guard !Task.isCancelled else { return }
                cover = made.cover; depth = made.depth; loadedFor = albumhash
                return
            }
            async let c = AnimatedCover.serverFile(albumhash: albumhash, suffix: "-cover", ext: "jpg")
            async let d = AnimatedCover.serverFile(albumhash: albumhash, suffix: "-depth", ext: "png")
            let (cu, du) = await (c, d)
            guard let cu, let du, let ci = UIImage(contentsOfFile: cu.path), let di = UIImage(contentsOfFile: du.path) else { return }
            cover = ci; depth = di; loadedFor = albumhash
        }
    }
}

// The cover in 3D: a GPU shader (DepthParallax.metal) looks through the depth map for every pixel,
// so near parts move more than far ones as the phone tilts and cover what is behind them, without
// doubled edges. Only the tilt changes per frame.
private struct TiltedCover: View {
    let cover: UIImage
    let depth: UIImage
    let width: CGFloat
    let tilts: Bool
    private var tilt: DeviceTilt { .shared }

    var body: some View {
        let h = width * 4 / 3
        // Drawn a bit larger than the frame so shifted edges never show.
        let scale = max(width / cover.size.width, h / cover.size.height) * 1.08
        let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
        let amount = width * 0.06
        let tx = tilts ? tilt.x : 0, ty = tilts ? -tilt.y : 0
        Image(uiImage: cover).resizable()
            .frame(width: size.width, height: size.height)
            .layerEffect(ShaderLibrary.depthParallax(
                .image(Image(uiImage: depth)),
                .float2(size.width, size.height),
                .float2(tx, ty),
                .float(amount)
            ), maxSampleOffset: CGSize(width: amount, height: amount))
            .frame(width: width, height: h)
            .clipped()
            .onChange(of: tilts, initial: true) { _, on in on ? tilt.start() : tilt.stop() }
            .onDisappear { if tilts { tilt.stop() } }
    }
}
