import Foundation
import Combine
import WatchKit

struct ConversationMessage: Identifiable, Codable, Sendable {
    enum Speaker: String, Codable, Sendable {
        case user, groki
    }

    let id: UUID
    let speaker: Speaker
    let text: String
    let mood: AssistantMood?
    let date: Date
}

@MainActor
final class WatchAssistant: ObservableObject {
    @Published private(set) var characterState: GrokiCharacterState = .idle
    @Published private(set) var phrase = "Te escucho. Tócame para hablar."
    @Published private(set) var messages: [ConversationMessage] = []
    @Published private(set) var isBusy = false
    @Published private(set) var canRetry = false
    @Published private(set) var historyNotice: String?
    @Published private(set) var speechNotice: String?
    @Published private(set) var notificationNotice = "Los avisos están desactivados."
    @Published private(set) var hasReply = false
    @Published private(set) var isSpeaking = false
    @Published private(set) var waitingSince: Date?

    enum VoicePhase { case idle, permission, recording, transcribing }
    @Published private(set) var voicePhase: VoicePhase = .idle
    var isVoiceActive: Bool { voicePhase != .idle }
    private let voiceRecorder = WatchVoiceRecorder()
    private var voiceTask: Task<Void, Never>?
    private var voiceID: UUID?

    private let client = AssistantClient()
    private let speech = SpeechController()
    private let notifications = ReplyNotifications()
    private var requestTask: Task<Void, Never>?
    private var requestID: UUID?
    private var stateBeforeInput: GrokiCharacterState?
    @Published private var dictationSession = DictationSession()
    var isDictating: Bool { dictationSession.isActive }
    private weak var dictationPresenter: WKInterfaceController?
    private var replyDeadline: Date?
    private var lastRequestText: String?
    private var isActive = true
    private var historyURL: URL?

    init() {
        speech.onSpeakingChanged = { [weak self] value in self?.isSpeaking = value }
        loadHistory()
        if let lastReply = messages.last(where: { $0.speaker == .groki }) {
            phrase = lastReply.text
            characterState = .response(lastReply.mood ?? .happy)
            hasReply = true
        }
    }

