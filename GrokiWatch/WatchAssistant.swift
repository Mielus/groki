import Foundation
import Combine
import WatchKit
import WidgetKit

@MainActor
final class WatchAssistant: ObservableObject {
    @Published private(set) var characterState: GrokiCharacterState = .idle
    @Published private(set) var phrase = "Mantén pulsado para hablar."
    @Published private(set) var isBusy = false
    @Published private(set) var canRetry = false
    @Published private(set) var historyNotice: String?
    @Published private(set) var speechNotice: String?
    @Published private(set) var notificationNotice = "Los avisos están desactivados."
    @Published private(set) var hasReply = false
    @Published private(set) var isSpeaking = false
    @Published private(set) var waitingSince: Date?
    /// Steps the routine has reported for the request in progress, oldest first.
    @Published private(set) var steps: [String] = []
    @Published private(set) var history = ConversationHistory()
    @Published private(set) var queue = OfflineQueue()
    /// Transcribed text waiting for "Enviar" when walkie-talkie mode is off.
    @Published private(set) var pendingConfirmation: String?
    /// A queued message is being resent and the webhook has not accepted it yet.
    /// New input may interrupt it: the message simply stays in the queue.
    @Published private(set) var isRetryingQueue = false

    enum VoicePhase { case idle, permission, recording, transcribing }
    @Published private(set) var voicePhase: VoicePhase = .idle
    @Published private(set) var isHoldToTalk = false
    var isVoiceActive: Bool { voicePhase != .idle }
    private let voiceRecorder = WatchVoiceRecorder()
    private var voiceTask: Task<Void, Never>?
    private var voiceID: UUID?
    private var voicePrefix: QuickPrompt?

    private let client = AssistantClient(pollInterval: .seconds(2))
    private let speech = SpeechController()
    private let notifications = ReplyNotifications()
    private weak var store: ConfigurationStore?
    private var requestTask: Task<Void, Never>?
    private var requestID: UUID?
    private var inFlight: PendingRequest?
    private var stateBeforeInput: GrokiCharacterState?
    @Published private var dictationSession = DictationSession()
    var isDictating: Bool { dictationSession.isActive }
    private weak var dictationPresenter: WKInterfaceController?
    private var replyDeadline: Date?
    private var lastFailed: (text: String, conversationID: UUID)?
    private var isActive = true
    /// Visible on the wrist, even if dimmed (`.inactive`): replies are spoken and felt.
    private var isForeground = true
    private var retryLoop: Task<Void, Never>?
    private var historyURL: URL?
    private var queueURL: URL?

    var messages: [ChatMessage] { history.current?.messages ?? [] }
    private var configuration: AssistantConfiguration? { store?.configuration }
    private var settings: GrokiSettings { store?.settings ?? .default }

    init() {
        speech.onSpeakingChanged = { [weak self] value in self?.isSpeaking = value }
        loadFromDisk()
        if let lastReply = messages.last(where: { $0.speaker == .groki }) {
            phrase = lastReply.text
            characterState = .response(lastReply.mood ?? .happy)
            hasReply = true
        }
    }

    func attach(_ store: ConfigurationStore) {
        self.store = store
        publishSnapshot()
    }

    // MARK: - Voice

    /// Hands-free (tap, Action button, Siri): a two-second pause ends the phrase.
    /// Press-and-hold: recording lasts until `finishVoice()` is called on release.
    func startVoice(holdToTalk: Bool = false, prompt: QuickPrompt? = nil) {
        yieldQueuedRetry()
        guard !isBusy, !isVoiceActive, let store else { return }
        guard configuration != nil else {
            notConnected()
            return
        }
        cancelDictation()
        beginInput()
        let id = UUID()
        voiceID = id
        voicePrefix = prompt
        isHoldToTalk = holdToTalk
        voicePhase = .permission
        phrase = prompt.map { "\($0.prefix)…" } ?? "Preparando el micrófono…"
        canRetry = false
        hasReply = true
        voiceRecorder.onStarted = { [weak self] in
            guard let self, self.voiceID == id else { return }
            self.voicePhase = .recording
            self.haptic(.start)
            self.phrase = holdToTalk ? "Te escucho… suelta para enviar." : "Te escucho… toca para terminar."
        }
        voiceTask = Task { [weak self] in
            guard let self else { return }
            do {
                let audio = try await voiceRecorder.record(holdToTalk: holdToTalk)
                try Task.checkCancellation()
                guard voiceID == id else { return }
                voicePhase = .transcribing
                characterState = .thinking
                phrase = "Entendiendo tu voz…"
                let spoken = try await store.transcribeVoice(audio, id: id)
                try Task.checkCancellation()
                guard voiceID == id else { return }
                let text = voicePrefix?.message(completing: spoken) ?? spoken
                voiceID = nil; voicePhase = .idle; voiceTask = nil; voicePrefix = nil
                endInput()
                deliverTranscript(text)
            } catch {
                guard voiceID == id else { return }
                voiceID = nil; voicePhase = .idle; voiceTask = nil; voicePrefix = nil
                endInput()
                guard !(error is CancellationError) else { return }
                characterState = .response(.sad)
                phrase = (error as? VoiceError)?.localizedDescription ?? "No he podido entenderte. Prueba otra vez."
                hasReply = true
                haptic(.failure)
            }
        }
    }

