import Foundation
import XCTest

@MainActor
final class AssistantClientTests: XCTestCase {
    // Datos ficticios: el transporte de abajo impide cualquier conexión real.
    private var configuration: AssistantConfiguration {
        AssistantConfiguration(
            webhookURL: URL(string: "https://example.invalid/assistant")!,
            key: "unit-test-key-not-a-secret",
            channel: "unit-test-channel"
        )
    }

    func testPOSTHasRequiredHeadersAndIgnores200BodyUntilMatchingNtfyReply() async throws {
        let transport = TestAssistantTransport(mode: .replyAfterOtherMessage)
        let cursors = MemoryCursorStore()
        let accepted = AcceptanceProbe()
        let client = AssistantClient(
            transport: transport, cursorStore: cursors,
            pollInterval: .milliseconds(1), replyTimeout: .seconds(1)
        )
        let reply = try await client.perform(action: .talk, text: "Ayúdame", configuration: configuration) {
            await accepted.record()
        }
        let requests = await transport.recordedRequests()
        let post = try XCTUnwrap(requests.first)
        XCTAssertEqual(post.httpMethod, "POST")
        XCTAssertEqual(post.timeoutInterval, 8)
        XCTAssertEqual(post.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(post.value(forHTTPHeaderField: "Authorization"), "Bearer unit-test-key-not-a-secret")
        XCTAssertEqual(post.value(forHTTPHeaderField: "X-Automation-Key"), "unit-test-key-not-a-secret")
        let body = try JSONDecoder().decode(AssistantRequest.self, from: XCTUnwrap(post.httpBody))
        XCTAssertEqual(body.action, .talk)
        XCTAssertEqual(body.text, "Ayúdame")
        XCTAssertEqual(reply.replyId, body.replyId)
        XCTAssertEqual(reply.text, "Respuesta real del canal")
        XCTAssertEqual(reply.mood, .love)
        XCTAssertEqual(requests.filter { $0.httpMethod == "POST" }.count, 1)
        let polls = requests.filter { $0.httpMethod == "GET" }
        XCTAssertEqual(polls.count, 2)
        XCTAssertEqual(queryValue("since", in: polls[0]), "all")
        XCTAssertEqual(queryValue("since", in: polls[1]), "other-message-id")
        XCTAssertEqual(queryValue("poll", in: polls[0]), "1")
        XCTAssertEqual(polls[0].url?.host, "ntfy.sh")
        XCTAssertNil(polls[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(polls[0].value(forHTTPHeaderField: "X-Automation-Key"))
        let count = await accepted.count
        let saved = await cursors.load(for: configuration.channel)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(saved, "matching-message-id")
    }

    func testRejectedPOSTDoesNotPollOrRetry() async throws {
        let transport = TestAssistantTransport(mode: .httpRejected)
        let accepted = AcceptanceProbe()
        let client = AssistantClient(transport: transport, cursorStore: MemoryCursorStore())
        do {
            _ = try await client.perform(action: .ping, text: "", configuration: configuration) {
                await accepted.record()
            }
            XCTFail("Un 401 debe fallar.")
        } catch AssistantError.deliveryFailed {
            // Resultado esperado.
        } catch {
            XCTFail("Error inesperado: \(type(of: error))")
        }
        let requests = await transport.recordedRequests()
        let count = await accepted.count
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.httpMethod, "POST")
        XCTAssertEqual(count, 0)
        let data = try XCTUnwrap(requests.first?.httpBody)
        let body = try JSONDecoder().decode(AssistantRequest.self, from: data)
        XCTAssertEqual(body.action, .ping)
    }

    func testTemporaryServerErrorIsReportedAsOfflineWithoutPolling() async {
        let transport = TestAssistantTransport(mode: .httpUnavailable)
        let client = AssistantClient(transport: transport, cursorStore: MemoryCursorStore())
        do {
            _ = try await client.perform(action: .talk, text: "Hola", configuration: configuration)
            XCTFail("Un 503 debe permitir reintentar más tarde.")
        } catch AssistantError.offline {
        } catch {
            XCTFail("Error inesperado: \(type(of: error))")
        }
        let requests = await transport.recordedRequests()
        XCTAssertEqual(requests.count, 1)
    }

    func testNetworkFailureIsOfflineAndDoesNotRetryPOST() async {
        let transport = TestAssistantTransport(mode: .transportFailure)
        let client = AssistantClient(transport: transport, cursorStore: MemoryCursorStore())
        do {
            _ = try await client.perform(action: .talk, text: "Hola", configuration: configuration)
            XCTFail("Una caída de red debe fallar.")
        } catch AssistantError.offline {
        } catch {
            XCTFail("Error inesperado: \(type(of: error))")
        }
        let requests = await transport.recordedRequests()
        XCTAssertEqual(requests.count, 1)
    }

    func testDeliveryDeadlineDoesNotRetryPOST() async {
        let transport = TestAssistantTransport(mode: .hangingPost)
        let client = AssistantClient(
            transport: transport, cursorStore: MemoryCursorStore(), deliveryTimeout: 0.01
        )
        do {
            _ = try await client.perform(action: .talk, text: "Hola", configuration: configuration)
            XCTFail("Un envío bloqueado debe agotar el plazo.")
        } catch AssistantError.offline {
        } catch {
            XCTFail("Error inesperado: \(type(of: error))")
        }
        let requests = await transport.recordedRequests()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.httpMethod, "POST")
    }

    func testReplyDeadlineNeverRepostsTheTask() async {
        let transport = TestAssistantTransport(mode: .neverReply)
        let client = AssistantClient(
            transport: transport, cursorStore: MemoryCursorStore(),
            pollInterval: .milliseconds(3), replyTimeout: .milliseconds(25)
        )
        do {
            _ = try await client.perform(action: .talk, text: "Hola", configuration: configuration)
            XCTFail("Sin respuesta debe agotarse el plazo.")
        } catch AssistantError.replyTimedOut {
        } catch {
            XCTFail("Error inesperado: \(type(of: error))")
        }
        let requests = await transport.recordedRequests()
        XCTAssertEqual(requests.filter { $0.httpMethod == "POST" }.count, 1)
        XCTAssertFalse(requests.filter { $0.httpMethod == "GET" }.isEmpty)
    }

    func testSavedCursorAndExpiredCursorFallback() async throws {
        let transport = TestAssistantTransport(mode: .expiredCursor)
        let cursors = MemoryCursorStore()
        await cursors.save("expired-message-id", for: configuration.channel)
        let client = AssistantClient(
            transport: transport, cursorStore: cursors,
            pollInterval: .milliseconds(1), replyTimeout: .seconds(1)
        )
        _ = try await client.perform(action: .ping, text: "", configuration: configuration)
        let polls = await transport.recordedRequests().filter { $0.httpMethod == "GET" }
        XCTAssertEqual(polls.count, 2)
        XCTAssertEqual(queryValue("since", in: polls[0]), "expired-message-id")
        XCTAssertEqual(queryValue("since", in: polls[1]), "all")
    }

    func testCancellationStopsPollingWithoutRetryingTheTask() async {
        let transport = TestAssistantTransport(mode: .hangingPoll)
        let client = AssistantClient(transport: transport, cursorStore: MemoryCursorStore())
        let configuration = configuration
        let task = Task {
            try await client.perform(action: .talk, text: "Hola", configuration: configuration)
        }
        await transport.waitForFirstPoll()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("La cancelación debe terminar la espera.")
        } catch is CancellationError {
        } catch {
            XCTFail("Error inesperado: \(type(of: error))")
        }
        let requests = await transport.recordedRequests()
        XCTAssertEqual(requests.filter { $0.httpMethod == "POST" }.count, 1)
        XCTAssertEqual(requests.filter { $0.httpMethod == "GET" }.count, 1)
    }

