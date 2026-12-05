import SwiftUI

enum WatchPanel: String, Identifiable {
    case history, shortcuts, settings, composer, reply, waiting, confirm
    var id: String { rawValue }
}

struct GrokiWatchView: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    @EnvironmentObject private var router: LaunchRouter
    @Environment(\.scenePhase) private var scenePhase
    @State private var panel: WatchPanel?
    @State private var useSystemDictationAfterDismiss = false
    @State private var pressBegan = false
    @State private var isHolding = false
    @State private var holdTimer: Task<Void, Never>?

    private var palette: GrokiPalette { GrokiPalette(configuration.settings.theme) }
    private let ink = Color(red: 0.015, green: 0.07, blue: 0.14)

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 4) {
                header
                avatar
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ticker
                bottomBar
            }
            .padding(.horizontal, 12)
            .padding(.top, 20)
            .padding(.bottom, geometry.size.height < 220 ? 6 : 11)
            .contentShape(Rectangle())
            // Buttons keep priority; anywhere else, press-and-hold talks and swipes navigate.
            .gesture(pressGesture)
        }
        .ignoresSafeArea(.container)
        .toolbar(.hidden)
        .background { backdrop }
        .fontDesign(.rounded)
        .tint(palette.accent)
        .sheet(item: $panel, onDismiss: panelDismissed) { item in
            panelView(item)
                .environmentObject(configuration)
                .environmentObject(assistant)
                .tint(palette.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            assistant.sceneChanged(isActive: phase == .active, isBackground: phase == .background)
            if phase == .background { assistant.cancelVoice(silently: true) }
            if phase == .active { processLaunchRequest() }
        }
        .onChange(of: configuration.configuration) { _, updated in
            panel = nil
            assistant.configurationChanged(isConfigured: updated != nil)
        }
        .onChange(of: configuration.settings) { _, _ in assistant.settingsChanged() }
        .onChange(of: assistant.isBusy) { _, busy in
            if !busy && panel == .waiting { panel = .reply }
        }
        .onChange(of: assistant.pendingConfirmation) { _, text in
            if text != nil { panel = .confirm }
        }
        .onChange(of: router.pending, initial: true) { _, _ in processLaunchRequest() }
        .onAppear {
            assistant.attach(configuration)
            assistant.sceneChanged(isActive: scenePhase == .active, isBackground: scenePhase == .background)
        }
    }

    // MARK: - Pieces

    private var backdrop: some View {
        ZStack {
            Color(red: 0.015, green: 0.035, blue: 0.06)
            RadialGradient(colors: [palette.main.opacity(isRecording ? 0.34 : 0.22), .clear],
                           center: .init(x: 0.5, y: 0.42), startRadius: 2, endRadius: 155)
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.3), value: isRecording)
    }

    private var isRecording: Bool { assistant.voicePhase == .recording }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    // watchOS already keeps the live time in the upper-right.
                    Text("GROKI")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(2.4)
                        .foregroundStyle(palette.accent)
                        .padding(.bottom, 3)
                    Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                        .textCase(.uppercase)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.accent.opacity(0.85))
                }
                Spacer(minLength: 0)
                if !assistant.queue.isEmpty {
                    Label("\(assistant.queue.count)", systemImage: "icloud.slash")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.orange)
                        .offset(y: 12)
                        .accessibilityLabel("\(assistant.queue.count) mensajes en cola")
                }
                Button { open(.settings) } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 34, height: 30)
                        .background(.white.opacity(0.07), in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ajustes")
                .offset(y: 12)
            }
            .padding(.horizontal, 3)
        }
    }

    private var avatar: some View {
        ZStack {
            if isRecording {
                Circle()
                    .strokeBorder(Color.red.opacity(0.75), lineWidth: 3)
                    .padding(2)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            GrokiCharacter(state: assistant.characterState, isSpeaking: assistant.isSpeaking,
                           theme: configuration.settings.theme)
                .scaleEffect(isHolding ? 1.04 : 1)
        }
        .animation(.spring(duration: 0.25), value: isHolding)
        .animation(.easeInOut(duration: 0.2), value: isRecording)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Groki. \(assistant.characterState.label)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Mantén pulsado para hablar y suelta para enviar. Toca para hablar sin mantener.")
        .accessibilityAction { quickPress() }
        .accessibilityAction(named: "Historial") { open(.history) }
        .accessibilityAction(named: "Atajos") { open(.shortcuts) }
    }

    private var tickerText: String {
        if configuration.configuration == nil { return "Conecta desde tu iPhone" }
        if isRecording { return isHolding || assistant.isHoldToTalk ? "Te escucho… suelta para enviar" : "Te escucho… toca para terminar" }
        if assistant.voicePhase == .permission { return "Preparando el micrófono…" }
        if assistant.isDictating { return "Te escucho…" }
        if assistant.isBusy || assistant.hasReply { return assistant.phrase }
        return "Mantén pulsado para hablar"
    }

    private var ticker: some View {
        Button {
            if assistant.isVoiceActive { assistant.cancelVoice() }
            else if configuration.configuration == nil { open(.settings) }
            else { open(assistant.isBusy ? .waiting : .reply) }
        } label: {
            HStack(spacing: 5) {
                if isRecording {
                    Circle().fill(.red).frame(width: 6, height: 6).accessibilityHidden(true)
                } else if assistant.isBusy {
                    ProgressView().controlSize(.mini).tint(palette.accent)
                } else if assistant.hasReply {
                    Circle().fill(palette.accent).frame(width: 5, height: 5).accessibilityHidden(true)
                }
                Text(tickerText)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(tickerText)
                    .transition(.push(from: .bottom))
                if assistant.isBusy && assistant.steps.count > 1 {
                    Text("\(assistant.steps.count)")
                        .font(.system(size: 9, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(palette.accent.opacity(0.25), in: Capsule())
                        .accessibilityLabel("\(assistant.steps.count) pasos")
                }
                Image(systemName: assistant.isVoiceActive ? "xmark" : "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(palette.accent)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            .clipped()
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.25), value: tickerText)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(assistant.isVoiceActive ? "Cancelar voz sin enviar" : tickerText)
        .accessibilityHint(assistant.isBusy ? "Ver los pasos" : "Leer la respuesta completa")
    }

    private var bottomBar: some View {
        HStack(spacing: 6) {
            roundButton("clock.arrow.circlepath", label: "Historial") { open(.history) }
            Button(action: quickPress) {
                HStack(spacing: 5) {
                    Image(systemName: primaryIcon)
                        .font(.system(size: 15, weight: .semibold))
                    Text(primaryTitle)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(ink)
                .background(LinearGradient(colors: [palette.accent, palette.main],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .primaryDoubleTapAction()
            .accessibilityHint("Con Doble toque también puedes empezar o terminar de hablar.")
            roundButton("bolt.fill", label: "Atajos") { open(.shortcuts) }
        }
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.accent)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.08), in: Circle())
                .overlay(Circle().strokeBorder(palette.accent.opacity(0.18), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var primaryTitle: String {
        if assistant.isBusy { return "Pasos" }
        if isRecording { return "Enviar" }
        if assistant.isVoiceActive || assistant.isDictating { return "Cancelar" }
        if assistant.isSpeaking { return "Callar" }
        return "Hablar"
    }

    private var primaryIcon: String {
        if assistant.isBusy { return "list.bullet" }
        if isRecording { return "arrow.up" }
        if assistant.isVoiceActive || assistant.isDictating { return "xmark" }
        if assistant.isSpeaking { return "speaker.slash.fill" }
        return "waveform"
    }

    // MARK: - Gestures

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !pressBegan {
                    pressBegan = true
                    scheduleHold()
                } else if !isHolding, abs(value.translation.width) > 12 || abs(value.translation.height) > 12 {
                    // Moving the finger turns the press into a swipe.
                    holdTimer?.cancel()
                }
            }
            .onEnded { value in
                holdTimer?.cancel()
                holdTimer = nil
                pressBegan = false
                if isHolding {
                    isHolding = false
                    assistant.finishVoice()
                    return
                }
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dy) > 35, abs(dy) > abs(dx) {
                    open(dy > 0 ? .history : .shortcuts)
                } else if abs(dx) < 12, abs(dy) < 12 {
                    quickPress()
                }
            }
    }

    private func scheduleHold() {
        holdTimer?.cancel()
        holdTimer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled, pressBegan else { return }
            beginHold()
        }
    }

    private func beginHold() {
        guard configuration.configuration != nil else {
            open(.settings)
            return
        }
        guard !assistant.isBusy || assistant.isRetryingQueue,
              !assistant.isVoiceActive, !assistant.isDictating else { return }
        isHolding = true
        assistant.startVoice(holdToTalk: true)
    }

    /// Quick press: start hands-free listening, or end whatever is in progress.
    private func quickPress() {
        if assistant.isBusy && !assistant.isRetryingQueue { open(.waiting) }
        else if isRecording { assistant.finishVoice() }
        else if assistant.isVoiceActive { assistant.cancelVoice() }
        else if assistant.isDictating { assistant.cancelDictation() }
        else if assistant.isSpeaking { assistant.stopSpeaking() }
        else if configuration.configuration == nil { open(.settings) }
        else { assistant.startVoice() }
    }

    // MARK: - Navigation

    private func open(_ destination: WatchPanel) {
        assistant.cancelVoice(silently: true)
        assistant.cancelDictation()
        panel = destination
    }

    private func panelDismissed() {
        if !assistant.isVoiceActive { assistant.endInput() }
        if assistant.pendingConfirmation != nil { assistant.confirmPending(send: false) }
        if useSystemDictationAfterDismiss {
            useSystemDictationAfterDismiss = false
            assistant.startDictation()
        }
    }

    private func processLaunchRequest() {
        guard scenePhase == .active, let request = router.pending else { return }
        router.pending = nil
        // `onChange(initial:)` can run before `onAppear`.
        assistant.attach(configuration)
        switch request {
        case .talk:
            panel = nil
            assistant.startVoice()
        case .send(let text):
            panel = nil
            assistant.submit(text)
        case .history:
            open(.history)
        case .shortcuts:
            open(.shortcuts)
        }
    }

    @ViewBuilder
    private func panelView(_ item: WatchPanel) -> some View {
        let close = { panel = nil }
        switch item {
        case .history:
            HistoryPanel(palette: palette, close: close)
        case .shortcuts:
            ShortcutsPanel(palette: palette, close: close,
                           openComposer: { panel = .composer },
                           openSystemDictation: {
                               useSystemDictationAfterDismiss = true
                               panel = nil
                           })
        case .settings:
            SettingsPanel(palette: palette, close: close,
                          openHistory: { panel = .history },
                          openSystemDictation: {
                              useSystemDictationAfterDismiss = true
                              panel = nil
                          })
        case .composer:
            ComposerPanel(palette: palette, close: close)
        case .reply:
            ReplyPanel(palette: palette, close: close)
        case .waiting:
            WaitingPanel(palette: palette)
        case .confirm:
            ConfirmPanel(palette: palette, close: close)
        }
    }
}

private extension View {
    /// Double Tap (Apple Watch Series 9 / Ultra 2 and later) runs the main button.
    @ViewBuilder
    func primaryDoubleTapAction() -> some View {
        if #available(watchOS 11.0, *) {
            handGestureShortcut(.primaryAction)
        } else {
            self
        }
    }
}
