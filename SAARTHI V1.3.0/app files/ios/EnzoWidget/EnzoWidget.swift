import SwiftUI
import WidgetKit

// Enzo on the home screen and lock screen: one tap into his chat. Static:
// no data is shared with the app, so nothing needs an App Group (which free
// Apple ID signing doesn't allow). Taps open `saarthi://chat` links that the
// app's deep-link handler already understands.

struct EnzoEntry: TimelineEntry {
    let date: Date
    let mood: EnzoMood
}

/// One entry per face: now, and each time of day the face changes, for a
/// day ahead. WidgetKit asks again after the last one.
struct EnzoProvider: TimelineProvider {
    func placeholder(in context: Context) -> EnzoEntry {
        EnzoEntry(date: Date(), mood: .day)
    }

    func getSnapshot(in context: Context, completion: @escaping (EnzoEntry) -> Void) {
        let now = Date()
        completion(EnzoEntry(date: now, mood: .at(now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EnzoEntry>) -> Void) {
        var date = Date()
        var entries = [EnzoEntry(date: date, mood: .at(date))]
        for _ in 0..<3 {
            date = EnzoMood.nextChange(after: date)
            entries.append(EnzoEntry(date: date, mood: .at(date)))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct EnzoWidgetView: View {
    let entry: EnzoEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content.enzoBackground(family == .systemSmall || family == .systemMedium ? EnzoColors.background(scheme) : nil)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemMedium:
            EnzoWideCard(mood: entry.mood, greeting: EnzoMood.greeting(at: entry.date))
        case .systemSmall:
            EnzoSmallCard(mood: entry.mood).widgetURL(EnzoLinks.chat)
        default:
            lockScreen.widgetURL(EnzoLinks.chat)
        }
    }

    @ViewBuilder private var lockScreen: some View {
        if #available(iOSApplicationExtension 16.0, *) {
            ZStack {
                AccessoryWidgetBackground()
                EnzoLockFace(mood: entry.mood)
            }
        } else {
            EnzoLockFace(mood: entry.mood)
        }
    }
}

extension View {
    /// iOS 17 wants the background declared as the widget's container
    /// background (it removes it in StandBy and tinted modes); earlier
    /// versions just draw it behind.
    @ViewBuilder func enzoBackground(_ color: Color?) -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            containerBackground(for: .widget) { color ?? Color.clear }
        } else if let color {
            padding().background(color)
        } else {
            self
        }
    }
}

struct EnzoWidget: Widget {
    let kind = "EnzoWidget"

    private var families: [WidgetFamily] {
        if #available(iOSApplicationExtension 16.0, *) {
            return [.systemMedium, .systemSmall, .accessoryCircular]
        }
        return [.systemMedium, .systemSmall]
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: EnzoProvider()) { entry in
            EnzoWidgetView(entry: entry)
        }
        .configurationDisplayName("Ask Enzo")
        .description("Talk to Enzo from your home screen. Tap the mic to start speaking.")
        .supportedFamilies(families)
    }
}

@main
struct EnzoWidgetBundle: WidgetBundle {
    var body: some Widget {
        EnzoWidget()
    }
}
