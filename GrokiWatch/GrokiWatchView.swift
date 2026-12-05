import SwiftUI

struct GrokiWatchView: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    @Environment(\.scenePhase) private var scenePhase
    @State private var panel: Panel?
    @State private var draft = ""
    @State private var useSystemDictationAfterDismiss = false
    private enum Panel: String, Identifiable {
        case history, settings, composer, reply, waiting
        var id: String { rawValue }
    }
    private let sky = Color(red: 0.38, green: 0.78, blue: 1)
    private let ink = Color(red: 0.015, green: 0.07, blue: 0.14)

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 5) {
                header
                Button(action: primaryAction) {
                    GrokiCharacter(state: assistant.characterState, isSpeaking: assistant.isSpeaking)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(assistant.isBusy ? "Groki está trabajando. Ver estado" : "Tocar a Groki para hablar")
                .accessibilityHint("Graba tu voz desde Groki. Si ya está grabando, termina la frase")
                .simultaneousGesture(
                    DragGesture(minimumDistance: 40).onEnded { gesture in
                        if gesture.translation.height < -50,
                           abs(gesture.translation.height) > abs(gesture.translation.width) {
                            open(.history)
                        }
                    }
                )

                responsePreview
                HStack(spacing: 8) {
                    Button(action: primaryAction) {
                        HStack(spacing: 7) {
                            Image(systemName: primaryIcon)
                                .font(.system(size: 16, weight: .semibold))
                            Text(primaryTitle)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(ink)
                        .background(LinearGradient(colors: [Color(red: 0.65, green: 0.89, blue: 1), sky],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button { open(.composer) } label: {
                        Image(systemName: "keyboard")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(sky)
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.08), in: Circle())
                            .overlay(Circle().strokeBorder(sky.opacity(0.18), lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Escribir un mensaje")
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 20)
            .padding(.bottom, geometry.size.height < 220 ? 8 : 13)
        }
        .ignoresSafeArea(.container)
        .toolbar(.hidden)
        .background {
            ZStack {
                Color(red: 0.015, green: 0.035, blue: 0.06)
                RadialGradient(colors: [Color(red: 0.025, green: 0.14, blue: 0.26), .clear],
                               center: .init(x: 0.45, y: 0.43), startRadius: 2, endRadius: 155)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            }.ignoresSafeArea()
        }
        .fontDesign(.rounded)
        .sheet(item: $panel, onDismiss: {
            assistant.endInput()
            if useSystemDictationAfterDismiss {
                useSystemDictationAfterDismiss = false
                assistant.startDictation(configuration: configuration.configuration)
            }
        }) { item in
            switch item {
            case .history: history
            case .settings: settings
            case .composer: composer
            case .reply: reply
            case .waiting: waiting
            }
        }
        .onChange(of: scenePhase) { _, phase in
            assistant.sceneChanged(isActive: phase == .active)
            if phase == .background { assistant.cancelVoice() }
        }
        .onChange(of: configuration.configuration) { _, updated in
            panel = nil
            assistant.configurationChanged(isConfigured: updated != nil)
        }
        .onChange(of: assistant.isBusy) { _, busy in
            if !busy && panel == .waiting { panel = .reply }
        }
        .onAppear { assistant.sceneChanged(isActive: scenePhase == .active) }
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    // watchOS already keeps the live time in the upper-right.
                    Text("GROKI")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .tracking(2.4)
                        .foregroundStyle(sky)
                        .padding(.bottom, 3)
                    Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                        .textCase(.uppercase)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(sky.opacity(0.85))
                }
                Spacer(minLength: 0)
                Button { open(.settings) } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(sky)
                        .frame(width: 36, height: 32)
                        .background(.white.opacity(0.07), in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Opciones de Groki e historial")
                .offset(y: 12)
            }
            .padding(.horizontal, 3)
        }
    }

    private var responsePreview: some View {
        Button {
            if assistant.isVoiceActive { assistant.cancelVoice() }
            else if configuration.configuration == nil { open(.settings) }
            else { open(assistant.isBusy ? .waiting : .reply) }
        } label: {
            HStack(spacing: 5) {
                if assistant.voicePhase == .recording {
                    Circle().fill(.red).frame(width: 6, height: 6).accessibilityHidden(true)
                } else if assistant.isBusy {
                    ProgressView().controlSize(.mini).tint(sky)
                } else if assistant.hasReply {
                    Circle().fill(sky).frame(width: 5, height: 5).accessibilityHidden(true)
                }
                Text(configuration.configuration == nil ? "Conecta desde tu iPhone"
                     : assistant.isVoiceActive ? "\(assistant.voicePhase == .recording ? "Grabando…" : "Preparando tu voz…") Toca aquí para cancelar."
                     : assistant.isDictating ? "Te escucho…"
                     : assistant.hasReply || assistant.isBusy ? assistant.phrase : "Estoy aquí. Cuéntame.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: assistant.isVoiceActive ? "xmark" : "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(sky)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(assistant.isVoiceActive ? "Cancelar voz sin enviar" : assistant.isBusy ? "Ver estado de la petición" : "Leer respuesta completa")
    }

    private var primaryTitle: String {
        if assistant.isBusy { return "Ver progreso" }
        if assistant.voicePhase == .recording { return "Terminar" }
        if assistant.isVoiceActive || assistant.isDictating { return "Cancelar" }
        return "Hablar"
    }

    private var primaryIcon: String {
        if assistant.isBusy { return "ellipsis" }
        if assistant.voicePhase == .recording { return "stop.fill" }
        return assistant.isVoiceActive || assistant.isDictating ? "xmark" : "waveform"
    }

    private func primaryAction() {
        if assistant.isBusy { open(.waiting) }
        else if assistant.voicePhase == .recording { assistant.finishVoice() }
        else if assistant.isVoiceActive { assistant.cancelVoice() }
        else if assistant.isDictating { assistant.cancelDictation() }
        else { assistant.startVoice(configuration: configuration.configuration, bridge: configuration) }
    }

    private func open(_ destination: Panel) {
        assistant.cancelVoice()
        assistant.cancelDictation()
        panel = destination
    }

    private func voiceButton(_ text: String) -> some View {
        Button {
            if assistant.isSpeaking { assistant.stopSpeaking() }
            else { assistant.listen(to: text) }
        } label: {
            Label(assistant.isSpeaking ? "Detener voz" : "Escuchar",
                  systemImage: assistant.isSpeaking ? "stop.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 42)
        }
        .tint(sky)
    }

    private var reply: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        GrokiCharacter(state: assistant.characterState, isSpeaking: assistant.isSpeaking)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("GROKI").font(.system(size: 12, weight: .heavy)).tracking(2)
                            Text("Tu asistente").font(.caption2).foregroundStyle(sky)
                        }
                    }
                    Text(assistant.phrase).font(.body).fixedSize(horizontal: false, vertical: true)
                    voiceButton(assistant.phrase)
                    if let notice = assistant.speechNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    if assistant.canRetry {
                        Button("Reintentar envío") {
                            panel = nil
                            assistant.retry(configuration: configuration.configuration)
                        }.tint(sky)
                    }
                }.padding(.horizontal, 5)
            }
            .navigationTitle("Respuesta")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var waiting: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    GrokiCharacter(state: .thinking).frame(height: 90)
                    Text("Estoy en ello…").font(.headline)
                    if let since = assistant.waitingSince {
                        Text(since, style: .timer).monospacedDigit().foregroundStyle(sky)
                    }
                    Text("Puedes dejar esta pantalla abierta. Cuando tenga respuesta, aparecerá aquí.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Dejar de esperar") { assistant.stopWaiting() }
                    Text("Esto no cancela la tarea que ya está haciendo Grok Bot.")
                        .font(.caption2).foregroundStyle(.secondary)
                }.padding(.horizontal, 5)
            }
            .navigationTitle("Tu petición")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var composer: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Escribe a Groki", text: $draft)
                        .textContentType(.none)
                        .onChange(of: draft) { _, value in
                            if value.count > 500 { draft = String(value.prefix(500)) }
                        }
                        .accessibilityLabel("Mensaje para Groki")
                    if !draft.isEmpty { Text(draft).font(.footnote).fixedSize(horizontal: false, vertical: true) }
                    Text("\(draft.count)/500 caracteres").font(.caption2).foregroundStyle(.secondary)
                    Button {
                        let text = draft
                        draft = ""
                        panel = nil
                        assistant.sendWritten(text, configuration: configuration.configuration)
                    } label: {
                        Label("Enviar", systemImage: "arrow.up").frame(maxWidth: .infinity)
                    }
                    .tint(sky)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || assistant.isBusy || configuration.configuration == nil)
                    if assistant.isBusy {
                        Text("Puedes preparar el mensaje mientras esperas la respuesta anterior.").font(.footnote)
                    } else if configuration.configuration == nil {
                        Text("Conecta primero a Groki desde el iPhone.").font(.footnote)
                    }
                    Text("También puedes escribir con el teclado de tu iPhone cercano.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Escribir")
            .navigationBarTitleDisplayMode(.inline)
            .task { assistant.beginInput() }
        }
    }

    private var history: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if assistant.messages.isEmpty {
                            Text("Aquí guardaremos nuestras últimas diez frases.")
                                .font(.footnote).foregroundStyle(.secondary).padding(.vertical)
                        }
                        ForEach(assistant.messages) { message in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(message.speaker == .user ? "TÚ" : "GROKI")
                                        .font(.system(size: 10, weight: .bold)).tracking(1)
                                        .foregroundStyle(message.speaker == .user ? .secondary : sky)
                                    Spacer()
                                    Text(message.date, style: .time).font(.caption2).foregroundStyle(.secondary)
                                }
                                Text(message.text).font(.system(size: 14, design: .rounded))
                                    .fixedSize(horizontal: false, vertical: true)
                                if message.speaker == .groki { voiceButton(message.text) }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(message.speaker == .user ? Color.white.opacity(0.07) : sky.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 18))
                            .id(message.id)
                        }
                    }
                }
                .onAppear {
                    if let last = assistant.messages.last { reader.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: assistant.messages.last?.id) { _, id in
                    if let id { reader.scrollTo(id, anchor: .bottom) }
                }
            }
            .navigationTitle("Conversación")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
    private var settings: some View {
        NavigationStack {
            Form {
                Section {
                    Button { panel = .history } label: { Label("Conversación", systemImage: "clock.arrow.circlepath") }
                    if assistant.hasReply {
                        Button { panel = .reply } label: { Label("Última respuesta", systemImage: "text.bubble") }
                    }
                }
                Section("Hablar") {
                    Text("Toca la cara, habla y haz una pausa. Máximo 20 segundos. El iPhone cercano puede estar bloqueado; activa la voz una vez en su app Groki.")
                        .font(.footnote)
                    Button("Dictado de Apple") {
                        useSystemDictationAfterDismiss = true
                        panel = nil
                    }
                    Text("Alternativa con el selector de Apple si el iPhone no responde.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Section("Voz a tu gusto") {
                    Label("En silencio", systemImage: "speaker.slash.fill")
                    Text("Groki nunca habla por su cuenta. Pulsa Escuchar cuando quieras oír una respuesta.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Detener voz") { assistant.stopSpeaking() }
                    if let notice = assistant.speechNotice { Text(notice).font(.footnote) }
                }
                Section("Avisos") {
                    Button("Activar avisos sin sonido") {
                        Task { await assistant.enableNotifications() }
                    }
                    Text(assistant.notificationNotice).font(.footnote)
                    Text("Si la respuesta llega mientras Groki sigue activo en segundo plano, verás un aviso. Si watchOS lo suspende, aún no podrá avisarte: falta conectar las notificaciones de Grok Bot.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Conexión") {
                    Text(configuration.configuration == nil ? "Abre Groki en el iPhone para conectar tu asistente." : "Asistente conectado")
                        .font(.footnote)
                    Text(configuration.status).font(.footnote).foregroundStyle(.secondary)
                    Text("Mantén Groki abierto mientras esperas. La voz se convierte en texto localmente en tu iPhone, en español.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let notice = assistant.historyNotice { Text(notice).font(.footnote) }
            }
            .task { await assistant.refreshNotificationStatus() }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
