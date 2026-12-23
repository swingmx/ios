import Metal
import QuartzCore
import SwiftUI
import UIKit

struct NowPlayingFlowingLightBackground: View {
    private let player = AudioPlayer.shared
    @State private var isPlaying = false
    @State private var songID = 0
    @State private var clock = FlowClock()
    // How much faster the colors flow at the peak of a kick.
    private static let beatFlowGain = 6.0

    // The background's own clock: it runs at normal speed, faster on the beat, and can stand still.
    private final class FlowClock {
        private var last: Date?
        private(set) var time: TimeInterval = 0

        func advance(to date: Date, rate: Double) -> TimeInterval {
            // A long gap (the app was away, or paused) doesn't jump the colors.
            let dt = last.map { min(max(date.timeIntervalSince($0), 0), 0.1) } ?? 0
            last = date
            time += dt * rate
            return time
        }
    }
    @Environment(\.accessibilityDimFlashingLights)
    private var accessibilityDimFlashingLights
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion
    @Environment(\.isLuminanceReduced)
    private var isLuminanceReduced
    @Environment(\.scenePhase) private var scenePhase

    let palette: ArtworkFlowingLightPalette
    let motionIntensity: Double
    let saturation: Double
    let beatEffectsEnabled: Bool
    var isMotionPaused: Bool = false

    var body: some View {
        if FlowingLightMetalBackground.available, !Self.forcesSwiftUI {
            FlowingLightMetalBackground(
                palette: palette,
                motionIntensity: motionIntensity,
                saturation: saturation,
                beatEffectsEnabled: beatEffectsEnabled,
                isMotionPaused: isMotionPaused,
                paused: pausesAnimation,
                allowsBeat: allowsBeatEffects,
                reduceMotion: accessibilityReduceMotion
            )
            .onReceive(player.$playing) { isPlaying = $0 }
        } else {
            swiftUIBody
        }
    }

