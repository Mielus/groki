import SwiftUI

// MARK: - History

struct HistoryPanel: View {
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette
    let close: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        assistant.startNewConversation()
                        close()
                    } label: {
                        Label("Nueva conversación", systemImage: "plus.bubble.fill")
                    }
                    .disabled(assistant.isBusy)
                }
                Section {
                    if assistant.history.conversations.allSatisfy({ $0.messages.isEmpty }) {
                        Text("Aquí se guardan tus conversaciones con Groki.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(assistant.history.conversations.filter { !$0.messages.isEmpty }) { conversation in
                        NavigationLink(value: conversation.id) {
                            row(conversation)
                        }
                    }
                    .onDelete { offsets in
                        let visible = assistant.history.conversations.filter { !$0.messages.isEmpty }
                        for id in offsets.map({ visible[$0].id }) { assistant.deleteConversation(id) }
                    }
                } header: {
                    Text("Conversaciones")
                } footer: {
                    Text("Desliza a la izquierda para borrar.")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                ConversationDetail(conversationID: id, palette: palette, close: close)
            }
            .navigationTitle("Historial")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ conversation: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if conversation.id == assistant.history.currentID {
                    Circle().fill(palette.accent).frame(width: 6, height: 6)
                        .accessibilityLabel("Conversación actual")
                }
                Text(conversation.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            }
            Text(conversation.preview).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            Text(conversation.updatedAt, format: .relative(presentation: .named))
                .font(.system(size: 10)).foregroundStyle(palette.accent.opacity(0.8))
        }
        .padding(.vertical, 2)
    }
}

struct ConversationDetail: View {
    @EnvironmentObject private var assistant: WatchAssistant
    let conversationID: UUID
    let palette: GrokiPalette
    let close: () -> Void

