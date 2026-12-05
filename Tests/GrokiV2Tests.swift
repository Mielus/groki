import Foundation
import XCTest

final class StatusProtocolTests: XCTestCase {
    func testMessageWithoutTypeIsFinalForV1Routines() throws {
        let data = try ntfy(id: "1", ["replyId": "wanted", "text": "Hecho", "mood": "happy"])
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertEqual(result.reply, AssistantReply(replyId: "wanted", text: "Hecho", mood: .happy))
        XCTAssertTrue(result.statuses.isEmpty)
    }

    func testStatusStepsAreReportedInOrderBeforeTheFinalReply() throws {
        var data = try ntfy(id: "1", ["replyId": "wanted", "type": "status", "text": "Buscando vuelos…"])
        data.append(Data("\n".utf8))
        data.append(try ntfy(id: "2", ["replyId": "other", "type": "status", "text": "No es mío"]))
        data.append(Data("\n".utf8))
        data.append(try ntfy(id: "3", ["replyId": "wanted", "type": "status", "text": "Comparando precios…", "mood": "surprised"]))
        data.append(Data("\n".utf8))
        data.append(try ntfy(id: "4", ["replyId": "wanted", "type": "final", "text": "El más barato sale a las 7:05", "mood": "love"]))
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertEqual(result.statuses.map(\.text), ["Buscando vuelos…", "Comparando precios…"])
        XCTAssertEqual(result.statuses.map(\.messageID), ["1", "3"])
        XCTAssertEqual(result.statuses.last?.mood, .surprised)
        XCTAssertEqual(result.reply?.text, "El más barato sale a las 7:05")
        XCTAssertEqual(result.reply?.mood, .love)
        XCTAssertEqual(result.lastMessageID, "4")
    }

    func testFinalWithoutMoodDefaultsToHappyAndUnknownTypesAreIgnored() throws {
        var data = try ntfy(id: "1", ["replyId": "wanted", "type": "debug", "text": "interno"])
        data.append(Data("\n".utf8))
        data.append(try ntfy(id: "2", ["replyId": "wanted", "type": "final", "text": "Listo"]))
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertTrue(result.statuses.isEmpty)
        XCTAssertEqual(result.reply?.mood, .happy)
    }

    func testEmptyStatusIsIgnored() throws {
        let data = try ntfy(id: "1", ["replyId": "wanted", "type": "status", "text": "   "])
        XCTAssertTrue(NtfyParser.parse(data, matching: "wanted").statuses.isEmpty)
    }

    func testConversationIDIsSentOnlyWhenPresent() throws {
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            AssistantRequest(action: .talk, text: "Hola"))) as? [String: Any]
        XCTAssertNil(plain?["conversationId"])
        let threaded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            AssistantRequest(action: .talk, text: "Hola", conversationID: "abc"))) as? [String: Any]
        XCTAssertEqual(threaded?["conversationId"] as? String, "abc")
    }

    private func ntfy(id: String, _ payload: [String: String]) throws -> Data {
        let inner = try JSONSerialization.data(withJSONObject: payload)
        return try JSONSerialization.data(withJSONObject: [
            "id": id, "event": "message", "message": String(decoding: inner, as: UTF8.self)
        ])
    }
}

final class ConversationHistoryTests: XCTestCase {
    func testLegacyV1HistoryFileDecodesIntoOneConversation() throws {
        let legacy = """
        [{"id":"0E6B1B8C-8D8F-4C2E-9C52-1D6F2A2C8E01","speaker":"user","text":"Hola","date":700000000},
         {"id":"0E6B1B8C-8D8F-4C2E-9C52-1D6F2A2C8E02","speaker":"groki","text":"¡Hola!","mood":"happy","date":700000010}]
        """
        let messages = try JSONDecoder().decode([ChatMessage].self, from: Data(legacy.utf8))
        let history = ConversationHistory(legacyMessages: messages)
        XCTAssertEqual(history.conversations.count, 1)
        XCTAssertEqual(history.current?.messages.count, 2)
        XCTAssertEqual(history.current?.title, "Hola")
        XCTAssertEqual(history.current?.messages.last?.mood, .happy)
        XCTAssertNil(history.current?.messages.first?.delivery)
    }

