import Foundation
import CryptoKit

struct AssistantHTTPResponse: Sendable {
    let data: Data
    let statusCode: Int
}

protocol AssistantTransport: Sendable {
    func send(_ request: URLRequest) async throws -> AssistantHTTPResponse
}

// No sigue redirecciones: impide otro POST y que una redirección reciba la clave.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class URLSessionTransport: AssistantTransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 8
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }

    func send(_ request: URLRequest) async throws -> AssistantHTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return AssistantHTTPResponse(data: data, statusCode: http.statusCode)
    }

    deinit { session.invalidateAndCancel() }
}

protocol ReplyCursorStore: Sendable {
    func load(for channel: String) async throws -> String?
    func save(_ id: String, for channel: String) async throws
}

struct KeychainReplyCursorStore: ReplyCursorStore {
    private func account(for channel: String) -> String {
        let digest = SHA256.hash(data: Data(channel.utf8))
        return "reply-cursor." + digest.map { String(format: "%02x", $0) }.joined()
    }

    func load(for channel: String) async throws -> String? {
        guard let data = try KeychainStore.load(account: account(for: channel)) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ id: String, for channel: String) async throws {
        try KeychainStore.save(data: Data(id.utf8), account: account(for: channel))
    }
}

actor AssistantClient {
    private let transport: any AssistantTransport
    private let cursorStore: any ReplyCursorStore
    private let pollInterval: Duration
    private let replyTimeout: Duration
    private let deliveryTimeout: TimeInterval

    init(
        transport: any AssistantTransport = URLSessionTransport(),
        cursorStore: any ReplyCursorStore = KeychainReplyCursorStore(),
        pollInterval: Duration = .seconds(3),
        replyTimeout: Duration = .seconds(180),
        deliveryTimeout: TimeInterval = 8
    ) {
        self.transport = transport
        self.cursorStore = cursorStore
        self.pollInterval = pollInterval
        self.replyTimeout = replyTimeout
        self.deliveryTimeout = deliveryTimeout
    }

    /// - Parameters:
    ///   - replyID: reuse the same id when resending a queued request so the routine can deduplicate.
    ///   - onStatus: called once per intermediate `{"type":"status"}` message, in order.
    func perform(
        action: AssistantAction,
        text: String,
        configuration: AssistantConfiguration,
        replyID: UUID = UUID(),
        conversationID: String? = nil,
        sentAt: Date = Date(),
        onAccepted: @escaping @Sendable () async -> Void = {},
        onStatus: @escaping @Sendable (AssistantStatus) async -> Void = { _ in }
    ) async throws -> AssistantReply {
        try Task.checkCancellation()
        do {
            try configuration.validate()
        } catch {
            throw AssistantError.configurationInvalid
        }
        let payload = AssistantRequest(action: action, text: text, replyID: replyID, date: sentAt,
                                       conversationID: conversationID)
        var request = URLRequest(url: configuration.webhookURL)
        request.httpMethod = "POST"
        request.timeoutInterval = deliveryTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(configuration.key)", forHTTPHeaderField: "Authorization")
        request.setValue(configuration.key, forHTTPHeaderField: "X-Automation-Key")
        request.httpBody = try JSONEncoder().encode(payload)
        let delivery: AssistantHTTPResponse
        do {
            delivery = try await send(request, within: .seconds(deliveryTimeout))
        } catch {
            try Task.checkCancellation()
            throw AssistantError.offline
        }
        switch delivery.statusCode {
        case 200..<300: break
        case 408, 429, 500..<600: throw AssistantError.offline
        default: throw AssistantError.deliveryFailed
        }

        // Un 200 solo confirma recepción. Su cuerpo jamás se trata como respuesta.
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: replyTimeout)
        try Task.checkCancellation()
        await onAccepted()
        var since = (try? await cursorStore.load(for: configuration.channel)) ?? "all"
        var seenStatuses = Set<String>()

        while clock.now < deadline {
            try Task.checkCancellation()
            let pollStarted = clock.now
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = "ntfy.sh"
            parts.path = "/\(configuration.channel)/json"
            parts.queryItems = [URLQueryItem(name: "poll", value: "1"), URLQueryItem(name: "since", value: since)]
            guard let url = parts.url else { throw AssistantError.configurationInvalid }
            var poll = URLRequest(url: url)
            poll.httpMethod = "GET"
            poll.cachePolicy = .reloadIgnoringLocalCacheData
            poll.timeoutInterval = 8
            do {
                let remaining = clock.now.duration(to: deadline)
                guard remaining > .zero else { throw AssistantError.replyTimedOut }
                let result = try await send(poll, within: min(.seconds(8), remaining))
                try Task.checkCancellation()
                guard clock.now < deadline else { throw AssistantError.replyTimedOut }
                if result.statusCode == 200 {
                    let parsed = NtfyParser.parse(result.data, matching: payload.replyId)
                    if let id = parsed.lastMessageID {
                        since = id
                        // Si el llavero está temporalmente bloqueado, se conserva el cursor en memoria.
                        try? await cursorStore.save(id, for: configuration.channel)
                    }
                    for status in parsed.statuses {
                        let key = status.messageID ?? status.text
                        guard seenStatuses.insert(key).inserted else { continue }
                        try Task.checkCancellation()
                        await onStatus(status)
                    }
                    try Task.checkCancellation()
                    if let reply = parsed.reply { return reply }
                } else if result.statusCode == 400, since != "all" {
                    // ntfy puede haber eliminado de su caché el id guardado.
                    since = "all"
                }
            } catch {
                try Task.checkCancellation()
                if clock.now >= deadline { throw AssistantError.replyTimedOut }
                // Solo se vuelve a consultar ntfy. Nunca se reenvía la tarea del webhook.
            }
            try await clock.sleep(until: min(deadline, pollStarted.advanced(by: pollInterval)))
        }
        throw AssistantError.replyTimedOut
    }

    private func send(_ request: URLRequest, within timeout: Duration) async throws -> AssistantHTTPResponse {
        let transport = self.transport
        return try await withThrowingTaskGroup(of: AssistantHTTPResponse.self) { group in
            group.addTask { try await transport.send(request) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }
}