    /// Release of press-and-hold, a quick tap while recording, or Double Tap.
    func finishVoice() {
        switch voicePhase {
        case .recording:
            haptic(.stop)
            voiceRecorder.stopAndSend()
        case .permission:
            // Released before the microphone was ready: nothing useful was recorded.
            cancelVoice(silently: true)
        case .idle, .transcribing:
            break
        }
    }

    func cancelVoice(silently: Bool = false) {
        guard isVoiceActive else { return }
        voiceID = nil
        voicePrefix = nil
        voiceTask?.cancel(); voiceTask = nil
        voiceRecorder.cancel()
        voicePhase = .idle
        endInput()
        guard !silently else { return }
        phrase = "Voz cancelada. No he enviado nada."
        hasReply = true
    }

    private func deliverTranscript(_ text: String) {
        if settings.walkieTalkie {
            submit(text)
        } else {
            pendingConfirmation = String(text.prefix(500))
            phrase = "¿Lo envío?"
        }
    }

    func confirmPending(send: Bool) {
        guard let text = pendingConfirmation else { return }
        pendingConfirmation = nil
        if send {
            submit(text)
        } else {
            phrase = "Descartado. No he enviado nada."
            characterState = .idle
        }
    }

    // MARK: - Sending

    /// Typed, dictated, spoken and shortcut messages all use this single send path.
    func submit(_ text: String) {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        yieldQueuedRetry()
        guard !clean.isEmpty, !isBusy else { return }
        guard let configuration else {
            notConnected()
            return
        }
        let conversationID = history.conversationForNewMessage()
        let message = ChatMessage(speaker: .user, text: clean, delivery: .sending)
        history.append(message, to: conversationID)
        saveHistory()
        let pending = PendingRequest(replyID: UUID(), text: clean, conversationID: conversationID,
                                     messageID: message.id, createdAt: message.date,
                                     attempts: 0, nextAttemptAt: message.date)
        send(pending, configuration: configuration)
    }

    func run(_ prompt: QuickPrompt) {
        if prompt.expectsMore {
            startVoice(prompt: prompt)
        } else {
            submit(prompt.text)
        }
    }

