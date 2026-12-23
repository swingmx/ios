import SwiftUI

// The horizontal inset on album and artist screens. The Play button sits at it, and headers, track
// rows and card rows use it too so their leading edges line up with Play. 24 pt sits just inside the
// floating mini player's glass edge (about 20–21 pt in from the screen edge on iPhone), so rows line
// up with it and none of their edges show past its rim as they scroll under it.
enum DetailLayout {
    static let inset: CGFloat = 24
}

struct DetailPlayButtons: View {
    let play: () -> Void
    let shuffle: () -> Void
    // The second button, for a screen where shuffling makes no sense.
    var second = (title: "Shuffle", icon: "shuffle")
    @Environment(\.detailTint) private var tint

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                Label("Play", systemImage: "play.fill")
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: 160)
                    .foregroundStyle(tint == nil ? Color.white : Color.black.opacity(0.85))
            }
            .buttonStyle(DetailButtonStyle(prominent: true, accent: tint ?? .appAccent))

            Button(action: shuffle) {
                Label(second.title, systemImage: second.icon)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: 160)
            }
            .buttonStyle(DetailButtonStyle(prominent: false, accent: tint ?? .appAccent))
        }
        .padding(.horizontal, DetailLayout.inset)
    }
}

// Artist header controls: a large round Play between two smaller round buttons, Shuffle and
// Favorite, in the screen's colors like the capsule buttons.
struct DetailRoundPlayButtons: View {
    var isPlaying = false
    let play: () -> Void
    let shuffle: () -> Void
    let isFavorite: Bool
    let toggleFavorite: () -> Void
    @Environment(\.detailTint) private var tint

    var body: some View {
        HStack(spacing: 28) {
            side("shuffle", label: "Shuffle", action: shuffle)
            Button(action: play) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(tint == nil ? Color.white : Color.black.opacity(0.85))
                    .contentTransition(.symbolEffect(.replace))
                    .offset(x: isPlaying ? 0 : 2)
                    .frame(width: 76, height: 76)
                    .background(tint ?? .appAccent, in: .circle)
            }
            .buttonStyle(RoundPressStyle())
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            Button(action: toggleFavorite) {
                FavoriteHeart(isFavorite: isFavorite, on: .pink, off: tint ?? .appAccent)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(Color.primary.opacity(0.1), in: .circle)
            }
            .buttonStyle(RoundPressStyle())
            .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
        }
    }

    private func side(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(tint ?? .appAccent)
                .frame(width: 52, height: 52)
                .background(Color.primary.opacity(0.1), in: .circle)
        }
        .buttonStyle(RoundPressStyle())
        .accessibilityLabel(label)
    }
}

private struct RoundPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

// The fill for cards and pills on album and artist screens. Solid rather than glass for the same
// reason as DetailButtonStyle: glass showed as grey in the app switcher.
enum DetailCardFill {
    static let color = Color.primary.opacity(0.08)
}

// Solid capsules rather than glass, like Apple Music's. Glass is drawn live from the content behind
// it, which iOS stops doing for the app switcher snapshot: the buttons showed as grey there and faded
// back to blue on return.
private struct DetailButtonStyle: ButtonStyle {
    let prominent: Bool
    // Play's fill and Shuffle's label: the artwork's tint on detail screens, else the app accent.
    let accent: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(prominent ? Color.white : accent)
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
            .background(prominent ? accent : Color.primary.opacity(0.1), in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct DetailScrollTitle: ViewModifier {
    let title: String
    let threshold: CGFloat
    @State private var shows = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top > threshold
            } action: { _, now in
                withAnimation(.easeInOut(duration: 0.2)) { shows = now }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(shows ? 1 : 0)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    func detailScrollTitle(_ title: String, after threshold: CGFloat) -> some View {
        modifier(DetailScrollTitle(title: title, threshold: threshold))
    }
}

struct DetailFooter: View {
    var date: String?
    let songCount: Int
    let totalSeconds: Int
    var copyright: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let date { Text(date) }
            Text("\(songCount) \(songCount == 1 ? "Song" : "Songs"), \(Self.duration(totalSeconds))")
            if let copyright, !copyright.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(copyright)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }

    static func duration(_ s: Int) -> String {
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? "\(h) hr \(m) min" : "\(max(1, m)) minutes"
    }
}

// The "Stats" row on artist and album screens: listening stats the server computes for a group of tracks.
struct StatsRow: View {
    let listening: Listening
    // Tints stat icons; the screen's artist or album color.
    let color: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Stats")
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .padding(.horizontal, DetailLayout.inset)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    if let rank = listening.rank {
                        rankCard(rank)
                    }
                    card(icon: "clock.fill", value: Self.time(listening.playduration), text: "listened all time")
                    card(icon: "play.fill", value: Self.plays(listening.playcount),
                         text: listening.lastplayedAgo.map { "last played \($0)" } ?? "not played yet")
                    if let album = listening.topAlbum {
                        card(image: album.image, value: album.title,
                             text: "top album (\(Self.time(album.playduration)))")
                    }
                    if let work = listening.topWork {
                        card(icon: "music.quarternote.3", value: work.title,
                             text: "top work (\(Self.time(work.playduration)))")
                    }
                    if let track = listening.topTrack {
                        card(image: track.image, value: track.title,
                             text: "top track (\(Self.time(track.playduration)))")
                    }
                }
                .padding(.horizontal, DetailLayout.inset)
            }
        }
    }

    private func rankCard(_ rank: Listening.Rank) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(rank.of == "albums" ? "Album rank" : rank.of == "composers" ? "Composer rank" : "Artist rank")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("#\(rank.position)")
                .font(.system(size: 42, weight: .heavy))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text("of \(rank.total) \(rank.total == 1 ? String(rank.of.dropLast()) : rank.of)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(width: 150, height: 130, alignment: .topLeading)
        .background(alignment: .bottomTrailing) {
            Text("\(rank.position)")
                .font(.system(size: 136, weight: .heavy))
                .foregroundStyle(Color.primary.opacity(0.035))
                .fixedSize()
                .offset(x: 6, y: 36)
                .accessibilityHidden(true)
        }
        .background(DetailCardFill.color)
        .clipShape(.rect(cornerRadius: 20))
    }

    private func card(icon: String? = nil, image: String? = nil, value: String, text: String) -> some View {
        let accent = color.flatMap { Color(rgbString: $0) } ?? .appAccent
        return VStack(alignment: .leading, spacing: 0) {
            if let image, !image.isEmpty {
                Img(url: API.shared.img(image, size: "small"), radius: 6)
                    .frame(width: 32, height: 32)
            } else {
                Image(systemName: icon ?? "music.note")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(accent.gradient, in: .circle)
            }
            Spacer(minLength: 12)
            Text(value)
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(14)
        .frame(width: 150, height: 130, alignment: .topLeading)
        .background(DetailCardFill.color, in: .rect(cornerRadius: 20))
    }

    static func time(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60
        if h > 0 { return "\(h) hr \(m) min" }
        return "\(m) \(m == 1 ? "minute" : "minutes")"
    }

    static func plays(_ count: Int) -> String {
        "\(count) \(count == 1 ? "play" : "plays")"
    }
}
