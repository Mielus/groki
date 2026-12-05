import Foundation
import XCTest

final class AssistantProtocolTests: XCTestCase {
    func testCanceledDictationCannotDeliverItsLateResult() {
        var session = DictationSession()
        let id = session.begin()
        session.cancel()
        XCTAssertFalse(session.isActive)
        XCTAssertFalse(session.finish(id))
    }

    func testNewDictationIgnoresPreviousCallbackAndAcceptsCurrentOnlyOnce() {
        var session = DictationSession()
        let old = session.begin()
        let current = session.begin()
        XCTAssertFalse(session.finish(old))
        XCTAssertTrue(session.isActive)
        XCTAssertTrue(session.finish(current))
        XCTAssertFalse(session.isActive)
        XCTAssertFalse(session.finish(current))
    }

    func testTalkUsesExactFieldNamesAndValues() throws {
        let id = try XCTUnwrap(UUID(uuidString: "CA8C934A-E156-4D33-963B-3A1F953B956F"))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let request = AssistantRequest(action: .talk, text: "Recuérdame mi tarea", replyID: id, date: date)
        let data = try JSONEncoder().encode(request)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(Set(json.keys), ["action", "text", "replyId", "sentAt"])
        XCTAssertEqual(json["action"] as? String, "talk")
        XCTAssertEqual(json["text"] as? String, "Recuérdame mi tarea")
        XCTAssertEqual(json["replyId"] as? String, id.uuidString)
        let sentAt = try XCTUnwrap(json["sentAt"] as? String)
        let formatter = ISO8601DateFormatter()
        let decodedDate: Date?
        if let decoded = formatter.date(from: sentAt) {
            decodedDate = decoded
        } else {
            formatter.formatOptions.insert(.withFractionalSeconds)
            decodedDate = formatter.date(from: sentAt)
        }
        XCTAssertEqual(decodedDate, date)
    }

    func testTalkTruncatesAt500CharactersWithoutSplittingEmoji() {
        let character = "👨‍👩‍👧‍👦"
        let text = String(repeating: character, count: 505)
        let request = AssistantRequest(action: .talk, text: text)
        XCTAssertEqual(request.text.count, 500)
        XCTAssertEqual(request.text, String(repeating: character, count: 500))
    }

    func testEachRequestGetsANewReplyID() {
        let first = AssistantRequest(action: .talk, text: "Hola")
        let second = AssistantRequest(action: .talk, text: "Hola")
        XCTAssertNotEqual(first.replyId, second.replyId)
        XCTAssertNotNil(UUID(uuidString: first.replyId))
        XCTAssertNotNil(UUID(uuidString: second.replyId))
    }

    func testNtfyLineExtractsReplyIDTextMoodAndCursor() throws {
        let data = try event(id: "ntfy-1", replyID: "wanted", text: "Ya está hecho", mood: "happy")
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertEqual(result.reply?.replyId, "wanted")
        XCTAssertEqual(result.reply?.text, "Ya está hecho")
        XCTAssertEqual(result.reply?.mood, .happy)
        XCTAssertEqual(result.lastMessageID, "ntfy-1")
    }

    func testResponsesForAnotherRequestAreDiscardedButAdvanceCursor() throws {
        let data = try event(id: "ntfy-other", replyID: "other", text: "Respuesta antigua", mood: "sad")
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertNil(result.reply)
        XCTAssertEqual(result.lastMessageID, "ntfy-other")
    }

    func testNDJSONSkipsMalformedLinesAndControlEvents() throws {
        var data = Data("{\"event\":\"open\",\"id\":\"open-id\"}\nnot JSON\n\n".utf8)
        data.append(try event(id: "ntfy-before", replyID: "other", text: "Otra conversación", mood: "thinking"))
        data.append(Data("\n".utf8))
        data.append(try event(id: "ntfy-match", replyID: "wanted", text: "Con cariño", mood: "love"))
        data.append(Data("\n{\"event\":\"keepalive\",\"id\":\"keepalive-id\"}\n".utf8))
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertEqual(result.reply?.mood, .love)
        XCTAssertEqual(result.reply?.text, "Con cariño")
        XCTAssertEqual(result.lastMessageID, "ntfy-match")
    }

    func testCursorIsLastMessageEvenIfMatchAppearsEarlier() throws {
        var data = try event(id: "matching-id", replyID: "wanted", text: "Hecho", mood: "surprised")
        data.append(Data("\n".utf8))
        data.append(try event(id: "last-id", replyID: "different", text: "Otra respuesta", mood: "sleepy"))
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertEqual(result.reply?.replyId, "wanted")
        XCTAssertEqual(result.lastMessageID, "last-id")
    }

