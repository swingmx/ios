import SwiftUI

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