    func testMessagesContinueTheCurrentConversationUntilItGoesIdle() {
        var history = ConversationHistory()
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = history.startNew(at: start)
        history.append(ChatMessage(speaker: .user, text: "Uno", date: start), to: first)
        XCTAssertEqual(history.conversationForNewMessage(at: start.addingTimeInterval(60)), first)
        let later = start.addingTimeInterval(ConversationHistory.idleGap + 1)
        let second = history.conversationForNewMessage(at: later)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(history.currentID, second)
    }

    func testResumingAnOldConversationKeepsItsID() {
        var history = ConversationHistory()
        let first = history.startNew()
        history.append(ChatMessage(speaker: .user, text: "Viaje a Roma"), to: first)
        let second = history.startNew()
        history.append(ChatMessage(speaker: .user, text: "Otra cosa"), to: second)
        history.resume(first)
        XCTAssertEqual(history.conversationForNewMessage(), first)
        XCTAssertEqual(history.conversations.first?.id, second, "Newest activity first until a new message arrives")
        history.append(ChatMessage(speaker: .user, text: "¿Y el hotel?"), to: first)
        XCTAssertEqual(history.conversations.first?.id, first)
    }

    func testStartingNewWhileCurrentIsEmptyReusesIt() {
        var history = ConversationHistory()
        let first = history.startNew()
        XCTAssertEqual(history.startNew(), first)
        XCTAssertEqual(history.conversations.count, 1)
    }

    func testLimitsAndDeletion() {
        var history = ConversationHistory()
        var ids: [UUID] = []
        for index in 0..<(ConversationHistory.maximumConversations + 5) {
            let id = history.startNew()
            ids.append(id)
            history.append(ChatMessage(speaker: .user, text: "Mensaje \(index)"), to: id)
        }
        XCTAssertEqual(history.conversations.count, ConversationHistory.maximumConversations)
        let current = history.currentID!
        for index in 0..<(ConversationHistory.maximumMessages + 3) {
            history.append(ChatMessage(speaker: .groki, text: "\(index)"), to: current)
        }
        XCTAssertEqual(history.current?.messages.count, ConversationHistory.maximumMessages)
        history.delete(current)
        XCTAssertNil(history.conversation(current))
        XCTAssertNotNil(history.currentID)
    }

    func testUpdateMessageChangesDeliveryState() {
        var history = ConversationHistory()
        let id = history.startNew()
        let message = ChatMessage(speaker: .user, text: "Hola", delivery: .sending)
        history.append(message, to: id)
        history.updateMessage(message.id, in: id) { $0.delivery = .queued }
        XCTAssertEqual(history.current?.messages.first?.delivery, .queued)
    }

    func testHistoryRoundTrips() throws {
        var history = ConversationHistory()
        let id = history.startNew()
        history.append(ChatMessage(speaker: .groki, text: "Listo", mood: .love, steps: ["Paso 1"]), to: id)
        let decoded = try JSONDecoder().decode(ConversationHistory.self, from: JSONEncoder().encode(history))
        XCTAssertEqual(decoded, history)
    }
}

final class OfflineQueueTests: XCTestCase {
    private func request(_ date: Date, text: String = "Hola") -> PendingRequest {
        PendingRequest(replyID: UUID(), text: text, conversationID: UUID(), messageID: UUID(),
                       createdAt: date, attempts: 1, nextAttemptAt: date)
    }