    func testStatusStepsArriveInOrderOnceAndThenTheFinalReply() async throws {
        let transport = TestAssistantTransport(mode: .statusThenReply)
        let steps = StepRecorder()
        let client = AssistantClient(
            transport: transport, cursorStore: MemoryCursorStore(),
            pollInterval: .milliseconds(1), replyTimeout: .seconds(1)
        )
        let replyID = UUID()
        let reply = try await client.perform(
            action: .talk, text: "Busca vuelos", configuration: configuration,
            replyID: replyID, conversationID: "conversation-1",
            onStatus: { await steps.record($0.text) }
        )
        let recorded = await steps.values
        XCTAssertEqual(recorded, ["Buscando vuelos…", "Comparando precios…"])
        XCTAssertEqual(reply.replyId, replyID.uuidString)
        XCTAssertEqual(reply.text, "Respuesta real del canal")
        let requests = await transport.recordedRequests()
        let post = try XCTUnwrap(requests.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(post.httpBody)) as? [String: Any])
        XCTAssertEqual(json["conversationId"] as? String, "conversation-1")
        XCTAssertEqual(json["replyId"] as? String, replyID.uuidString)
    }

    private func queryValue(_ name: String, in request: URLRequest) -> String? {
        guard let url = request.url else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == name }?.value
    }
}

