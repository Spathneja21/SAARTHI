import SwiftUI

// Enzo's widget faces and cards. Plain SwiftUI with no WidgetKit, so the
// same code also renders on a Mac for previews.

/// Which face Enzo wears, by the time of day.
enum EnzoMood {
    case day, happy, sleepy

    /// Happy in the morning (06–11), awake through the day (11–22), sleepy at
    /// night.
    static func at(_ date: Date, calendar: Calendar = .current) -> EnzoMood {
        let hour = calendar.component(.hour, from: date)
        if hour >= 6 && hour < 11 { return .happy }
        if hour >= 11 && hour < 22 { return .day }
        return .sleepy
    }

    /// The wide widget's hello, by the time of day.
    static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        if hour >= 6 && hour < 11 { return "Good morning!" }
        if hour >= 11 && hour < 17 { return "Good afternoon!" }
        if hour >= 17 && hour < 22 { return "Good evening!" }
        return "Still up?"
    }

    /// When the face or the greeting next changes: 06:00, 11:00, 17:00 or
    /// 22:00.
    static func nextChange(after date: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: date)
        let day = calendar.startOfDay(for: date)
        guard let next = [6, 11, 17, 22].first(where: { $0 > hour }) else {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: day)!
            return calendar.date(bySettingHour: 6, minute: 0, second: 0, of: tomorrow)!
        }
        return calendar.date(bySettingHour: next, minute: 0, second: 0, of: day)!
    }
}

/// Saarthi's colours (lib/shared/theme/palette.dart, saarthi_avatar.dart).
enum EnzoColors {
    static let head = Color(hex: 0xFF8032)
    static let frame = Color(hex: 0xFEFEFE)
    static let screen = Color(hex: 0x000000)
    static let eyes = Color(hex: 0x5CE1E6)
    static let navy = Color(hex: 0x33548A)
    static let mist = Color(hex: 0xEAEDF3)
    static let night = Color(hex: 0x232836)
    static let nightSurface = Color(hex: 0x2D3445)
    static let ink = Color(hex: 0x1F2A3F)
    static let skyBright = Color(hex: 0x9DC1F2)

    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? night : mist
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Enzo's head, drawn from the app's own geometry (saarthi_avatar.dart
/// `_Geo`, in its 672 × 485 design units): orange face, white pixel frame,
/// black screen, cyan eyes.
struct EnzoFace: View {
    var mood: EnzoMood

    static let aspect: CGFloat = 672 / 485

    var body: some View {
        Canvas { context, size in
            let s = min(size.width / 672, size.height / 485)
            let ox = (size.width - 672 * s) / 2
            let oy = (size.height - 485 * s) / 2
            func rect(_ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) -> Path {
                Path(CGRect(x: ox + l * s, y: oy + t * s, width: (r - l) * s, height: (b - t) * s))
            }
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                rect(x, y, x + w, y + h)
            }

            // The frame: four bars, leaving the corners open like pixels.
            for bar in [
                rect(0.90, 34.52, 36.59, 450.32), rect(635.41, 34.52, 671.10, 450.32),
                rect(36.56, 0.42, 635.37, 34.54), rect(36.56, 450.29, 635.37, 484.41),
            ] {
                context.fill(bar, with: .color(EnzoColors.frame))
            }
            context.fill(rect(36.59, 34.52, 635.41, 450.27), with: .color(EnzoColors.head))
            context.fill(rect(82.32, 93.60, 579.51, 319.68), with: .color(EnzoColors.screen))

            let eyes = GraphicsContext.Shading.color(EnzoColors.eyes)
            let xs: [CGFloat] = [184.825, 476.835]
            let cy: CGFloat = 206.545
            switch mood {
            case .day:
                for x in xs { context.fill(box(x - 31.285, cy - 68.065, 62.57, 136.13), with: eyes) }
            case .happy:
                // "∩": closed, smiling eyes built from pixel bars.
                let w: CGFloat = 62.57 + 44, bar: CGFloat = 28, leg: CGFloat = 60
                for x in xs {
                    let c = cy - 6
                    context.fill(box(x - w / 2 + bar, c - bar, w - 2 * bar, bar), with: eyes)
                    context.fill(box(x - w / 2, c - bar / 2, bar, leg), with: eyes)
                    context.fill(box(x + w / 2 - bar, c - bar / 2, bar, leg), with: eyes)
                }
            case .sleepy:
                for x in xs { context.fill(box(x - 38.285, cy + 38 - 8, 76.57, 16), with: eyes) }
            }
        }
        .aspectRatio(EnzoFace.aspect, contentMode: .fit)
        .accessibilityLabel("Enzo")
    }
}

enum EnzoLinks {
    static let chat = URL(string: "saarthi://chat")!
    static let voice = URL(string: "saarthi://chat?voice=1")!
}

/// Geist, bundled with the widget; the system font if it didn't load.
func geist(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
    let name = weight == .semibold ? "Geist-SemiBold" : "Geist-Medium"
    #if canImport(UIKit)
    if UIFont(name: name, size: size) != nil { return .custom(name, size: size) }
    #else
    if NSFont(name: name, size: size) != nil { return .custom(name, size: size) }
    #endif
    return .system(size: size, weight: weight)
}

/// The wide widget: Enzo and a hello on top, then a pill to type into and
/// a mic to talk, the full width. Each part opens its own link.
struct EnzoWideCard: View {
    var mood: EnzoMood
    var greeting: String

    /// False only for Mac preview renders, which can't draw `Link`s.
    var interactive = true

    @Environment(\.colorScheme) private var scheme

    @ViewBuilder private func tap<V: View>(_ url: URL, @ViewBuilder _ label: () -> V) -> some View {
        if interactive { Link(destination: url, label: label) } else { label() }
    }

    var body: some View {
        let ink = scheme == .dark ? EnzoColors.mist : EnzoColors.ink
        VStack(spacing: 14) {
            tap(EnzoLinks.chat) {
                HStack(spacing: 14) {
                    EnzoFace(mood: mood).frame(width: 70)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(greeting)
                            .font(geist(18, weight: .semibold))
                            .foregroundColor(ink)
                        Text("How can I help you today?")
                            .font(geist(14))
                            .foregroundColor(ink.opacity(0.7))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            HStack(spacing: 0) {
                tap(EnzoLinks.chat) {
                    Text("Ask Enzo anything")
                        .font(geist(15))
                        .foregroundColor(.white.opacity(0.92))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, 18)
                        .contentShape(Rectangle())
                }
                tap(EnzoLinks.voice) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                        .padding(.trailing, 6)
                        .accessibilityLabel("Talk to Enzo")
                }
            }
            .frame(height: 52)
            .background(Capsule().fill(EnzoColors.navy))
        }
    }
}

/// The small widget: Enzo and "Ask Enzo". One link only (a small widget
/// can't have more), so it opens the chat rather than the mic.
struct EnzoSmallCard: View {
    var mood: EnzoMood
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            EnzoFace(mood: mood).frame(width: 84)
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.fill").font(.system(size: 12, weight: .semibold))
                Text("Ask Enzo").font(geist(15, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Capsule().fill(EnzoColors.navy))
        }
    }
}

/// The lock-screen circle: just the face. The system tints it.
struct EnzoLockFace: View {
    var mood: EnzoMood

    var body: some View {
        EnzoFace(mood: mood).padding(7)
    }
}