    func startVoice(configuration: AssistantConfiguration?, bridge: ConfigurationStore) {
        guard !isBusy, !isVoiceActive else { return }
        guard let configuration else {
            phrase = "Conéctame desde la app del iPhone."
            characterState = .response(.sad)
            return
        }
        cancelDictation()
        beginInput()
        let id = UUID()
        voiceID = id
        voicePhase = .permission
        phrase = "Preparando el micrófono…"
        canRetry = false
        hasReply = true
        voiceRecorder.onStarted = { [weak self] in
            guard let self, self.voiceID == id else { return }
            self.voicePhase = .recording
            self.phrase = "Te escucho… Habla y haz una pausa."
        }
        voiceTask = Task { [weak self] in
            guard let self else { return }
            do {
                let audio = try await voiceRecorder.record()
                try Task.checkCancellation()
                guard voiceID == id else { return }
                voicePhase = .transcribing
                characterState = .thinking
                phrase = "Entendiendo tu voz…"
                let text = try await bridge.transcribeVoice(audio, id: id)
                try Task.checkCancellation()
                guard voiceID == id else { return }
                voiceID = nil; voicePhase = .idle; voiceTask = nil
                endInput()
                sendWritten(text, configuration: configuration)
            } catch {
                guard voiceID == id else { return }
                voiceID = nil; voicePhase = .idle; voiceTask = nil
                endInput()
                guard !(error is CancellationError) else { return }
                characterState = .response(.sad)
                phrase = (error as? VoiceError)?.localizedDescription ?? "No he podido entenderte. Tócame y prueba otra vez."
                hasReply = true
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    func finishVoice() {
        guard voicePhase == .recording else { return }
        voiceRecorder.stopAndSend()
    }

    func cancelVoice() {
        guard isVoiceActive else { return }
        voiceID = nil
        voiceTask?.cancel(); voiceTask = nil
        voiceRecorder.cancel()
        voicePhase = .idle
        endInput()
        phrase = "Voz cancelada. No he enviado nada."
        hasReply = true
    }

    /// Typed and dictated messages use exactly the same single-send path.
    func sendWritten(_ text: String, configuration: AssistantConfiguration?) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !isBusy else { return }
        guard let configuration else {
            phrase = "Conéctame desde la app del iPhone."
            characterState = .response(.sad)
            return
        }
        send(String(clean.prefix(500)), configuration: configuration)
    }

    // Speech only ever starts after an explicit Escuchar action.
    func listen(to text: String? = nil) {
        guard isActive else { return }
        cancelVoice()
        cancelDictation()
        speechNotice = speech.speak(text ?? phrase)
            ? nil
            : "La voz española no está disponible en este reloj. Puedes leer la respuesta en el historial."
    }

    func stopSpeaking() { speech.stop() }

    func enableNotifications() async {
        notificationNotice = await notifications.requestPermission()
    }

    func refreshNotificationStatus() async {
        notificationNotice = await notifications.status()
    }

    /// Request Apple's text input without an extra app sheet. watchOS may still
    /// present its input selector; this API cannot guarantee microphone start.
    /// Input never sets isBusy: a failed presentation cannot lock the buttons.
    func startDictation(configuration: AssistantConfiguration?) {
        guard !isBusy else { return }
        cancelVoice()
        cancelDictation()
        guard let configuration else {
            phrase = "Conéctame desde la app del iPhone."
            characterState = .response(.sad)
            return
        }
        guard let controller = WKApplication.shared().visibleInterfaceController else {
            phrase = "No he podido abrir el dictado. Puedes probar otra vez o escribir."
            return
        }
        beginInput()
        let id = dictationSession.begin()
        dictationPresenter = controller
        WKInterfaceDevice.current().play(.click)
        // nil avoids adding suggestions. The system still decides which input
        // UI to display; nil does not guarantee automatic microphone capture.
        controller.presentTextInputController(withSuggestions: nil, allowedInputMode: .plain) { [weak self] result in
            let text = result?.compactMap { $0 as? String }.first
            Task { @MainActor [weak self] in
                guard let self, self.dictationSession.finish(id) else { return }
                self.dictationPresenter = nil
                self.endInput()
                guard let text else { return }
                self.sendWritten(text, configuration: configuration)
            }
        }
    }

    /// Invalidate callbacks before dismissing: canceled input must never send.
    func cancelDictation() {
        guard dictationSession.isActive else { return }
        dictationSession.cancel()
        let presenter = dictationPresenter
        dictationPresenter = nil
        presenter?.dismissTextInputController()
        endInput()
    }

    func beginInput() {
        guard !isBusy else { return }
        cancelDictation()
        guard stateBeforeInput == nil else { return }
        speech.stop()
        stateBeforeInput = characterState
        characterState = .listening
    }

    func endInput() {
        defer { stateBeforeInput = nil }
        guard !isBusy, let stateBeforeInput else { return }
        characterState = stateBeforeInput
    }

    func configurationChanged(isConfigured: Bool) {
        // A delayed response cannot overwrite the new connection's state.
        cancelVoice()
        cancelDictation()
        stateBeforeInput = nil
        requestTask?.cancel()
        completeRequest()
        speech.stop()
        hasReply = false
        lastRequestText = nil
        canRetry = false
        characterState = .idle
        phrase = isConfigured
            ? "Ya estoy conectado. Tócame para hablar."
            : "Conéctame desde la app del iPhone."
    }

    func retry(configuration: AssistantConfiguration?) {
        guard canRetry, !isBusy, let text = lastRequestText else { return }
        guard let configuration else {
            phrase = "Conéctame desde la app del iPhone."
            return
        }
        // A new request is made only after this explicit user action.
        send(text, configuration: configuration)
    }

    func sceneChanged(isActive: Bool) {
        self.isActive = isActive
        if !isActive {
            speech.stop()
            return
        }
        // watchOS can suspend the process. Keep the original wall-clock limit;
        // reopening the app must never restart the webhook automatically.
        if isBusy, let replyDeadline, Date() >= replyDeadline {
            requestTask?.cancel()
            requestTask = nil
            requestID = nil
            finishTimeout()
        }
    }

    private func send(_ text: String, configuration: AssistantConfiguration) {
        guard !isBusy else { return }
        cancelDictation()
        stateBeforeInput = nil
        speech.stop()
        hasReply = false
        lastRequestText = text
        canRetry = false
        isBusy = true
        characterState = .thinking
        phrase = "Estoy despertando…"
        replyDeadline = nil
        waitingSince = .now
        let id = UUID()
        requestID = id
        append(speaker: .user, text: text)

        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let reply = try await client.perform(
                    action: .talk,
                    text: text,
                    configuration: configuration,
                    onAccepted: { [weak self] in
                        await self?.accepted(requestID: id)
                    }
                )
                guard !Task.isCancelled, requestID == id else { return }
                completeRequest()
                characterState = .response(reply.mood)
                phrase = reply.text
                hasReply = true
                append(speaker: .groki, text: reply.text, mood: reply.mood)
                if isActive {
                    WKInterfaceDevice.current().play(.success)
                } else {
                    await notifications.deliver(replyID: reply.replyId)
                }
            } catch is CancellationError {
                // Canceled work cannot overwrite a newer visible result.
            } catch AssistantError.replyTimedOut {
                guard requestID == id else { return }
                completeRequest()
                finishTimeout()
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                completeRequest()
                characterState = .response(.sad)
                phrase = "No te he oído bien, ¿me lo repites?"
                canRetry = true
                hasReply = true
                append(speaker: .groki, text: phrase, mood: .sad)
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    private func accepted(requestID id: UUID) {
        guard requestID == id else { return }
        replyDeadline = Date().addingTimeInterval(180)
        phrase = "Estoy en ello…"
        if isActive { WKInterfaceDevice.current().play(.click) }
    }

    func stopWaiting() {
        guard isBusy else { return }
        requestTask?.cancel()
        completeRequest()
        canRetry = false
        hasReply = true
        characterState = .response(.sleepy)
        phrase = "He dejado de esperar. Tu tarea puede seguir en Grok Bot."
        append(speaker: .groki, text: phrase, mood: .sleepy)
    }

    private func completeRequest() {
        waitingSince = nil
        isBusy = false
        requestID = nil
        requestTask = nil
        replyDeadline = nil
    }

    private func finishTimeout() {
        completeRequest()
        canRetry = false
        characterState = .response(.sleepy)
        phrase = "Me está costando… te lo dejo en el chat"
        hasReply = true
        append(speaker: .groki, text: phrase, mood: .sleepy)
    }

    private func append(speaker: ConversationMessage.Speaker, text: String, mood: AssistantMood? = nil) {
        messages.append(ConversationMessage(
            id: UUID(), speaker: speaker, text: text, mood: mood, date: Date()
        ))
        messages = Array(messages.suffix(10))
        do {
            guard let historyURL else {
                historyNotice = "No se ha podido abrir el guardado del historial."
                return
            }
            try JSONEncoder().encode(messages).write(to: historyURL, options: .atomic)
        } catch {
            historyNotice = "No se ha podido guardar el historial en este reloj."
        }
    }

    private func loadHistory() {
        do {
            let directory = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let url = directory.appendingPathComponent("GrokiConversation.json")
            historyURL = url
            if FileManager.default.fileExists(atPath: url.path) {
                messages = Array(try JSONDecoder()
                    .decode([ConversationMessage].self, from: Data(contentsOf: url))
                    .suffix(10))
            }
        } catch {
            historyNotice = "No se ha podido recuperar el historial anterior."
        }
    }
}
