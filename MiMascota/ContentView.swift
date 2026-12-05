import SwiftUI
import Combine

struct ContentView: View {
    @EnvironmentObject private var configurationStore: ConfigurationStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var connectionTest = ConnectionTestModel()
    @State private var webhookURL = ""
    @State private var key = ""
    @State private var channel = ""
    @State private var hasLoadedFields = false
    @State private var formMessage: String?
    @State private var editingConfiguration = false
    @State private var enablingVoice = false

    private let ink = Color(red: 0.035, green: 0.10, blue: 0.18)
    private let accent = Color(red: 0.02, green: 0.36, blue: 0.63)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    introduction
                    if configurationStore.configuration != nil {
                        customizationLink
                        voiceSetupCard
                    }
                    if configurationStore.configuration == nil || editingConfiguration {
                        configurationFields
                        actions
                    } else {
                        connectedCard
                    }
                    connectionStatus
                    instructions
                }
                .padding(24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.87, green: 0.95, blue: 1), Color(red: 0.95, green: 0.96, blue: 1)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ).ignoresSafeArea()
            )
            .navigationTitle("Groki")
            .navigationBarTitleDisplayMode(.inline)
            .foregroundStyle(ink)
            .fontDesign(.rounded)
            .tint(accent)
        }
        .onAppear { loadSavedFields(); configurationStore.refreshVoiceStatus() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { connectionTest.cancel() }
            if phase == .active { configurationStore.refreshVoiceStatus() }
        }
        .onDisappear { connectionTest.cancel() }
        .privacySensitive()
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                GrokiCharacter(state: connectionTest.isTesting ? .thinking : .idle, theme: configurationStore.settings.theme)
                    .frame(width: 100, height: 100)
                    .background(Color(red: 0.015, green: 0.055, blue: 0.10), in: RoundedRectangle(cornerRadius: 30))
                VStack(alignment: .leading, spacing: 3) {
                    Text("GROK BOT · APPLE DESK")
                        .font(.caption2.bold())
                        .tracking(1.4)
                        .foregroundStyle(.secondary)
                    Text("Tu asistente,\nen tu muñeca.")
                        .font(.title2.bold())
                }
            }
            Text(configurationStore.configuration == nil ? "Conectar con mi asistente" : "Groki está contigo.")
                .font(.largeTitle.bold())
            Text(configurationStore.configuration == nil
                 ? "Introduce los tres datos de tu asistente una sola vez. El iPhone los guardará de forma segura y se los pasará a tu Apple Watch."
                 : "Tu conexión ya está guardada. Abre Groki en tu reloj, mantén pulsado, habla y suelta.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var voiceSetupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Hablar con el iPhone bloqueado", systemImage: "mic.fill").font(.headline)
            Text(configurationStore.voiceSetupStatus).font(.subheadline)
            Button {
                enablingVoice = true
                Task {
                    await configurationStore.enableLocalVoice()
                    enablingVoice = false
                }
            } label: {
                HStack {
                    if enablingVoice { ProgressView() }
                    Text(enablingVoice ? "Activando…" : "Activar voz del reloj").font(.headline)
                }.frame(maxWidth: .infinity).padding(14)
            }
            .buttonStyle(.borderedProminent).disabled(enablingVoice)
            Text("Solo tienes que dar permiso una vez. Después, mantén pulsado Groki en el reloj, habla y suelta. El audio se convierte en texto dentro del iPhone cercano y se borra al terminar. Necesita Bluetooth o Wi-Fi y que no fuerces el cierre de Groki en el móvil.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(22)
        .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 26))
    }

    private var customizationLink: some View {
        NavigationLink {
            CustomizationView()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "paintpalette.fill")
                    .font(.title2)
                    .foregroundStyle(GrokiPalette(configurationStore.settings.theme).main)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Personalizar Groki").font(.headline)
                    Text("Atajos, voz, walkie-talkie, color y vibración")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(20)
            .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 26))
        }
        .buttonStyle(.plain)
    }

    private var connectedCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("CONEXIÓN GUARDADA", systemImage: "checkmark.shield.fill")
                .font(.caption.bold()).tracking(1).foregroundStyle(accent)
            Text("Mantén pulsado. Habla. Suelta.").font(.title2.bold())
            Text("Groki te contesta en voz alta y te enseña cada paso mientras trabaja. Puedes apagar la voz en Personalizar.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button {
                guard let saved = configurationStore.configuration else { return }
                connectionTest.test(configuration: saved)
            } label: {
                HStack {
                    if connectionTest.isTesting { ProgressView().tint(.white) }
                    Text(connectionTest.isTesting ? "Esperando a Groki…" : "Comprobar conexión").font(.headline)
                }
                .frame(maxWidth: .infinity).padding(16)
                .foregroundStyle(.white)
                .background(accent, in: RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain).disabled(connectionTest.isTesting)
            if connectionTest.isTesting {
                Button("Dejar de esperar") { connectionTest.cancel() }
            } else {
                Button("Editar conexión") { editingConfiguration = true }
            }
        }
        .padding(23)
        .background(.white.opacity(0.88), in: RoundedRectangle(cornerRadius: 28))
    }

    private var configurationFields: some View {
        VStack(alignment: .leading, spacing: 20) {
            field(title: "URL del webhook") {
                TextField("Pega la URL HTTPS", text: $webhookURL)
                    .keyboardType(.URL)
            }
            field(title: "Clave") {
                SecureField("Pega tu clave", text: $key)
            }
            field(title: "Canal de respuestas") {
                TextField("Solo el nombre del canal de ntfy", text: $channel)
            }
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(connectionTest.isTesting)
        .padding(22)
        .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 26))
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.subheadline.bold())
            content()
                .font(.body)
                .padding(14)
                .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityLabel(title)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                guard let saved = saveConfiguration() else { return }
                connectionTest.test(configuration: saved)
            } label: {
                HStack(spacing: 10) {
                    if connectionTest.isTesting { ProgressView().tint(.white) }
                    Text(connectionTest.isTesting ? "Esperando a Groki…" : "Probar conexión")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .foregroundStyle(.white)
                .background(accent, in: RoundedRectangle(cornerRadius: 19))
            }
            .buttonStyle(.plain)
            .disabled(connectionTest.isTesting)

            if connectionTest.isTesting {
                Button("Cancelar la espera") { connectionTest.cancel() }
                    .font(.subheadline.bold())
            } else {
                Button("Guardar y enviar al reloj") {
                    _ = saveConfiguration()
                }
                .font(.subheadline.bold())
                if editingConfiguration {
                    Button("Cancelar cambios") {
                        if let saved = configurationStore.configuration {
                            webhookURL = saved.webhookURL.absoluteString
                            key = saved.key
                            channel = saved.channel
                        }
                        formMessage = nil
                        editingConfiguration = false
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private var connectionStatus: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(configurationStore.status, systemImage: "lock.shield")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let formMessage {
                Text(formMessage)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if let message = connectionTest.message {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.subheadline.bold())
                    if let reply = connectionTest.replyText {
                        Text(reply)
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Después, abre Groki en el reloj.")
                .font(.subheadline.bold())
            Text("Mantén pulsada su carita, habla y suelta. Desliza hacia abajo para ver el historial y hacia arriba para tus atajos. La prueba de conexión puede tardar hasta 3 minutos: mantén esta pantalla abierta.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("La configuración se guarda en el llavero de cada dispositivo.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func loadSavedFields() {
        guard !hasLoadedFields else { return }
        hasLoadedFields = true
        guard let saved = configurationStore.configuration else { return }
        webhookURL = saved.webhookURL.absoluteString
        key = saved.key
        channel = saved.channel
    }

    private func saveConfiguration() -> AssistantConfiguration? {
        formMessage = nil
        connectionTest.clearResult()
        do {
            let configuration = try AssistantConfiguration.validated(webhookURL: webhookURL, key: key, channel: channel)
            try configurationStore.save(configuration)
            editingConfiguration = false
            return configuration
        } catch let error as ConfigurationError {
            formMessage = error.errorDescription
        } catch let error as KeychainError {
            formMessage = error.errorDescription
        } catch {
            formMessage = "No se ha podido guardar la configuración. Vuelve a intentarlo."
        }
        return nil
    }
}

@MainActor
private final class ConnectionTestModel: ObservableObject {
    @Published private(set) var isTesting = false
    @Published private(set) var message: String?
    @Published private(set) var replyText: String?
    private let client = AssistantClient()
    private var operation: Task<Void, Never>?

    func test(configuration: AssistantConfiguration) {
        guard !isTesting else { return }
        isTesting = true
        message = "Despertando a tu asistente…"
        replyText = nil
        operation = Task { [weak self] in
            guard let self else { return }
            do {
                let reply = try await client.perform(
                    action: .ping,
                    text: "",
                    configuration: configuration,
                    onAccepted: { [weak self] in await self?.accepted() }
                )
                try Task.checkCancellation()
                message = "¡Groki te ha contestado!"
                replyText = reply.text
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case AssistantError.replyTimedOut:
                    message = "Me está costando… te lo dejo en el chat"
                case AssistantError.offline:
                    message = "No llego al webhook. Comprueba Internet y vuelve a probar."
                case AssistantError.pollingFailed:
                    message = "No he podido leer la respuesta. Comprueba la conexión y vuelve a probar."
                default:
                    message = "No te he oído bien, ¿me lo repites?"
                }
            }
            isTesting = false
            operation = nil
        }
    }

    private func accepted() {
        guard !Task.isCancelled else { return }
        message = "Tu asistente se ha despertado. Esperando su respuesta…"
    }

    func cancel() {
        guard isTesting else { return }
        operation?.cancel()
        operation = nil
        isTesting = false
        message = "Espera cancelada. No se reenviará la petición."
    }

    func clearResult() {
        guard !isTesting else { return }
        message = nil
        replyText = nil
    }
}