    var body: some View {
        let conversation = assistant.history.conversation(conversationID)
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(conversation?.messages ?? []) { message in
                        bubble(message).id(message.id)
                    }
                    Button {
                        assistant.resumeConversation(conversationID)
                        close()
                    } label: {
                        Label(conversationID == assistant.history.currentID ? "Seguir hablando" : "Continuar esta conversación",
                              systemImage: "arrow.uturn.forward")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(assistant.isBusy)
                    .id("continue")
                }
            }
            .onAppear { reader.scrollTo("continue", anchor: .bottom) }
        }
        .navigationTitle(conversation?.title ?? "Conversación")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bubble(_ message: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(message.speaker == .user ? "TÚ" : "GROKI")
                    .font(.system(size: 10, weight: .bold)).tracking(1)
                    .foregroundStyle(message.speaker == .user ? .secondary : palette.accent)
                Spacer()
                Text(message.date, style: .time).font(.caption2).foregroundStyle(.secondary)
            }
            Text(message.text).font(.system(size: 14, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)
            if let label = deliveryLabel(message.delivery) {
                Label(label.text, systemImage: label.icon)
                    .font(.caption2).foregroundStyle(label.color)
            }
            if let steps = message.steps, !steps.isEmpty {
                StepsList(steps: steps, title: "\(steps.count) \(steps.count == 1 ? "paso" : "pasos")", palette: palette)
            }
            if message.speaker == .groki { SpeakButton(text: message.text, palette: palette) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(message.speaker == .user ? Color.white.opacity(0.07) : palette.main.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private func deliveryLabel(_ delivery: ChatMessage.Delivery?) -> (text: String, icon: String, color: Color)? {
        switch delivery {
        case .queued?: return ("En cola: se enviará al volver la red", "icloud.slash", Color.orange)
        case .failed?: return ("No se ha enviado", "exclamationmark.triangle", Color.red)
        case .sending?: return ("Enviando…", "arrow.up.circle", Color.secondary)
        case .sent?, nil: return nil
        }
    }
}

/// Collapsible list of the steps the routine reported (DisclosureGroup is not available on watchOS).
struct StepsList: View {
    let steps: [String]
    let title: String
    let palette: GrokiPalette
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    Text(title)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    Label(step, systemImage: "checkmark").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct SpeakButton: View {
    @EnvironmentObject private var assistant: WatchAssistant
    let text: String
    let palette: GrokiPalette

    var body: some View {
        Button {
            if assistant.isSpeaking { assistant.stopSpeaking() } else { assistant.listen(to: text) }
        } label: {
            Label(assistant.isSpeaking ? "Detener voz" : "Escuchar",
                  systemImage: assistant.isSpeaking ? "stop.fill" : "speaker.wave.2.fill")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .tint(palette.accent)
    }
}

// MARK: - Shortcuts

struct ShortcutsPanel: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette
    let close: () -> Void
    let openComposer: () -> Void
    let openSystemDictation: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if configuration.configuration == nil {
                    Text("Conecta primero a Groki desde el iPhone.").font(.footnote)
                }
                Section {
                    ForEach(configuration.settings.shortcuts) { prompt in
                        Button {
                            close()
                            assistant.run(prompt)
                        } label: {
                            Label(prompt.text, systemImage: prompt.expectsMore ? "mic.fill" : "bolt.fill")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .disabled((assistant.isBusy && !assistant.isRetryingQueue) || configuration.configuration == nil)
                    }
                    if configuration.settings.shortcuts.isEmpty {
                        Text("Añade atajos desde la app Groki del iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Atajos")
                } footer: {
                    Text("Los que terminan en «…» te escuchan para completar la frase. Edítalos desde el iPhone.")
                }
                Section("Otras formas") {
                    Button(action: openComposer) { Label("Escribir", systemImage: "keyboard") }
                    Button(action: openSystemDictation) { Label("Dictado de Apple", systemImage: "mic.badge.plus") }
                }
            }
            .navigationTitle("Atajos")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Settings

struct SettingsPanel: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette
    let close: () -> Void
    let openHistory: () -> Void
    let openSystemDictation: () -> Void
    @State private var draft = GrokiSettings.default

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(action: openHistory) { Label("Historial", systemImage: "clock.arrow.circlepath") }
                    Button {
                        assistant.startNewConversation()
                        close()
                    } label: { Label("Nueva conversación", systemImage: "plus.bubble") }
                    .disabled(assistant.isBusy)
                }

                Section {
                    Toggle("Leer respuestas en voz alta", isOn: $draft.voiceEnabled)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Velocidad de la voz").font(.footnote)
                        Slider(value: $draft.speechRate, in: GrokiSettings.speechRateRange, step: 0.1) {
                            Text("Velocidad de la voz")
                        } minimumValueLabel: {
                            Image(systemName: "tortoise.fill")
                        } maximumValueLabel: {
                            Image(systemName: "hare.fill")
                        }
                    }
                    Button("Probar voz") { assistant.listen(to: "Hola, soy Groki. Así sueno.") }
                    if let notice = assistant.speechNotice { Text(notice).font(.footnote) }
                } header: {
                    Text("Voz")
                } footer: {
                    Text("Si tienes AirPods conectados al reloj, Groki habla por ellos.")
                }

                Section {
                    Toggle("Walkie-talkie", isOn: $draft.walkieTalkie)
                    Button(action: openSystemDictation) { Label("Dictado de Apple", systemImage: "mic.badge.plus") }
                } header: {
                    Text("Hablar")
                } footer: {
                    Text(draft.walkieTalkie
                         ? "Al soltar se envía al momento. Mantén pulsado, habla y suelta; o toca, habla y toca para terminar."
                         : "Al soltar verás el texto y decidirás si se envía.")
                }

                Section("Apariencia") {
                    Picker("Color de Groki", selection: $draft.theme) {
                        ForEach(GrokiTheme.allCases) { theme in
                            HStack {
                                Circle().fill(GrokiPalette(theme).main).frame(width: 14, height: 14)
                                Text(theme.name)
                            }
                            .tag(theme)
                        }
                    }
                    Toggle("Respuesta en la esfera", isOn: $draft.showReplyOnWatchFace)
                }

                Section("Vibración") {
                    Toggle("Vibrar al responder", isOn: $draft.hapticsEnabled)
                }

                Section {
                    Button("Activar avisos sin sonido") {
                        Task { await assistant.enableNotifications() }
                    }
                    Text(assistant.notificationNotice).font(.footnote)
                } header: {
                    Text("Avisos")
                } footer: {
                    Text("Si la respuesta llega con Groki en segundo plano, verás un aviso.")
                }

                Section("Conexión") {
                    Text(configuration.configuration == nil ? "Abre Groki en el iPhone para conectar tu asistente." : "Asistente conectado")
                        .font(.footnote)
                    Text(configuration.status).font(.footnote).foregroundStyle(.secondary)
                    if !assistant.queue.isEmpty {
                        Text("\(assistant.queue.count) \(assistant.queue.count == 1 ? "mensaje" : "mensajes") en cola sin conexión.")
                            .font(.footnote).foregroundStyle(.orange)
                        Button("Reintentar ahora") { assistant.flushQueue(force: true) }
                            .disabled(assistant.isBusy)
                    }
                }

                Section("Accesos rápidos") {
                    Text("Siri: «Habla con Groki».").font(.footnote)
                    Text("Apple Watch Ultra: Ajustes > Botón Acción > Atajo > Habla con Groki.").font(.footnote)
                    Text("Doble toque activa el botón Hablar (watchOS 11 o posterior).").font(.footnote)
                }

                if let notice = assistant.historyNotice { Text(notice).font(.footnote) }
            }
            .task { await assistant.refreshNotificationStatus() }
            .onAppear { draft = configuration.settings }
            .onChange(of: draft) { _, edited in
                if !edited.hasSameContent(as: configuration.settings) { configuration.updateSettings(edited) }
            }
            .onChange(of: configuration.settings) { _, incoming in
                if !incoming.hasSameContent(as: draft) { draft = incoming }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Composer, reply, progress, confirmation

struct ComposerPanel: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette
    let close: () -> Void
    @State private var draft = ""

    var body: some View {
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
                        close()
                        assistant.submit(text)
                    } label: {
                        Label("Enviar", systemImage: "arrow.up").frame(maxWidth: .infinity)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (assistant.isBusy && !assistant.isRetryingQueue) || configuration.configuration == nil)
                    if assistant.isBusy {
                        Text("Puedes preparar el mensaje mientras esperas la respuesta anterior.").font(.footnote)
                    } else if configuration.configuration == nil {
                        Text("Conecta primero a Groki desde el iPhone.").font(.footnote)
                    }
                }
            }
            .navigationTitle("Escribir")
            .navigationBarTitleDisplayMode(.inline)
            .task { assistant.beginInput() }
        }
    }
}