    private func send(_ pending: PendingRequest, configuration: AssistantConfiguration) {
        guard !isBusy else { return }
        cancelDictation()
        stateBeforeInput = nil
        speech.stop()
        hasReply = false
        canRetry = false
        lastFailed = nil
        isBusy = true
        steps = []
        characterState = .thinking
        phrase = pending.attempts > 0 ? "Enviando lo que tenía pendiente…" : "Estoy despertando…"
        replyDeadline = nil
        waitingSince = .now
        let id = pending.replyID
        requestID = id
        inFlight = pending
        isRetryingQueue = queue.items.contains { $0.replyID == id }
        history.updateMessage(pending.messageID, in: pending.conversationID) {
            $0.delivery = .sending
            $0.replyId = id.uuidString
        }
        publishSnapshot()

        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let reply = try await client.perform(
                    action: .talk,
                    text: pending.text,
                    configuration: configuration,
                    replyID: id,
                    conversationID: pending.conversationID.uuidString,
                    sentAt: pending.createdAt,
                    onAccepted: { [weak self] in await self?.accepted(pending) },
                    onStatus: { [weak self] status in await self?.received(status, requestID: id) }
                )
                guard !Task.isCancelled, requestID == id else { return }
                completeRequest()
                characterState = .response(reply.mood)
                phrase = reply.text
                hasReply = true
                history.append(ChatMessage(speaker: .groki, text: reply.text, mood: reply.mood,
                                           steps: steps.isEmpty ? nil : steps, replyId: reply.replyId),
                               to: pending.conversationID)
                saveHistory()
                publishSnapshot()
                if isForeground {
                    haptic(.notification)
                    if settings.voiceEnabled { speak(reply.text) }
                } else {
                    await notifications.deliver(replyID: reply.replyId)
                }
                flushQueueSoon()
            } catch is CancellationError {
                // Canceled work cannot overwrite a newer visible result.
            } catch AssistantError.offline {
                guard requestID == id else { return }
                completeRequest()
                queueForLater(pending)
            } catch AssistantError.replyTimedOut {
                guard requestID == id else { return }
                completeRequest()
                finishTimeout(conversationID: pending.conversationID)
                flushQueueSoon()
            } catch {
                guard !Task.isCancelled, requestID == id else { return }
                completeRequest()
                queue.remove(id)
                saveQueue()
                history.updateMessage(pending.messageID, in: pending.conversationID) { $0.delivery = .failed }
                lastFailed = (pending.text, pending.conversationID)
                characterState = .response(.sad)
                phrase = "No te he oído bien, ¿me lo repites?"
                canRetry = true
                hasReply = true
                history.append(ChatMessage(speaker: .groki, text: phrase, mood: .sad), to: pending.conversationID)
                saveHistory()
                publishSnapshot()
                haptic(.failure)
            }
        }
    }

    private func accepted(_ pending: PendingRequest) {
        guard requestID == pending.replyID else { return }
        isRetryingQueue = false
        replyDeadline = Date().addingTimeInterval(180)
        if queue.items.contains(where: { $0.replyID == pending.replyID }) {
            queue.remove(pending.replyID)
            // Reaching the webhook proves the network is back for the rest of the queue too.
            queue.retryAllNow()
            saveQueue()
        }
        history.updateMessage(pending.messageID, in: pending.conversationID) { $0.delivery = .sent }
        saveHistory()
        phrase = "Estoy en ello…"
        if isActive { haptic(.click) }
    }

    private func received(_ status: AssistantStatus, requestID id: UUID) {
        guard requestID == id else { return }
        steps.append(status.text)
        phrase = status.text
        characterState = status.mood.map { .response($0) } ?? .thinking
        publishSnapshot()
    }

    private func queueForLater(_ pending: PendingRequest) {
        var item = pending
        if !queue.items.contains(where: { $0.replyID == pending.replyID }) {
            item.attempts = 1
            item.nextAttemptAt = Date().addingTimeInterval(OfflineQueue.backoff(afterAttempts: 1))
            if let dropped = queue.enqueue(item) {
                history.updateMessage(dropped.messageID, in: dropped.conversationID) { $0.delivery = .failed }
            }
        } else {
            queue.markFailedAttempt(pending.replyID)
        }
        saveQueue()
        history.updateMessage(pending.messageID, in: pending.conversationID) { $0.delivery = .queued }
        saveHistory()
        characterState = .response(.sleepy)
        phrase = queue.count == 1
            ? "Sin conexión. Te lo envío en cuanto vuelva la red."
            : "Sin conexión. Tengo \(queue.count) mensajes esperando."
        hasReply = true
        publishSnapshot()
        if pending.attempts == 0 { haptic(.retry) }
        startRetryLoop()
    }

    /// Sends the oldest due queued message when nothing else is in flight.
    func flushQueue(force: Bool = false) {
        let expired = queue.removeExpired()
        for item in expired {
            history.updateMessage(item.messageID, in: item.conversationID) { $0.delivery = .failed }
        }
        if !expired.isEmpty { saveQueue(); saveHistory() }
        if force { queue.retryAllNow() }
        guard isActive, !isBusy, !isVoiceActive, pendingConfirmation == nil,
              let configuration, let next = queue.nextDue() else { return }
        send(next, configuration: configuration)
    }

    private func flushQueueSoon() {
        guard !queue.isEmpty else { return }
        queue.retryAllNow()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.flushQueue()
        }
    }

    private func startRetryLoop() {
        guard retryLoop == nil else { return }
        retryLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                if self.queue.isEmpty { self.retryLoop = nil; return }
                self.flushQueue()
            }
        }
    }

    func retry() {
        guard canRetry, !isBusy, let failed = lastFailed else { return }
        history.resume(failed.conversationID)
        submit(failed.text)
    }

    func stopWaiting() {
        guard isBusy else { return }
        let conversationID = history.current?.id
        requestTask?.cancel()
        completeRequest()
        canRetry = false
        hasReply = true
        characterState = .response(.sleepy)
        phrase = "He dejado de esperar. Tu tarea puede seguir en Grok Bot."
        if let conversationID {
            history.append(ChatMessage(speaker: .groki, text: phrase, mood: .sleepy), to: conversationID)
            saveHistory()
        }
        publishSnapshot()
    }

    /// Stops an unconfirmed resend so the user can talk now; it is retried later.
    func yieldQueuedRetry() {
        guard isBusy, isRetryingQueue else { return }
        if let inFlight {
            history.updateMessage(inFlight.messageID, in: inFlight.conversationID) { $0.delivery = .queued }
            saveHistory()
        }
        requestTask?.cancel()
        completeRequest()
        hasReply = false
        characterState = .idle
        phrase = "Mantén pulsado para hablar."
    }

    private func completeRequest() {
        inFlight = nil
        isRetryingQueue = false
        waitingSince = nil
        isBusy = false
        requestID = nil
        requestTask = nil
        replyDeadline = nil
    }

    private func finishTimeout(conversationID: UUID) {
        canRetry = false
        characterState = .response(.sleepy)
        phrase = "Me está costando… te lo dejo en el chat"
        hasReply = true
        history.append(ChatMessage(speaker: .groki, text: phrase, mood: .sleepy,
                                   steps: steps.isEmpty ? nil : steps), to: conversationID)
        saveHistory()
        publishSnapshot()
    }

    private func notConnected() {
        phrase = "Conéctame desde la app del iPhone."
        characterState = .response(.sad)
        hasReply = true
    }

    // MARK: - Conversations

    func startNewConversation() {
        guard !isBusy else { return }
        history.startNew()
        saveHistory()
        hasReply = false
        characterState = .idle
        phrase = "Conversación nueva. Mantén pulsado para hablar."
    }

    func resumeConversation(_ id: UUID) {
        guard !isBusy else { return }
        history.resume(id)
        saveHistory()
        if let last = history.current?.messages.last(where: { $0.speaker == .groki }) {
            phrase = last.text
            characterState = .response(last.mood ?? .happy)
            hasReply = true
        } else {
            phrase = "Seguimos donde lo dejamos. Mantén pulsado para hablar."
            characterState = .idle
        }
    }

    func deleteConversation(_ id: UUID) {
        guard !(isBusy && history.current?.id == id) else { return }
        for item in queue.items where item.conversationID == id { queue.remove(item.replyID) }
        history.delete(id)
        saveQueue()
        saveHistory()
    }

    // MARK: - Speech, haptics and notifications

    func listen(to text: String? = nil) {
        guard isActive else { return }
        cancelVoice()
        cancelDictation()
        speak(text ?? phrase)
    }

    private func speak(_ text: String) {
        speechNotice = speech.speak(text, rate: settings.speechRate)
            ? nil
            : "La voz española no está disponible en este reloj. Puedes leer la respuesta en el historial."
    }

    func stopSpeaking() { speech.stop() }

    private func haptic(_ type: WKHapticType) {
        guard settings.hapticsEnabled else { return }
        WKInterfaceDevice.current().play(type)
    }

    func enableNotifications() async {
        notificationNotice = await notifications.requestPermission()
    }

    func refreshNotificationStatus() async {
        notificationNotice = await notifications.status()
    }

    func settingsChanged() {
        if !settings.voiceEnabled { speech.stop() }
        publishSnapshot()
    }

    // MARK: - Apple dictation (alternative input)

    /// Request Apple's text input without an extra app sheet. watchOS may still
    /// present its input selector; this API cannot guarantee microphone start.
    /// Input never sets isBusy: a failed presentation cannot lock the buttons.
    func startDictation() {
        guard !isBusy else { return }
        cancelVoice()
        cancelDictation()
        guard configuration != nil else {
            notConnected()
            return
        }
        guard let controller = WKApplication.shared().visibleInterfaceController else {
            phrase = "No he podido abrir el dictado. Puedes probar otra vez o escribir."
            return
        }
        beginInput()
        let id = dictationSession.begin()
        dictationPresenter = controller
        haptic(.click)
        controller.presentTextInputController(withSuggestions: nil, allowedInputMode: .plain) { [weak self] result in
            let text = result?.compactMap { $0 as? String }.first
            Task { @MainActor [weak self] in
                guard let self, self.dictationSession.finish(id) else { return }
                self.dictationPresenter = nil
                self.endInput()
                guard let text else { return }
                self.deliverTranscript(text)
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

    // MARK: - Lifecycle

    func configurationChanged(isConfigured: Bool) {
        // A delayed response cannot overwrite the new connection's state.
        cancelVoice(silently: true)
        cancelDictation()
        stateBeforeInput = nil
        requestTask?.cancel()
        completeRequest()
        speech.stop()
        hasReply = false
        lastFailed = nil
        canRetry = false
        pendingConfirmation = nil
        characterState = .idle
        phrase = isConfigured
            ? "Ya estoy conectado. Mantén pulsado para hablar."
            : "Conéctame desde la app del iPhone."
        if isConfigured { flushQueueSoon() }
    }

    func sceneChanged(isActive: Bool, isBackground: Bool) {
        self.isActive = isActive
        isForeground = !isBackground
        if isBackground { speech.stop() }
        guard isActive else { return }
        // watchOS can suspend the process. Keep the original wall-clock limit;
        // reopening the app must never restart the webhook automatically.
        if isBusy, let replyDeadline, Date() >= replyDeadline {
            let conversationID = history.current?.id
            requestTask?.cancel()
            completeRequest()
            if let conversationID { finishTimeout(conversationID: conversationID) }
        }
        if !queue.isEmpty {
            flushQueue(force: true)
            startRetryLoop()
        }
    }

    // MARK: - Persistence

    private func publishSnapshot() {
        let last = history.current?.messages.last(where: { $0.speaker == .groki })
        let snapshot = GrokiSnapshot(
            mood: isBusy ? .thinking : characterState.mood,
            text: settings.showReplyOnWatchFace ? (isBusy ? steps.last : last?.text) : nil,
            isWorking: isBusy,
            pendingCount: queue.count,
            theme: settings.theme,
            updatedAt: Date()
        )
        guard snapshot.withoutDate != GrokiSnapshot.load().withoutDate else { return }
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func saveHistory() {
        do {
            guard let historyURL else {
                historyNotice = "No se ha podido abrir el guardado del historial."
                return
            }
            try JSONEncoder().encode(history).write(to: historyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            historyNotice = nil
        } catch {
            historyNotice = "No se ha podido guardar el historial en este reloj."
        }
    }

    private func saveQueue() {
        guard let queueURL else { return }
        try? JSONEncoder().encode(queue).write(to: queueURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func loadFromDisk() {
        do {
            let directory = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let url = directory.appendingPathComponent("GrokiHistory.v2.json")
            let legacyURL = directory.appendingPathComponent("GrokiConversation.json")
            historyURL = url
            queueURL = directory.appendingPathComponent("GrokiPendingRequests.json")
            if FileManager.default.fileExists(atPath: url.path) {
                history = try JSONDecoder().decode(ConversationHistory.self, from: Data(contentsOf: url))
            } else if FileManager.default.fileExists(atPath: legacyURL.path) {
                let legacy = try JSONDecoder().decode([ChatMessage].self, from: Data(contentsOf: legacyURL))
                history = ConversationHistory(legacyMessages: legacy)
                saveHistory()
                try? FileManager.default.removeItem(at: legacyURL)
            }
            if history.current == nil { history.startNew() }
            if let queueURL, FileManager.default.fileExists(atPath: queueURL.path) {
                queue = try JSONDecoder().decode(OfflineQueue.self, from: Data(contentsOf: queueURL))
            }
        } catch {
            historyNotice = "No se ha podido recuperar el historial anterior."
            if history.current == nil { history.startNew() }
        }
    }
}

private extension GrokiSnapshot {
    var withoutDate: GrokiSnapshot {
        var copy = self
        copy.updatedAt = .distantPast
        return copy
    }
}
