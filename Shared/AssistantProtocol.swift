import Foundation

enum AssistantAction: String, Codable, Sendable {
    case talk, ping
}

enum AssistantMood: String, Codable, Sendable, CaseIterable {
    case happy, thinking, sad, sleepy, surprised, love

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = AssistantMood(rawValue: value) ?? .thinking
    }
}

struct AssistantRequest: Codable, Sendable {
    let action: AssistantAction
    let text: String
    let replyId: String
    let sentAt: String
    /// Omitted from the JSON when nil, so v1 routines keep receiving the same four fields.
    let conversationId: String?

    init(action: AssistantAction, text: String, replyID: UUID = UUID(), date: Date = Date(),
         conversationID: String? = nil) {
        self.action = action
        self.text = String(text.prefix(500))
        replyId = replyID.uuidString
        sentAt = ISO8601DateFormatter().string(from: date)
        conversationId = conversationID
    }
}

struct AssistantReply: Codable, Sendable, Equatable {
    let replyId: String
    let text: String
    let mood: AssistantMood
}

/// An intermediate step published by the routine while it works, e.g. "Buscando vuelos…".
struct AssistantStatus: Sendable, Equatable {
    let replyId: String
    let text: String
    let mood: AssistantMood?
    /// ntfy message id, used to ignore the same step if the cursor is rewound.
    let messageID: String?
}

struct NtfyPollResult: Sendable {
    let reply: AssistantReply?
    let statuses: [AssistantStatus]
    let lastMessageID: String?
}

enum NtfyParser {
    private struct Envelope: Decodable {
        let id: String?
        let event: String?
        let message: String?
    }

    /// `type` absent means "final" so that v1 routines keep working unchanged.
    private struct Event: Decodable {
        let replyId: String
        let type: String?
        let text: String
        let mood: AssistantMood?
    }

    static func parse(_ data: Data, matching replyID: String) -> NtfyPollResult {
        let decoder = JSONDecoder()
        var reply: AssistantReply?
        var statuses: [AssistantStatus] = []
        var lastID: String?
        for line in data.split(separator: 0x0A) {
            guard let envelope = try? decoder.decode(Envelope.self, from: Data(line)),
                  envelope.event == nil || envelope.event == "message" else { continue }
            // Avanza también sobre mensajes de otras peticiones, nunca sobre keepalive/open.
            if let id = envelope.id, !id.isEmpty { lastID = id }
            guard reply == nil,
                  let message = envelope.message,
                  let event = try? decoder.decode(Event.self, from: Data(message.utf8)),
                  event.replyId == replyID else { continue }
            let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            switch event.type?.lowercased() {
            case nil, "final":
                reply = AssistantReply(replyId: event.replyId, text: event.text, mood: event.mood ?? .happy)
            case "status":
                statuses.append(AssistantStatus(replyId: event.replyId, text: String(text.prefix(140)),
                                                mood: event.mood, messageID: envelope.id))
            default:
                continue
            }
        }
        return NtfyPollResult(reply: reply, statuses: statuses, lastMessageID: lastID)
    }
}

enum AssistantError: Error, Sendable, Equatable {
    case configurationInvalid
    /// The webhook answered with a non-retryable status (e.g. 401, 404).
    case deliveryFailed
    /// No connection, a timeout or a temporary server error: safe to queue and resend
    /// later with the same replyId.
    case offline
    case replyTimedOut, pollingFailed
}

/// Accept one result from the current dictation only. Canceling or opening a
/// newer session invalidates delayed system callbacks before they can send.
struct DictationSession: Sendable {
    private(set) var id: UUID?
    var isActive: Bool { id != nil }

    mutating func begin() -> UUID {
        let next = UUID()
        id = next
        return next
    }

    mutating func finish(_ completedID: UUID) -> Bool {
        guard id == completedID else { return false }
        id = nil
        return true
    }

    mutating func cancel() { id = nil }
}