private actor AcceptanceProbe {
    private(set) var count = 0
    func record() { count += 1 }
}

private actor StepRecorder {
    private(set) var values: [String] = []
    func record(_ value: String) { values.append(value) }
}

private actor MemoryCursorStore: ReplyCursorStore {
    private var values: [String: String] = [:]
    func load(for channel: String) -> String? { values[channel] }
    func save(_ id: String, for channel: String) { values[channel] = id }
}

private actor TestAssistantTransport: AssistantTransport {
    enum Mode: Sendable {
        case replyAfterOtherMessage, httpRejected, httpUnavailable, transportFailure, hangingPost
        case neverReply, expiredCursor, hangingPoll, statusThenReply
    }

    private let mode: Mode
    private var requests: [URLRequest] = []
    private var replyID = ""
    private var polls = 0
    private var pollContinuation: CheckedContinuation<Void, Never>?

    init(mode: Mode) { self.mode = mode }

    func recordedRequests() -> [URLRequest] { requests }

    func waitForFirstPoll() async {
        if polls > 0 { return }
        await withCheckedContinuation { pollContinuation = $0 }
    }

    func send(_ request: URLRequest) async throws -> AssistantHTTPResponse {
        requests.append(request)
        if request.httpMethod == "POST" {
            if mode == .transportFailure { throw URLError(.notConnectedToInternet) }
            if mode == .httpRejected { return AssistantHTTPResponse(data: Data(), statusCode: 401) }
            if mode == .httpUnavailable { return AssistantHTTPResponse(data: Data(), statusCode: 503) }
            if mode == .hangingPost { try await Task.sleep(for: .seconds(60)) }
            guard let body = request.httpBody else { throw URLError(.badServerResponse) }
            replyID = try JSONDecoder().decode(AssistantRequest.self, from: body).replyId
            // Aunque tenga forma de respuesta válida, este cuerpo se debe ignorar.
            let falseReply = AssistantReply(replyId: replyID, text: "NO usar cuerpo del POST", mood: .sad)
            return AssistantHTTPResponse(data: try JSONEncoder().encode(falseReply), statusCode: 200)
        }
        polls += 1
        pollContinuation?.resume()
        pollContinuation = nil
        if mode == .hangingPoll { try await Task.sleep(for: .seconds(60)) }
        if mode == .neverReply { return AssistantHTTPResponse(data: Data(), statusCode: 200) }
        if mode == .expiredCursor, polls == 1 {
            return AssistantHTTPResponse(data: Data(), statusCode: 400)
        }
        if mode == .statusThenReply, polls == 1 {
            return try statuses(["Buscando vuelos…"], firstID: 1)
        }
        if mode == .statusThenReply, polls == 2 {
            // The first step again (cursor rewound) must not be reported twice.
            return try statuses(["Buscando vuelos…", "Comparando precios…"], firstID: 1)
        }
        if mode == .replyAfterOtherMessage, polls == 1 {
            return try message(id: "other-message-id", replyID: "different-reply-id", text: "Otra petición")
        }
        return try message(id: "matching-message-id", replyID: replyID, text: "Respuesta real del canal")
    }

    private func statuses(_ texts: [String], firstID: Int) throws -> AssistantHTTPResponse {
        var data = Data()
        for (offset, text) in texts.enumerated() {
            let inner = try JSONSerialization.data(withJSONObject: ["replyId": replyID, "type": "status", "text": text])
            let envelope = ["id": "status-\(firstID + offset)", "event": "message",
                            "message": String(decoding: inner, as: UTF8.self)]
            data.append(try JSONEncoder().encode(envelope))
            data.append(Data("\n".utf8))
        }
        return AssistantHTTPResponse(data: data, statusCode: 200)
    }

    private func message(id: String, replyID: String, text: String) throws -> AssistantHTTPResponse {
        let reply = AssistantReply(replyId: replyID, text: text, mood: .love)
        let inner = try JSONEncoder().encode(reply)
        let envelope = ["id": id, "event": "message", "message": String(decoding: inner, as: UTF8.self)]
        return AssistantHTTPResponse(data: try JSONEncoder().encode(envelope), statusCode: 200)
    }
}