struct ReplyPanel: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        GrokiCharacter(state: assistant.characterState, isSpeaking: assistant.isSpeaking,
                                       theme: configuration.settings.theme)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("GROKI").font(.system(size: 12, weight: .heavy)).tracking(2)
                            Text(assistant.characterState.label).font(.caption2).foregroundStyle(palette.accent)
                        }
                    }
                    Text(assistant.phrase).font(.body).fixedSize(horizontal: false, vertical: true)
                    if let steps = assistant.messages.last(where: { $0.speaker == .groki })?.steps, !steps.isEmpty {
                        StepsList(steps: steps, title: "Cómo lo he hecho", palette: palette)
                    }
                    SpeakButton(text: assistant.phrase, palette: palette)
                    if let notice = assistant.speechNotice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    if assistant.canRetry {
                        Button("Reintentar envío") {
                            close()
                            assistant.retry()
                        }
                    }
                }
                .padding(.horizontal, 5)
            }
            .navigationTitle("Respuesta")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct WaitingPanel: View {
    @EnvironmentObject private var configuration: ConfigurationStore
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            GrokiCharacter(state: assistant.characterState, theme: configuration.settings.theme)
                                .frame(width: 52, height: 52)
                            VStack(alignment: .leading) {
                                Text("Estoy en ello…").font(.headline)
                                if let since = assistant.waitingSince {
                                    Text(since, style: .timer).monospacedDigit().foregroundStyle(palette.accent)
                                }
                            }
                        }
                        if assistant.steps.isEmpty {
                            Text("Cuando Grok Bot me cuente qué está haciendo, verás aquí cada paso.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(Array(assistant.steps.enumerated()), id: \.offset) { index, step in
                            let isCurrent = index == assistant.steps.count - 1
                            HStack(alignment: .top, spacing: 6) {
                                if isCurrent {
                                    ProgressView().controlSize(.mini).frame(width: 14)
                                } else {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
                                        .frame(width: 14)
                                }
                                Text(step).font(.footnote)
                                    .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .id(index)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        Button("Dejar de esperar") { assistant.stopWaiting() }
                            .padding(.top, 6)
                        Text("Esto no cancela la tarea que ya está haciendo Grok Bot.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 5)
                    .animation(.easeOut(duration: 0.3), value: assistant.steps.count)
                }
                .onChange(of: assistant.steps.count) { _, count in
                    if count > 0 { withAnimation { reader.scrollTo(count - 1, anchor: .center) } }
                }
            }
            .navigationTitle("Tu petición")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct ConfirmPanel: View {
    @EnvironmentObject private var assistant: WatchAssistant
    let palette: GrokiPalette
    let close: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(assistant.pendingConfirmation ?? "")
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                    Button {
                        assistant.confirmPending(send: true)
                        close()
                    } label: {
                        Label("Enviar", systemImage: "arrow.up").frame(maxWidth: .infinity)
                    }
                    .tint(palette.accent)
                    Button {
                        assistant.confirmPending(send: false)
                        close()
                        assistant.startVoice()
                    } label: {
                        Label("Repetir", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
                    }
                    Button(role: .destructive) {
                        assistant.confirmPending(send: false)
                        close()
                    } label: {
                        Label("Descartar", systemImage: "trash").frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("¿Lo envío?")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
