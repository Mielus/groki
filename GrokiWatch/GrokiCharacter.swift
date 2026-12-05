import SwiftUI

// The character is the assistant's face, without needs, levels or growth rules.
enum GrokiCharacterState: Equatable, Sendable {
    case idle
    case listening
    case thinking
    case response(AssistantMood)

    var mood: AssistantMood {
        switch self {
        case .idle, .listening: .happy
        case .thinking: .thinking
        case .response(let mood): mood
        }
    }

    var label: String {
        switch self {
        case .idle: "Mantén pulsado para hablar"
        case .listening: "Te escucho"
        case .thinking: "Estoy en ello"
        case .response(let mood):
            switch mood {
            case .happy: "Contento"
            case .thinking: "Pensando"
            case .sad: "Triste"
            case .sleepy: "Con sueño"
            case .surprised: "Sorprendido"
            case .love: "Con cariño"
            }
        }
    }
}

// Drawn entirely with SwiftUI. The reference is a blue display with two
// black capsule eyes inside a dark circular bezel, without a body or mouth.
struct GrokiCharacter: View {
    let state: GrokiCharacterState
    var isSpeaking = false
    var allowsAnimation = true
    var theme: GrokiTheme = .azul
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var palette: GrokiPalette { GrokiPalette(theme) }
    private let ink = Color(red: 0.005, green: 0.018, blue: 0.045)

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1.0 / 20.0,
                                    paused: !allowsAnimation || reduceMotion || scenePhase != .active)) { context in
                let time = !allowsAnimation || reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                drawing(time: time)
                    .frame(width: 190, height: 190)
                    .scaleEffect(min(geometry.size.width, geometry.size.height) / 190)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
        .accessibilityHidden(true)
    }

    private func drawing(time: Double) -> some View {
        let breathing = reduceMotion ? 0 : sin(time * 1.6)
        let speechPulse = isSpeaking && !reduceMotion ? (sin(time * 9) + 1) / 2 : 0
        let tilt = reduceMotion ? 0 : sin(time * 0.75) * (state == .listening ? 1.5 : 3.0)
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [palette.main.opacity(0.26 + speechPulse * 0.10), .clear],
                                     center: .center, startRadius: 55, endRadius: 95))
                .frame(width: 190, height: 190)
            ZStack {
                // Thick, softly lit housing, as in the supplied photograph.
                Circle()
                    .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.13, blue: 0.18),
                                                   Color(red: 0.012, green: 0.018, blue: 0.03), .black],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 176, height: 176)
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.25), .black, .white.opacity(0.08)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.3)
                    }
                    .shadow(color: .black.opacity(0.6), radius: 5, y: 5)
                Circle()
                    .fill(.black)
                    .frame(width: 143, height: 143)
                Circle()
                    .fill(RadialGradient(colors: [palette.highlight, palette.main, palette.shade],
                                         center: .init(x: 0.35, y: 0.29), startRadius: 2, endRadius: 145))
                    .frame(width: 137, height: 137)
                    .overlay {
                        Circle().strokeBorder(palette.rim.opacity(0.45), lineWidth: 0.8)
                    }
                eyes(time: time, speechPulse: speechPulse)
                    .offset(x: gazeX(time), y: state.mood == .thinking ? -9 : state.mood == .sad ? 5 : 0)
                if state.mood == .thinking {
                    HStack(spacing: 6) {
                        ForEach(0..<3) { index in
                            Circle().fill(ink.opacity(0.6))
                                .frame(width: 4, height: 4)
                                .opacity(reduceMotion ? 1 : 0.3 + 0.7 * (sin(time * 3 - Double(index)) + 1) / 2)
                        }
                    }.offset(y: 38)
                }
            }
            .rotationEffect(.degrees(tilt))
            .scaleEffect(1 + breathing * 0.012 + speechPulse * 0.009)
            .offset(y: breathing * 2)
        }
    }

    private func gazeX(_ time: Double) -> Double {
        guard !reduceMotion, state != .listening else { return 0 }
        if state.mood == .sleepy { return 0 }
        // A slow glance and return, rather than constant darting eyes.
        let cycle = time.truncatingRemainder(dividingBy: 10)
        guard cycle > 3, cycle < 7 else { return 0 }
        return sin((cycle - 3) / 4 * .pi) * (state.mood == .thinking ? 10 : 5)
    }

    private func blinkScale(_ time: Double) -> Double {
        guard !reduceMotion else { return 1 }
        let phase = time.truncatingRemainder(dividingBy: 4.8)
        guard phase < 0.24 else { return 1 }
        return max(0.10, abs(phase - 0.12) / 0.12)
    }

    private func eyes(time: Double, speechPulse: Double) -> some View {
        HStack(spacing: 25) {
            eye(side: -1, time: time, speechPulse: speechPulse)
            eye(side: 1, time: time, speechPulse: speechPulse)
        }
        .foregroundStyle(ink)
        .scaleEffect(y: blinkScale(time))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: state)
    }

    @ViewBuilder
    private func eye(side: Double, time: Double, speechPulse: Double) -> some View {
        if state.mood == .love {
            GrokiHeart().frame(width: 23, height: 24)
                .scaleEffect(reduceMotion ? 1 : 1 + sin(time * 2.5) * 0.06)
        } else if state.mood == .sleepy {
            Capsule().frame(width: 21, height: 5)
                .rotationEffect(.degrees(side * -6))
        } else if state == .response(.happy) && !isSpeaking {
            GrokiHappyEye()
                .stroke(style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .frame(width: 18, height: 13)
        } else {
            Capsule()
                .frame(width: state.mood == .surprised ? 22 : 16,
                       height: (state == .listening ? 38 : state.mood == .surprised ? 39 : state.mood == .sad ? 23 : 33)
                        - speechPulse * 6)
                .rotationEffect(.degrees(state.mood == .sad ? side * -15 : 9))
        }
    }
}

/// Tones of the character's screen derived from one theme colour.
/// `.azul` reproduces the original hand-picked blues.
struct GrokiPalette {
    let main: Color
    let highlight: Color
    let shade: Color
    let rim: Color
    /// Lighter tint for text and controls around the character.
    let accent: Color

    init(_ theme: GrokiTheme) {
        let c = theme.rgb
        func tone(_ transform: (Double) -> Double) -> Color {
            Color(red: min(max(transform(c.red), 0), 1),
                  green: min(max(transform(c.green), 0), 1),
                  blue: min(max(transform(c.blue), 0), 1))
        }
        main = tone { $0 }
        highlight = tone { $0 + 0.07 }
        shade = tone { $0 * 0.68 }
        rim = tone { $0 + 0.12 }
        accent = tone { $0 + (1 - $0) * 0.37 }
    }
}

private struct GrokiHappyEye: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.height * 0.8))
            path.addQuadCurve(to: CGPoint(x: rect.width, y: rect.height * 0.8),
                              control: CGPoint(x: rect.midX, y: -rect.height * 0.7))
        }
    }
}

private struct GrokiHeart: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.height))
            path.addCurve(to: CGPoint(x: rect.midX, y: rect.height * 0.2),
                          control1: CGPoint(x: -rect.width * 0.45, y: rect.height * 0.35),
                          control2: CGPoint(x: rect.width * 0.1, y: -rect.height * 0.35))
            path.addCurve(to: CGPoint(x: rect.midX, y: rect.height),
                          control1: CGPoint(x: rect.width * 0.9, y: -rect.height * 0.35),
                          control2: CGPoint(x: rect.width * 1.45, y: rect.height * 0.35))
            path.closeSubpath()
        }
    }
}