    func testOldestDueRequestGoesFirstAndBackoffDelaysRetries() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var queue = OfflineQueue()
        let first = request(now, text: "Primero")
        let second = request(now.addingTimeInterval(1), text: "Segundo")
        queue.enqueue(first)
        queue.enqueue(second)
        XCTAssertEqual(queue.nextDue(at: now)?.text, "Primero")
        queue.markFailedAttempt(first.replyID, at: now)
        XCTAssertNil(queue.nextDue(at: now.addingTimeInterval(5)))
        XCTAssertEqual(queue.nextDue(at: now.addingTimeInterval(OfflineQueue.backoff(afterAttempts: 2)))?.text, "Primero")
        queue.retryAllNow(at: now)
        XCTAssertEqual(queue.nextDue(at: now)?.replyID, first.replyID)
        queue.remove(first.replyID)
        XCTAssertEqual(queue.nextDue(at: now.addingTimeInterval(1))?.text, "Segundo")
    }

    func testBackoffGrowsAndIsCapped() {
        XCTAssertEqual(OfflineQueue.backoff(afterAttempts: 1), 10)
        XCTAssertEqual(OfflineQueue.backoff(afterAttempts: 2), 20)
        XCTAssertEqual(OfflineQueue.backoff(afterAttempts: 3), 40)
        XCTAssertEqual(OfflineQueue.backoff(afterAttempts: 50), 300)
    }

    func testDuplicatesAreIgnoredAndOverflowDropsOldest() {
        let now = Date()
        var queue = OfflineQueue()
        let first = request(now)
        queue.enqueue(first)
        XCTAssertNil(queue.enqueue(first))
        XCTAssertEqual(queue.count, 1)
        for _ in 1..<OfflineQueue.maximumItems { queue.enqueue(request(now)) }
        let dropped = queue.enqueue(request(now))
        XCTAssertEqual(dropped?.replyID, first.replyID)
        XCTAssertEqual(queue.count, OfflineQueue.maximumItems)
    }

    func testExpiredRequestsAreRemoved() {
        let now = Date()
        var queue = OfflineQueue()
        let old = request(now.addingTimeInterval(-OfflineQueue.maximumAge - 1))
        queue.enqueue(old)
        queue.enqueue(request(now))
        XCTAssertEqual(queue.removeExpired(at: now).map(\.replyID), [old.replyID])
        XCTAssertEqual(queue.count, 1)
    }
}

final class SettingsTests: XCTestCase {
    func testMissingAndUnknownValuesFallBackToDefaults() throws {
        let json = #"{"voiceEnabled":false,"theme":"dorado","speechRate":9}"#
        let settings = try JSONDecoder().decode(GrokiSettings.self, from: Data(json.utf8))
        XCTAssertFalse(settings.voiceEnabled)
        XCTAssertEqual(settings.theme, .azul)
        XCTAssertEqual(settings.speechRate, GrokiSettings.speechRateRange.upperBound)
        XCTAssertTrue(settings.walkieTalkie)
        XCTAssertEqual(settings.shortcuts.map(\.text), GrokiSettings.defaultShortcuts.map(\.text))
    }

    func testCorruptDataLoadsDefaults() {
        XCTAssertEqual(GrokiSettings.load(from: Data("nope".utf8)), .default)
        XCTAssertEqual(GrokiSettings.load(from: nil), .default)
    }

    func testNormalizationTrimsAndLimitsShortcuts() {
        var settings = GrokiSettings.default
        settings.shortcuts = [QuickPrompt(text: "  ¿Qué tengo hoy?  "), QuickPrompt(text: "   ")]
            + (0..<20).map { QuickPrompt(text: "Atajo \($0)") }
        let normalized = settings.normalized()
        XCTAssertEqual(normalized.shortcuts.first?.text, "¿Qué tengo hoy?")
        XCTAssertEqual(normalized.shortcuts.count, GrokiSettings.maximumShortcuts)
    }

    func testOpenEndedShortcutsCompleteWithWhatYouSay() {
        let remind = QuickPrompt(text: "Recuérdame…")
        XCTAssertTrue(remind.expectsMore)
        XCTAssertEqual(remind.message(completing: " comprar pan "), "Recuérdame comprar pan")
        XCTAssertEqual(QuickPrompt(text: "Recuérdame...").message(completing: "llamar"), "Recuérdame llamar")
        let fixed = QuickPrompt(text: "Cartelera de hoy")
        XCTAssertFalse(fixed.expectsMore)
        XCTAssertEqual(fixed.message(completing: "ignorado"), "Cartelera de hoy")
    }

    func testSnapshotRoundTripsThroughDefaults() throws {
        let suite = "groki.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(GrokiSnapshot.load(from: defaults), .placeholder)
        let snapshot = GrokiSnapshot(mood: .love, text: "Hecho", isWorking: false, pendingCount: 2,
                                     theme: .morado, updatedAt: Date(timeIntervalSince1970: 5))
        snapshot.save(to: defaults)
        XCTAssertEqual(GrokiSnapshot.load(from: defaults), snapshot)
    }
}