    // Measuring only: -perfSwiftUIBackground YES draws the old SwiftUI version, to compare.
    private static var forcesSwiftUI: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "perfSwiftUIBackground")
        #else
        false
        #endif
    }

    @ViewBuilder
    private var swiftUIBody: some View {
        let colors = meshColors
        let luminousColor = color(
            from: palette.luminousRGB
        )

        // 30 fps while it pulses with the beat (a kick lasts a few frames), 20 fps for the slow flow.
        TimelineView(
            .animation(
                minimumInterval: allowsBeatEffects ? 1.0 / 30.0 : 1.0 / 20.0,
                paused: pausesAnimation
            )
        ) { context in
            let now = player.smoothTime(at: context.date)
            let vignettePulse = vignettePulse(
                at: now
            )
            // As in AMLL's background: the bass doesn't light anything up, it makes the colors flow
            // faster for a moment. With the lyrics open they stand still and move only on the beat.
            let calm = accessibilityReduceMotion || isMotionPaused ? 0.0 : 1.0
            let playbackTime = clock.advance(
                to: context.date,
                rate: calm + vignettePulse * Self.beatFlowGain
            )

            ZStack {
                MeshGradient(
                    width: ArtworkFlowingLightPalette.gridDimension,
                    height: ArtworkFlowingLightPalette.gridDimension,
                    points: meshPoints(
                        at: playbackTime
                    ),
                    colors: colors
                )
                .saturation(
                    max(saturation, 0)
                )
                .contrast(1.02)
                // The colors also swell in a little on each kick, the way AMLL's mesh zooms with the bass.
                // The swell rises over a tenth of a second and ebbs over about one, so it never flickers.
                .scaleEffect(1.03 + vignettePulse * 0.06)

                flowingLightFields(
                    at: playbackTime,
                    luminousColor: luminousColor,
                    secondaryColor: colors[5]
                )

                NowPlayingRhythmicVignette(
                    pulse: 0
                )
            }
        }
        .onReceive(player.$playing) { isPlaying = $0 }
        .onReceive(player.$current) { _ in songID = player.currentSongID }
    }

    private var pausesAnimation: Bool {
        ((isMotionPaused || accessibilityReduceMotion) && !allowsBeatEffects)
            || isLuminanceReduced
            || scenePhase != .active
            || !isPlaying
    }

    private var allowsBeatEffects: Bool {
        beatEffectsEnabled
            && isPlaying
            && !accessibilityReduceMotion
            && !accessibilityDimFlashingLights
            && !isLuminanceReduced
            && scenePhase == .active
            && !AMLLHeat.hot
    }

    private var meshColors: [Color] {
        palette.displayColorsRGB.map(color(from:))
    }

    private func color(
        from rgb: SIMD3<Double>
    ) -> Color {
        Color(
            red: rgb.x,
            green: rgb.y,
            blue: rgb.z
        )
    }

    // Eased so soft hits stay calm and only real kicks show.
    private func vignettePulse(
        at playbackTime: TimeInterval
    ) -> Double {
        guard allowsBeatEffects else { return 0 }
        let p = player.beatPulse(at: playbackTime)
        return p * p * (3 - 2 * p)
    }

    private func meshPoints(
        at playbackTime: TimeInterval
    ) -> [SIMD2<Float>] {
        let intensity = min(
            max(motionIntensity, 0),
            1.6
        )
        let travel = min(intensity * 1.25, 1.75)
        let motion = FlowingLightMotionField(
            songID: songID
        )
        let phase =
            playbackTime
                * (0.40 + intensity * 0.15)

        let topX = boundedPoint(
            0.5
                + motion.value(
                    at: phase,
                    channel: 0
                )
                    * 0.14
                    * travel
        )
        let leftY = boundedPoint(
            0.5
                + motion.value(
                    at: phase,
                    channel: 1
                )
                    * 0.13
                    * travel
        )
        let centerX = boundedPoint(
            0.5
                + motion.value(
                    at: phase,
                    channel: 2
                )
                    * 0.18
                    * travel
        )
        let centerY = boundedPoint(
            0.5
                + motion.value(
                    at: phase,
                    channel: 3
                )
                    * 0.18
                    * travel
        )
        let rightY = boundedPoint(
            0.5
                + motion.value(
                    at: phase,
                    channel: 4
                )
                    * 0.14
                    * travel
        )
        let bottomX = boundedPoint(
            0.5
                + motion.value(
                    at: phase,
                    channel: 5
                )
                    * 0.15
                    * travel
        )

        return [
            SIMD2(0, 0),
            SIMD2(topX, 0),
            SIMD2(1, 0),
            SIMD2(0, leftY),
            SIMD2(centerX, centerY),
            SIMD2(1, rightY),
            SIMD2(0, 1),
            SIMD2(bottomX, 1),
            SIMD2(1, 1),
        ]
    }

    private func boundedPoint(_ value: Double) -> Float {
        Float(min(max(value, 0.16), 0.84))
    }

    private func flowingLightFields(
        at playbackTime: TimeInterval,
        luminousColor: Color,
        secondaryColor: Color
    ) -> some View {
        let intensity = min(
            max(motionIntensity, 0),
            1.6
        )
        let travel = min(intensity * 2, 2.4)
        let motion = FlowingLightMotionField(
            songID: songID
        )
        let phase =
            playbackTime
                * (0.36 + intensity * 0.12)
        let primaryCenter = unitPoint(
            x:
                0.50
                    + motion.value(
                        at: phase,
                        channel: 6
                    )
                        * 0.30
                        * travel,
            y:
                0.38
                    + motion.value(
                        at: phase,
                        channel: 7
                    )
                        * 0.22
                        * travel
        )
        let secondaryCenter = unitPoint(
            x:
                0.50
                    + motion.value(
                        at: phase,
                        channel: 8
                    )
                        * 0.31
                        * travel,
            y:
                0.62
                    + motion.value(
                        at: phase,
                        channel: 9
                    )
                        * 0.23
                        * travel
        )
        let shadowCenter = unitPoint(
            x:
                0.50
                    + motion.value(
                        at: phase,
                        channel: 10
                    )
                        * 0.34
                        * travel,
            y:
                0.52
                    + motion.value(
                        at: phase,
                        channel: 11
                    )
                        * 0.27
                        * travel
        )
        let breathing =
            1
                + motion.value(
                    at: phase,
                    channel: 12
                ) * 0.10

        return NowPlayingFlowingLightFields(
            primaryCenter: primaryCenter,
            secondaryCenter: secondaryCenter,
            shadowCenter: shadowCenter,
            luminousColor: luminousColor,
            secondaryColor: secondaryColor,
            expansion: breathing
        )
    }

    private func unitPoint(
        x: Double,
        y: Double
    ) -> UnitPoint {
        UnitPoint(
            x: min(max(x, -0.5), 1.5),
            y: min(max(y, -0.5), 1.5)
        )
    }
}


