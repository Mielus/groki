import SwiftUI
import WidgetKit

private struct GrokiEntry: TimelineEntry {
    let date: Date
}

private struct GrokiProvider: TimelineProvider {
    func placeholder(in context: Context) -> GrokiEntry { GrokiEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (GrokiEntry) -> Void) {
        completion(GrokiEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GrokiEntry>) -> Void) {
        // Static launch shortcut: no polling, credentials or conversation data.
        completion(Timeline(entries: [GrokiEntry(date: .now)], policy: .never))
    }
}

private struct GrokiWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GrokiEntry

    var body: some View {
        Group {
            if family == .accessoryCircular {
                face.padding(4)
            } else {
                HStack(spacing: 9) {
                    face.frame(width: 43, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("GROKI")
                            .font(.headline)
                        Text("Hablar o escribir")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .containerBackground(for: .widget) { Color.black }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Groki. Abrir para hablar o escribir")
    }

    private var face: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                Circle()
                    .stroke(.primary.opacity(0.45), lineWidth: size * 0.025)
                    .frame(width: size * 0.96, height: size * 0.96)
                Circle()
                    .fill(.primary)
                    .frame(width: size * 0.80, height: size * 0.80)
                HStack(spacing: size * 0.17) {
                    Capsule().frame(width: size * 0.095, height: size * 0.22)
                        .rotationEffect(.degrees(9))
                    Capsule().frame(width: size * 0.095, height: size * 0.22)
                        .rotationEffect(.degrees(9))
                }
                .foregroundStyle(.black)
            }
            .frame(width: size, height: size)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .foregroundStyle(Color(red: 0.08, green: 0.65, blue: 1))
        .widgetAccentable()
    }
}

@main
struct GrokiWidget: Widget {
    let kind = "GrokiShortcut"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: GrokiProvider()) { entry in
            GrokiWidgetView(entry: entry)
        }
        .configurationDisplayName("Groki")
        .description("Tu asistente, a un toque. Habla o escribe al abrirlo.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}