    func testMalformedMessageCannotBecomeAnAssistantReply() {
        let data = Data("{\"event\":\"message\",\"id\":\"invalid-inner\",\"message\":\"this is not JSON\"}".utf8)
        let result = NtfyParser.parse(data, matching: "wanted")
        XCTAssertNil(result.reply)
        XCTAssertEqual(result.lastMessageID, "invalid-inner")
    }

    private func event(id: String, replyID: String, text: String, mood: String) throws -> Data {
        let inner = try JSONSerialization.data(withJSONObject: ["replyId": replyID, "text": text, "mood": mood])
        let message = try XCTUnwrap(String(data: inner, encoding: .utf8))
        return try JSONSerialization.data(withJSONObject: ["id": id, "event": "message", "message": message])
    }
}

final class VoiceProtocolTests: XCTestCase {
    func testAudioPacketKeepsIDAndFitsImmediateTransport() throws {
        let id = UUID()
        let data = Data(repeating: 42, count: VoicePacket.maximumAudioBytes)
        let encoded = try VoicePacket(id: id, audio: data).encoded()
        XCTAssertLessThan(encoded.count, VoicePacket.maximumPacketBytes)
        let decoded = try VoicePacket.decode(encoded)
        XCTAssertEqual(decoded.id, id)
        XCTAssertEqual(decoded.audio, data)
    }

    func testEmptyAndOversizedAudioAreRejected() {
        XCTAssertThrowsError(try VoicePacket(id: UUID(), audio: Data()))
        XCTAssertThrowsError(try VoicePacket(id: UUID(), audio: Data(repeating: 0, count: VoicePacket.maximumAudioBytes + 1)))
        XCTAssertThrowsError(try VoicePacket.decode(Data(repeating: 0, count: VoicePacket.maximumPacketBytes + 1)))
    }

    func testUnknownProtocolVersionIsRejected() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "version": 2, "id": UUID().uuidString, "audio": Data([1, 2, 3])
        ], format: .binary, options: 0)
        XCTAssertThrowsError(try VoicePacket.decode(data))
    }

    func testVoiceReplyMustBelongToCurrentRequest() {
        let reply = VoiceReply(id: UUID(), text: "Hola", error: nil)
        XCTAssertThrowsError(try reply.validatedText(for: UUID()))
    }

    func testVoiceReplyRejectsErrorsAndEmptyTextAndBoundsGraphemes() throws {
        let id = UUID()
        XCTAssertThrowsError(try VoiceReply(id: id, text: " ", error: nil).validatedText(for: id))
        XCTAssertThrowsError(try VoiceReply(id: id, text: "No enviar", error: .timedOut).validatedText(for: id))
        let emoji = "👨‍👩‍👧‍👦"
        let reply = VoiceReply(id: id, text: String(repeating: emoji, count: 510), error: nil)
        XCTAssertEqual(try reply.validatedText(for: id), String(repeating: emoji, count: 500))
    }

    func testSilenceStopsWithoutSending() {
        var detector = VoiceActivityDetector()
        XCTAssertEqual(detector.observe(decibels: -70, elapsed: 2), .keepRecording)
        XCTAssertEqual(detector.observe(decibels: -70, elapsed: 6), .noSpeech)
    }

    func testPauseAfterVoiceFinishesRecording() {
        var detector = VoiceActivityDetector()
        for time in [0.5, 0.6, 0.7] { _ = detector.observe(decibels: -20, elapsed: time) }
        XCTAssertTrue(detector.heardVoice)
        XCTAssertEqual(detector.observe(decibels: -70, elapsed: 1.8), .keepRecording)
        XCTAssertEqual(detector.observe(decibels: -70, elapsed: 2.8), .finish)
    }

    func testBriefNoiseDoesNotCountAsSpeech() {
        var detector = VoiceActivityDetector()
        _ = detector.observe(decibels: -20, elapsed: 0.1)
        _ = detector.observe(decibels: -70, elapsed: 0.2)
        XCTAssertFalse(detector.heardVoice)
        XCTAssertEqual(detector.observe(decibels: -70, elapsed: 6), .noSpeech)
    }

    func testContinuousSoundIsLimitedToTwentySeconds() {
        var detector = VoiceActivityDetector()
        for time in [0.1, 0.2, 0.3] { _ = detector.observe(decibels: -20, elapsed: time) }
        XCTAssertEqual(detector.observe(decibels: -20, elapsed: 19), .keepRecording)
        XCTAssertEqual(detector.observe(decibels: -20, elapsed: 20), .finish)
    }
}