// MARK: - Metal

// The same background drawn by Metal in one pass: the mesh as a fine triangle grid with its colors,
// then the two lights, the moving shadow and the vignette over it, all in the GPU. SwiftUI rebuilt
// the gradients, blend layers and geometry readers 30 times a second on the main thread, which was
// most of the app's CPU with the player open.
struct FlowingLightMetalBackground: UIViewRepresentable {
    let palette: ArtworkFlowingLightPalette
    let motionIntensity: Double
    let saturation: Double
    let beatEffectsEnabled: Bool
    let isMotionPaused: Bool
    let paused: Bool
    let allowsBeat: Bool
    let reduceMotion: Bool

    func makeUIView(context: Context) -> FlowingLightMetalView { FlowingLightMetalView() }

    func updateUIView(_ v: FlowingLightMetalView, context: Context) {
        v.colors = palette.displayColorsRGB.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) }
        let l = palette.luminousRGB
        v.luminous = SIMD3<Float>(Float(l.x), Float(l.y), Float(l.z))
        v.motionIntensity = motionIntensity
        v.saturation = Float(max(saturation, 0))
        v.calm = reduceMotion || isMotionPaused
        v.allowsBeat = allowsBeat
        v.paused = paused
    }

    static var available: Bool { FlowingLightMetalView.pipeline != nil }
}

