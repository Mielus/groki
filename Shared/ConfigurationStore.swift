import Foundation
import Combine
import WatchConnectivity

@MainActor
final class ConfigurationStore: NSObject, ObservableObject, WCSessionDelegate {
    #if os(iOS)
    @Published private(set) var voiceSetupStatus = LocalVoiceTranscriber.shared.setupMessage

    func enableLocalVoice() async {
        voiceSetupStatus = await LocalVoiceTranscriber.shared.authorize()
    }

    func refreshVoiceStatus() { voiceSetupStatus = LocalVoiceTranscriber.shared.setupMessage }
    #else
    private var voiceRequest: (id: UUID, continuation: CheckedContinuation<String, any Error>)?
    private var voiceTimeout: Task<Void, Never>?
    #endif

    @Published private(set) var configuration: AssistantConfiguration?
    @Published private(set) var status = "Conecta a Groki desde tu iPhone."
    @Published private(set) var settings: GrokiSettings
    private nonisolated static let settingsKey = "grokiSettings.v2"
    private nonisolated static let settingsField = "grokiSettings"

    private struct Envelope: Codable, Sendable {
        let configuration: AssistantConfiguration
        let revision: String
        let createdAt: Date
    }

    private var envelope: Envelope?
    private var session: WCSession?
    private var acknowledgedRevision: String?
    private static let account = "assistant-configuration"
    private nonisolated static let configurationField = "grokiConfiguration"
    private nonisolated static let receiptField = "grokiConfigurationReceipt"
    private nonisolated static let revisionField = "grokiConfigurationRevision"

    override init() {
        settings = GrokiSettings.load(from: UserDefaults.standard.data(forKey: Self.settingsKey))
        super.init()
        do {
            if let data = try KeychainStore.load(account: Self.account) {
                let saved = try JSONDecoder().decode(Envelope.self, from: data)
                try saved.configuration.validate()
                envelope = saved
                configuration = saved.configuration
                status = "Configuración guardada en este dispositivo."
            }
        } catch {
            status = "No se ha podido leer el guardado seguro. Desbloquea el dispositivo."
        }

        guard WCSession.isSupported() else {
            status = "Este dispositivo no admite la conexión con Apple Watch."
            return
        }
        let watchSession = WCSession.default
        session = watchSession
        watchSession.delegate = self
        watchSession.activate()
    }

    func save(_ configuration: AssistantConfiguration) throws {
        try configuration.validate()
        let updated = Envelope(configuration: configuration, revision: UUID().uuidString, createdAt: Date())
        let data = try JSONEncoder().encode(updated)
        try KeychainStore.save(data: data, account: Self.account)
        envelope = updated
        self.configuration = configuration
        acknowledgedRevision = nil
        status = "Configuración guardada de forma segura."
        #if os(iOS)
        sendConfiguration()
        #endif
    }

    #if os(iOS)
    private func sendConfiguration() {
        guard let envelope, let session else { return }
        guard session.activationState == .activated else {
            status = "Guardado. Esperando a que se active la conexión con el reloj."
            return
        }
        guard session.isPaired else {
            status = "Guardado. Empareja un Apple Watch con este iPhone."
            return
        }
        guard session.isWatchAppInstalled else {
            status = "Guardado. Instala Groki en tu Apple Watch."
            return
        }
        guard acknowledgedRevision != envelope.revision else { return }
        for transfer in session.outstandingUserInfoTransfers {
            guard transfer.userInfo[Self.configurationField] != nil else { continue }
            if transfer.userInfo[Self.revisionField] as? String == envelope.revision {
                status = "Guardado. La configuración está pendiente de llegar al reloj."
                return
            }
            transfer.cancel()
        }
        guard let data = try? JSONEncoder().encode(envelope) else {
            status = "No se ha podido preparar la conexión con el reloj."
            return
        }
        session.transferUserInfo([
            Self.configurationField: data,
            Self.revisionField: envelope.revision
        ])
        status = "Guardado. La configuración está pendiente de llegar al reloj."
    }
    #endif

    /// Preferences travel separately from the Keychain configuration: they hold no secrets.
    func updateSettings(_ updated: GrokiSettings) {
        var next = updated.normalized()
        next.updatedAt = Date()
        adoptSettings(next)
        pushSettings()
    }

    private func adoptSettings(_ incoming: GrokiSettings) {
        settings = incoming
        if let data = incoming.encoded() { UserDefaults.standard.set(data, forKey: Self.settingsKey) }
    }

    private func pushSettings() {
        guard let session, session.activationState == .activated, let data = settings.encoded() else { return }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else { return }
        #endif
        try? session.updateApplicationContext([Self.settingsField: data])
    }

    private func receiveSettings(_ data: Data) {
        guard let incoming = try? JSONDecoder().decode(GrokiSettings.self, from: data),
              incoming.updatedAt > settings.updatedAt else { return }
        adoptSettings(incoming)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext[Self.settingsField] as? Data else { return }
        Task { @MainActor [weak self] in self?.receiveSettings(data) }
    }

    private func activated(succeeded: Bool) {
        guard succeeded else {
            status = "No se ha podido activar la conexión con el reloj. Abre ambas apps de nuevo."
            return
        }
        if let data = session?.receivedApplicationContext[Self.settingsField] as? Data {
            receiveSettings(data)
        }
        pushSettings()
        #if os(iOS)
        sendConfiguration()
        #elseif os(watchOS)
        if let envelope { acknowledge(revision: envelope.revision) }
        #endif
    }

