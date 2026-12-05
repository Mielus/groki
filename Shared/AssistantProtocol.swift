import Foundation

enum AssistantAction: String, Codable, Sendable {
    case talk, ping
}

enum AssistantMood: String, Codable, Sendable {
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

    init(action: AssistantAction, text: String, replyID: UUID = UUID(), date: Date = Date()) {
        self.action = action
        self.text = String(text.prefix(500))
        replyId = replyID.uuidString
        sentAt = ISO8601DateFormatter().string(from: date)
    }
}

struct AssistantReply: Codable, Sendable, Equatable {
    let replyId: String
    let text: String
    let mood: AssistantMood
}

struct NtfyPollResult: Sendable {
    let reply: AssistantReply?
    let lastMessageID: String?
}

enum NtfyParser {
    private struct Envelope: Decodable {
        let id: String?
        let event: String?
        let message: String?
    }

    static func parse(_ data: Data, matching replyID: String) -> NtfyPollResult {
        let decoder = JSONDecoder()
        var reply: AssistantReply?
        var lastID: String?
        for line in data.split(separator: 0x0A) {
            guard let envelope = try? decoder.decode(Envelope.self, from: Data(line)),
                  envelope.event == nil || envelope.event == "message" else { continue }
            // Avanza también sobre mensajes de otras peticiones, nunca sobre keepalive/open.
            if let id = envelope.id, !id.isEmpty { lastID = id }
            guard let message = envelope.message,
                  let candidate = try? decoder.decode(AssistantReply.self, from: Data(message.utf8)),
                  candidate.replyId == replyID,
                  !candidate.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            reply = candidate
        }
        return NtfyPollResult(reply: reply, lastMessageID: lastID)
    }
}

enum AssistantError: Error, Sendable {
    case configurationInvalid, deliveryFailed, replyTimedOut, pollingFailed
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
