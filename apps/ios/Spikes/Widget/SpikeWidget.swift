import SwiftUI
import WidgetKit

/// Shows the language the widget extension resolves after the app switches its own.
@main
struct SpikeWidgetBundle: WidgetBundle {
    var body: some Widget {
        SpikeWidget()
    }
}

struct SpikeEntry: TimelineEntry {
    let date: Date
}

struct SpikeProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpikeEntry { SpikeEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (SpikeEntry) -> Void) {
        completion(SpikeEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SpikeEntry>) -> Void) {
        completion(Timeline(entries: [SpikeEntry(date: .now)], policy: .never))
    }
}

struct SpikeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SpikeWidget", provider: SpikeProvider()) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "widget.title", table: "SpikeStrings"))
                    .font(.headline)
                Text(verbatim: "bundle: \(Bundle.main.preferredLocalizations.first ?? "?")")
                Text(verbatim: "langs: \(Locale.preferredLanguages.first ?? "?")")
                Text(entry.date, style: .time)
            }
            .font(.caption)
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Spike language")
        .supportedFamilies([.systemSmall])
    }
}