final class FlowingLightMetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    var colors: [SIMD3<Float>] = [] { didSet { if colors != oldValue { needsDraw = true } } }
    var luminous = SIMD3<Float>(1, 1, 1)
    var motionIntensity = 1.0
    var saturation: Float = 0.82
    var calm = false
    var allowsBeat = false { didSet { updateRate() } }
    var paused = true { didSet { if paused != oldValue { updateRunning() } } }

    private let player = AudioPlayer.shared
    private var link: CADisplayLink?
    private var flowTime = 0.0
    private var lastDate: Date?
    private var needsDraw = true
    private var songID = 0

    struct Shared {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let mesh: MTLRenderPipelineState
        let lights: MTLRenderPipelineState
    }

    static let pipeline: Shared? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let lib = try? device.makeLibrary(source: shaderSource, options: nil) else { return nil }
        func make(_ v: String, _ f: String) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: v)
            d.fragmentFunction = lib.makeFunction(name: f)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let mesh = make("meshVertex", "meshFragment"), let lights = make("quadVertex", "lightsFragment") else { return nil }
        return Shared(device: device, queue: queue, mesh: mesh, lights: lights)
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isUserInteractionEnabled = false
        metalLayer.device = Self.pipeline?.device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = false
        metalLayer.isOpaque = true
        // A soft gradient: a fraction of the screen's pixels looks the same and costs far less.
        metalLayer.contentsScale = 1
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { link?.invalidate() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = CGSize(width: max(1, bounds.width), height: max(1, bounds.height))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size; needsDraw = true; draw() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateRunning()
    }

    private func updateRunning() {
        if window != nil, !paused {
            if link == nil {
                let l = CADisplayLink(target: FlowingLightWeakTarget(self), selector: #selector(FlowingLightWeakTarget.tick))
                l.add(to: .main, forMode: .common)
                link = l
                updateRate()
            }
        } else {
            link?.invalidate()
            link = nil
            lastDate = nil
            needsDraw = true
            draw()
        }
    }

    // 30 fps while it pulses with the beat (a kick lasts a few frames), 20 fps for the slow flow.
    private func updateRate() {
        let fps: Float = allowsBeat ? 30 : 20
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: fps / 2, maximum: fps, preferred: fps)
    }

    fileprivate func tick() {
        let now = Date()
        let t = player.smoothTime(at: now)
        var pulse = 0.0
        if allowsBeat {
            let p = player.beatPulse(at: t)
            pulse = p * p * (3 - 2 * p)
        }
        let rate = (calm ? 0 : 1) + pulse * 6
        let dt = lastDate.map { min(max(now.timeIntervalSince($0), 0), 0.1) } ?? 0
        lastDate = now
        // Standing still and no beat: the last frame is still right.
        if dt * rate == 0, pulse == lastPulse, !needsDraw { return }
        flowTime += dt * rate
        lastPulse = pulse
        draw()
    }

    private var lastPulse = 0.0

    private struct MeshVertex { var pos: SIMD2<Float>; var color: SIMD4<Float> }
    private struct LightUniforms {
        var primaryCenter: SIMD2<Float>
        var secondaryCenter: SIMD2<Float>
        var shadowCenter: SIMD2<Float>
        var size: SIMD2<Float>
        var luminous: SIMD4<Float>
        var secondary: SIMD4<Float>
        var radius: Float
        var expansion: Float
        var saturation: Float
        var pad: Float = 0
    }

    private static let steps = 24

    private func draw() {
        guard let shared = Self.pipeline, colors.count == 9, bounds.width > 0,
              let drawable = metalLayer.nextDrawable(),
              let cmd = shared.queue.makeCommandBuffer() else { return }
        needsDraw = false
        songID = player.currentSongID
        let motion = FlowingLightMotionField(songID: songID)
        let intensity = min(max(motionIntensity, 0), 1.6)

        // The mesh's points, as NowPlayingFlowingLightBackground.meshPoints works them out.
        let travel = min(intensity * 1.25, 1.75)
        let phase = flowTime * (0.40 + intensity * 0.15)
        func bounded(_ v: Double) -> Float { Float(min(max(v, 0.16), 0.84)) }
        let topX = bounded(0.5 + motion.value(at: phase, channel: 0) * 0.14 * travel)
        let leftY = bounded(0.5 + motion.value(at: phase, channel: 1) * 0.13 * travel)
        let centerX = bounded(0.5 + motion.value(at: phase, channel: 2) * 0.18 * travel)
        let centerY = bounded(0.5 + motion.value(at: phase, channel: 3) * 0.18 * travel)
        let rightY = bounded(0.5 + motion.value(at: phase, channel: 4) * 0.14 * travel)
        let bottomX = bounded(0.5 + motion.value(at: phase, channel: 5) * 0.15 * travel)
        let points: [SIMD2<Float>] = [
            [0, 0], [topX, 0], [1, 0],
            [0, leftY], [centerX, centerY], [1, rightY],
            [0, 1], [bottomX, 1], [1, 1],
        ]
        let scale = Float(1.03 + lastPulse * 0.06)
        let vertices = Self.meshTriangles(points: points, colors: colors, scale: scale)

        // The lights, as flowingLightFields works them out.
        let lTravel = min(intensity * 2, 2.4)
        let lPhase = flowTime * (0.36 + intensity * 0.12)
        func unit(_ x: Double, _ y: Double) -> SIMD2<Float> {
            SIMD2(Float(min(max(x, -0.5), 1.5)), Float(min(max(y, -0.5), 1.5)))
        }
        let primary = unit(0.50 + motion.value(at: lPhase, channel: 6) * 0.30 * lTravel,
                           0.38 + motion.value(at: lPhase, channel: 7) * 0.22 * lTravel)
        let secondary = unit(0.50 + motion.value(at: lPhase, channel: 8) * 0.31 * lTravel,
                             0.62 + motion.value(at: lPhase, channel: 9) * 0.23 * lTravel)
        let shadow = unit(0.50 + motion.value(at: lPhase, channel: 10) * 0.34 * lTravel,
                          0.52 + motion.value(at: lPhase, channel: 11) * 0.27 * lTravel)
        let expansion = Float(1 + motion.value(at: lPhase, channel: 12) * 0.10)
        let s = colors[5]
        var u = LightUniforms(
            primaryCenter: primary, secondaryCenter: secondary, shadowCenter: shadow,
            size: SIMD2(Float(bounds.width), Float(bounds.height)),
            luminous: SIMD4(luminous, 1), secondary: SIMD4(s, 1),
            radius: Float(max(bounds.width, bounds.height)), expansion: expansion, saturation: saturation
        )

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.setRenderPipelineState(shared.mesh)
        // Its own buffer: more than 4 KB can't be handed over inline.
        let length = vertices.count * MemoryLayout<MeshVertex>.stride
        guard let buffer = vertices.withUnsafeBytes({ shared.device.makeBuffer(bytes: $0.baseAddress!, length: length) }) else {
            enc.endEncoding(); return
        }
        enc.setVertexBuffer(buffer, offset: 0, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<LightUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        enc.setRenderPipelineState(shared.lights)
        enc.setFragmentBytes(&u, length: MemoryLayout<LightUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    // A smooth surface through the 3 × 3 points and colors (Catmull-Rom across, then down), cut
    // into triangles fine enough that it reads as one gradient.
    private static func meshTriangles(points: [SIMD2<Float>], colors: [SIMD3<Float>], scale: Float) -> [MeshVertex] {
        func cr<T: SIMD>(_ p0: T, _ p1: T, _ p2: T, _ p3: T, _ t: Float) -> T where T.Scalar == Float {
            let t2 = t * t, t3 = t2 * t
            let a = (-t3 + 2 * t2 - t) * 0.5, b = (3 * t3 - 5 * t2 + 2) * 0.5
            let c = (-3 * t3 + 4 * t2 + t) * 0.5, d = (t3 - t2) * 0.5
            return p0 * a + p1 * b + p2 * c + p3 * d
        }
        // Along three values with the ends repeated: 0...1 over two segments.
        func along<T: SIMD>(_ v: [T], _ s: Float) -> T where T.Scalar == Float {
            let x = min(max(s, 0), 1) * 2
            let i = min(Int(x), 1)
            let t = x - Float(i)
            return i == 0 ? cr(v[0], v[0], v[1], v[2], t) : cr(v[0], v[1], v[2], v[2], t)
        }
        let n = steps
        // Each row's curve once per column, then down the columns: no arrays per vertex.
        var rowP = [SIMD2<Float>](repeating: .zero, count: 3 * (n + 1))
        var rowC = [SIMD3<Float>](repeating: .zero, count: 3 * (n + 1))
        for i in 0...n {
            let uu = Float(i) / Float(n)
            for r in 0..<3 {
                rowP[r * (n + 1) + i] = along([points[r * 3], points[r * 3 + 1], points[r * 3 + 2]], uu)
                rowC[r * (n + 1) + i] = along([colors[r * 3], colors[r * 3 + 1], colors[r * 3 + 2]], uu)
            }
        }
        var grid = [MeshVertex](repeating: MeshVertex(pos: .zero, color: .zero), count: (n + 1) * (n + 1))
        let lo = SIMD3<Float>(repeating: 0), hi = SIMD3<Float>(repeating: 1)
        for i in 0...n {
            let ps = [rowP[i], rowP[(n + 1) + i], rowP[2 * (n + 1) + i]]
            let cs = [rowC[i], rowC[(n + 1) + i], rowC[2 * (n + 1) + i]]
            for j in 0...n {
                let v = Float(j) / Float(n)
                let p = along(ps, v)
                let c = along(cs, v).clamped(lowerBound: lo, upperBound: hi)
                grid[j * (n + 1) + i] = MeshVertex(pos: SIMD2((p.x - 0.5) * 2 * scale, -(p.y - 0.5) * 2 * scale), color: SIMD4(c, 1))
            }
        }
        var out = [MeshVertex](repeating: MeshVertex(pos: .zero, color: .zero), count: n * n * 6)
        var k = 0
        for j in 0..<n {
            for i in 0..<n {
                let a = grid[j * (n + 1) + i], b = grid[j * (n + 1) + i + 1]
                let c = grid[(j + 1) * (n + 1) + i], d = grid[(j + 1) * (n + 1) + i + 1]
                out[k] = a; out[k + 1] = b; out[k + 2] = c; out[k + 3] = b; out[k + 4] = d; out[k + 5] = c
                k += 6
            }
        }
        return out
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct MeshVertex { float2 pos; float4 color; };
    struct MeshOut { float4 position [[position]]; float4 color; };
    struct Lights {
        float2 primaryCenter; float2 secondaryCenter; float2 shadowCenter; float2 size;
        float4 luminous; float4 secondary; float radius; float expansion; float saturation; float pad;
    };

    vertex MeshOut meshVertex(uint vid [[vertex_id]], constant MeshVertex *v [[buffer(0)]]) {
        MeshOut o; o.position = float4(v[vid].pos, 0, 1); o.color = v[vid].color; return o;
    }

    // .saturation() then .contrast(1.02), as on the SwiftUI mesh.
    fragment float4 meshFragment(MeshOut in [[stage_in]], constant Lights &u [[buffer(0)]]) {
        float3 c = in.color.rgb;
        float l = dot(c, float3(0.2126, 0.7152, 0.0722));
        c = mix(float3(l), c, u.saturation);
        c = (c - 0.5) * 1.02 + 0.5;
        return float4(saturate(c), 1);
    }

    struct QuadOut { float4 position [[position]]; float2 uv; };
    vertex QuadOut quadVertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid & 1) ? 1 : -1, (vid & 2) ? -1 : 1);
        QuadOut o; o.position = float4(p, 0, 1); o.uv = float2((p.x + 1) * 0.5, (1 - p.y) * 0.5); return o;
    }

    // Stops of a radial gradient: (location, opacity) pairs, color mixed by the caller.
    static float ramp(float d, float4 loc, float4 a) {
        if (d <= loc.x) return a.x;
        if (d <= loc.y) return mix(a.x, a.y, (d - loc.x) / (loc.y - loc.x));
        if (d <= loc.z) return mix(a.y, a.z, (d - loc.y) / (loc.z - loc.y));
        if (d <= loc.w) return mix(a.z, a.w, (d - loc.z) / (loc.w - loc.z));
        return 0;
    }

    static float3 screen(float3 d, float3 s, float a) { return mix(d, 1 - (1 - d) * (1 - s), a); }

    fragment float4 lightsFragment(QuadOut in [[stage_in]], constant Lights &u [[buffer(0)]], float4 dst [[color(0)]]) {
        float2 px = in.uv * u.size;
        float3 c = dst.rgb;

        // primary light: the luminous color, screen, opacity 0.28
        float d1 = distance(px, u.primaryCenter * u.size) / max(1.0, u.radius * 0.92 * u.expansion);
        float a1 = ramp(d1, float4(0, 0.28, 0.60, 0.86), float4(0.48, 0.18, 0.07, 0));
        c = screen(c, u.luminous.rgb, a1 * 0.28);

        // secondary light: white into the secondary color, screen, opacity 0.22
        float r2 = u.radius * 0.82 * (1 + (u.expansion - 1) * 0.55);
        float d2 = distance(px, u.secondaryCenter * u.size) / max(1.0, r2);
        float a2 = ramp(d2, float4(0, 0.30, 0.62, 0.88), float4(0.14, 0.13, 0.04, 0));
        float3 col2 = d2 < 0.30 ? mix(float3(1), u.secondary.rgb, d2 / 0.30) : u.secondary.rgb;
        c = screen(c, col2, a2 * 0.22);

        // moving shadow: black, multiply, opacity 0.32
        float d3 = distance(px, u.shadowCenter * u.size) / max(1.0, u.radius * 0.78);
        float a3 = ramp(d3, float4(0, 0.34, 0.66, 0.88), float4(0.56, 0.17, 0.04, 0));
        c = c * (1 - a3 * 0.32);

        // vignette (no pulse), from the middle out to half the diagonal
        float dv = distance(px, u.size * 0.5) / max(1.0, length(u.size) * 0.5);
        float av;
        if (dv <= 0.52) av = 0;
        else if (dv <= 0.78) av = mix(0.02, 0.12, (dv - 0.52) / 0.26);
        else av = mix(0.12, 0.27, saturate((dv - 0.78) / 0.22));
        if (dv <= 0.52) av = mix(0.0, 0.02, dv / 0.52);
        c = c * (1 - av);
        return float4(c, 1);
    }
    """
}

private final class FlowingLightWeakTarget: NSObject {
    weak var view: FlowingLightMetalView?
    init(_ v: FlowingLightMetalView) { view = v }
    @objc func tick(_ l: CADisplayLink) {
        if let view { view.tick() } else { l.invalidate() }
    }
}
