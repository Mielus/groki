import SwiftUI
import WidgetKit

private struct GrokiEntry: TimelineEntry {
    let date: Date
    let snapshot: GrokiSnapshot
}

private struct GrokiProvider: TimelineProvider {
    func placeholder(in context: Context) -> GrokiEntry {
        GrokiEntry(date: .now, snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (GrokiEntry) -> Void) {
        completion(GrokiEntry(date: .now, snapshot: context.isPreview ? .placeholder : GrokiSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GrokiEntry>) -> Void) {
        // No network and no credentials here: the watch app writes the snapshot and asks for a reload.
        completion(Timeline(entries: [GrokiEntry(date: .now, snapshot: GrokiSnapshot.load())], policy: .never))
    }
}

private struct GrokiWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GrokiEntry

    private var snapshot: GrokiSnapshot { entry.snapshot }
    private var color: Color {
        let c = snapshot.theme.rgb
        return Color(red: c.red, green: c.green, blue: c.blue)
    }

    private var caption: String {
        if snapshot.isWorking { return snapshot.text ?? "Estoy en ello…" }
        if snapshot.pendingCount > 0 { return "\(snapshot.pendingCount) en cola" }
        return snapshot.text ?? "Toca para hablar"
    }

    var body: some View {
        content
            .containerBackground(for: .widget) { Color.black }
            .widgetURL(URL(string: "groki://talk"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Groki. \(caption). Toca para hablar")
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            WidgetFace(mood: snapshot.mood, isWorking: snapshot.isWorking, color: color).padding(3)
        case .accessoryCorner:
            WidgetFace(mood: snapshot.mood, isWorking: snapshot.isWorking, color: color)
                .widgetLabel { Text(caption).privacySensitive() }
        case .accessoryInline:
            Label {
                Text(caption).privacySensitive()
            } icon: {
                Image(systemName: snapshot.isWorking ? "ellipsis.bubble.fill" : "bubble.left.fill")
            }
        default:
            HStack(spacing: 8) {
                WidgetFace(mood: snapshot.mood, isWorking: snapshot.isWorking, color: color)
                    .frame(width: 42, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("GROKI").font(.headline)
                        if snapshot.pendingCount > 0 {
                            Image(systemName: "icloud.slash").font(.caption2)
                        }
                    }
                    .widgetAccentable()
                    Text(caption)
                        .font(.caption)
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                        .privacySensitive()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A simplified, static version of the in-app character that changes with the mood.
private struct WidgetFace: View {
    let mood: AssistantMood
    let isWorking: Bool
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            ZStack {
                Circle()
                    .stroke(.primary.opacity(0.45), lineWidth: size * 0.025)
                    .frame(width: size * 0.96, height: size * 0.96)
                Circle()
                    .fill(color)
                    .frame(width: size * 0.80, height: size * 0.80)
                eyes(size: size)
                    .foregroundStyle(.black)
                    .offset(y: mood == .thinking || isWorking ? -size * 0.06 : 0)
                if isWorking {
                    HStack(spacing: size * 0.05) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().frame(width: size * 0.05, height: size * 0.05)
                        }
                    }
                    .foregroundStyle(.black.opacity(0.6))
                    .offset(y: size * 0.2)
                }
            }
            .frame(width: size, height: size)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .widgetAccentable()
    }

    @ViewBuilder
    private func eyes(size: CGFloat) -> some View {
        let spacing = size * 0.17
        switch isWorking ? .thinking : mood {
        case .love:
            HStack(spacing: spacing * 0.6) {
                Image(systemName: "heart.fill").font(.system(size: size * 0.16))
                Image(systemName: "heart.fill").font(.system(size: size * 0.16))
            }
        case .sleepy:
            HStack(spacing: spacing) {
                Capsule().frame(width: size * 0.12, height: size * 0.03)
                Capsule().frame(width: size * 0.12, height: size * 0.03)
            }
        case .happy:
            HStack(spacing: spacing) {
                HappyEye().stroke(style: StrokeStyle(lineWidth: size * 0.04, lineCap: .round))
                    .frame(width: size * 0.11, height: size * 0.08)
                HappyEye().stroke(style: StrokeStyle(lineWidth: size * 0.04, lineCap: .round))
                    .frame(width: size * 0.11, height: size * 0.08)
            }
        case .sad:
            HStack(spacing: spacing) {
                Capsule().frame(width: size * 0.09, height: size * 0.15).rotationEffect(.degrees(15))
                Capsule().frame(width: size * 0.09, height: size * 0.15).rotationEffect(.degrees(-15))
            }
        case .surprised:
            HStack(spacing: spacing) {
                Capsule().frame(width: size * 0.12, height: size * 0.25)
                Capsule().frame(width: size * 0.12, height: size * 0.25)
            }
        case .thinking:
            HStack(spacing: spacing) {
                Capsule().frame(width: size * 0.095, height: size * 0.22).rotationEffect(.degrees(9))
                Capsule().frame(width: size * 0.095, height: size * 0.22).rotationEffect(.degrees(9))
            }
        }
    }
}

private struct HappyEye: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.height * 0.8))
            path.addQuadCurve(to: CGPoint(x: rect.width, y: rect.height * 0.8),
                              control: CGPoint(x: rect.midX, y: -rect.height * 0.7))
        }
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
        .description("El ánimo de Groki y su última respuesta. Toca para hablar.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}