    #if os(watchOS)
    private func receiveConfiguration(_ data: Data) {
        do {
            let incoming = try JSONDecoder().decode(Envelope.self, from: data)
            try incoming.configuration.validate()
            // Una transferencia antigua que llegue tarde nunca revierte la configuración.
            if let saved = envelope, incoming.createdAt < saved.createdAt { return }
            try KeychainStore.save(data: data, account: Self.account)
            envelope = incoming
            configuration = incoming.configuration
            status = "¡Groki ya está conectado!"
            acknowledge(revision: incoming.revision)
        } catch {
            status = "No se ha podido guardar la configuración. Desbloquea el reloj y envíala otra vez desde el iPhone."
        }
    }

    private func acknowledge(revision: String) {
        guard let session, session.activationState == .activated else { return }
        session.transferUserInfo([Self.receiptField: revision])
    }
    #endif

    #if os(watchOS)
    func transcribeVoice(_ audio: Data, id: UUID) async throws -> String {
        guard voiceRequest == nil else { throw VoiceError.busy }
        guard let session, session.activationState == .activated else { throw VoiceError.phoneUnavailable }
        let packet = try VoicePacket(id: id, audio: audio).encoded()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                voiceRequest = (id, continuation)
                ConfigurationStore.voiceOwner = self
                voiceTimeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(25)) } catch { return }
                    self?.completeVoice(id: id, result: .failure(VoiceError.timedOut))
                }
                // An active watch request can wake the companion in the background.
                // Do not require the iPhone app to be on screen or enqueue audio.
                Self.sendVoice(session, packet, id: id) { result in
                    Task { @MainActor in ConfigurationStore.deliverVoice(id: id, result: result) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.completeVoice(id: id, result: .failure(CancellationError()))
            }
        }
    }

    nonisolated private static func sendVoice(_ session: WCSession, _ packet: Data, id: UUID, done: @escaping @Sendable (Result<String, any Error>) -> Void) {
        session.sendMessageData(packet, replyHandler: { @Sendable data in
            do {
                guard data.count <= 8192 else { throw VoiceError.invalidReply }
                let reply = try PropertyListDecoder().decode(VoiceReply.self, from: data)
                done(.success(try reply.validatedText(for: id)))
            } catch { done(.failure(error)) }
        }, errorHandler: { @Sendable _ in done(.failure(VoiceError.phoneUnavailable)) })
    }

    static weak var voiceOwner: ConfigurationStore?
    static func deliverVoice(id: UUID, result: Result<String, any Error>) {
        voiceOwner?.completeVoice(id: id, result: result)
    }

    private func completeVoice(id: UUID, result: Result<String, any Error>) {
        guard let pending = voiceRequest, pending.id == id else { return }
        voiceRequest = nil
        voiceTimeout?.cancel(); voiceTimeout = nil
        pending.continuation.resume(with: result)
    }
    #endif

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        #if os(iOS)
        let response = VoiceResponseHandler(replyHandler)
        guard let packet = try? VoicePacket.decode(messageData) else {
            response.send(VoiceReply(id: UUID(), text: nil, error: .invalidReply))
            return
        }
        Task { @MainActor in
            LocalVoiceTranscriber.shared.transcribe(packet) { reply in response.send(reply) }
        }
        #else
        replyHandler(Data())
        #endif
    }

    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: (any Error)?
    ) {
        let succeeded = activationState == .activated && error == nil
        Task { @MainActor [weak self] in self?.activated(succeeded: succeeded) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        // Extraemos valores Sendable antes de saltar al actor principal.
        #if os(watchOS)
        guard let data = userInfo[Self.configurationField] as? Data else { return }
        Task { @MainActor [weak self] in self?.receiveConfiguration(data) }
        #elseif os(iOS)
        guard let receipt = userInfo[Self.receiptField] as? String else { return }
        Task { @MainActor [weak self] in
            guard let self, self.envelope?.revision == receipt else { return }
            self.acknowledgedRevision = receipt
            self.status = "Configuración recibida y guardada en el reloj."
        }
        #endif
    }

    nonisolated func session(
        _ session: WCSession,
        didFinish userInfoTransfer: WCSessionUserInfoTransfer,
        error: (any Error)?
    ) {
        #if os(iOS)
        guard let revision = userInfoTransfer.userInfo[Self.revisionField] as? String else { return }
        let failed = error != nil
        Task { @MainActor [weak self] in
            guard let self, self.envelope?.revision == revision,
                  self.acknowledgedRevision != revision else { return }
            self.status = failed
                ? "Guardado en el iPhone. No se ha podido enviar al reloj; vuelve a pulsar Guardar."
                : "Configuración entregada. Esperando confirmación del reloj."
        }
        #endif
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor [weak self] in
            self?.acknowledgedRevision = nil
            self?.session?.activate()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor [weak self] in
            self?.sendConfiguration()
            self?.pushSettings()
        }
    }
    #endif
}

// WCSession reply handlers may be invoked asynchronously on another queue.
// This immutable wrapper transfers the callback; the transcriber invokes it once.
private final class VoiceResponseHandler: @unchecked Sendable {
    private let callback: (Data) -> Void
    init(_ callback: @escaping (Data) -> Void) { self.callback = callback }
    func send(_ reply: VoiceReply) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        callback((try? encoder.encode(reply)) ?? Data())
    }
}
