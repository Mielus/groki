import Foundation

struct ChatMessage: Identifiable, Codable, Sendable, Equatable {
    enum Speaker: String, Codable, Sendable {
        case user, groki
    }

    enum Delivery: String, Codable, Sendable {
        case sending, sent, queued, failed
    }

    let id: UUID
    let speaker: Speaker
    var text: String
    var mood: AssistantMood?
    let date: Date
    // Optional so the v1 history file (id, speaker, text, mood, date) still decodes.
    var delivery: Delivery?
    var steps: [String]?
    var replyId: String?

    init(id: UUID = UUID(), speaker: Speaker, text: String, mood: AssistantMood? = nil, date: Date = Date(),
         delivery: Delivery? = nil, steps: [String]? = nil, replyId: String? = nil) {
        self.id = id
        self.speaker = speaker
        self.text = text
        self.mood = mood
        self.date = date
        self.delivery = delivery
        self.steps = steps
        self.replyId = replyId
    }
}

struct Conversation: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    var messages: [ChatMessage]

    var title: String {
        guard let first = messages.first(where: { $0.speaker == .user })?.text else { return "Conversación nueva" }
        return first.count > 40 ? String(first.prefix(39)) + "…" : first
    }

    var preview: String { messages.last?.text ?? "Sin mensajes todavía" }
}

/// Every conversation kept on the watch, newest activity first.
struct ConversationHistory: Codable, Sendable, Equatable {
    static let maximumConversations = 30
    static let maximumMessages = 80
    /// After this much silence the next message opens a new conversation.
    static let idleGap: TimeInterval = 4 * 60 * 60

    private(set) var conversations: [Conversation] = []
    private(set) var currentID: UUID?

    init() {}

    /// v1 stored a flat array of up to ten messages; it becomes the first conversation.
    init(legacyMessages: [ChatMessage]) {
        guard let first = legacyMessages.first, let last = legacyMessages.last else { return }
        let conversation = Conversation(id: UUID(), createdAt: first.date, updatedAt: last.date,
                                        messages: legacyMessages)
        conversations = [conversation]
        currentID = conversation.id
    }

    var current: Conversation? { conversations.first { $0.id == currentID } }

    func conversation(_ id: UUID) -> Conversation? { conversations.first { $0.id == id } }

    @discardableResult
    mutating func startNew(at date: Date = Date()) -> UUID {
        if let current, current.messages.isEmpty { return current.id }
        let conversation = Conversation(id: UUID(), createdAt: date, updatedAt: date, messages: [])
        conversations.insert(conversation, at: 0)
        currentID = conversation.id
        trim()
        return conversation.id
    }

    mutating func resume(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        currentID = id
    }

    /// The conversation a new user message belongs to: the current one, unless it has been idle too long.
    mutating func conversationForNewMessage(at date: Date = Date()) -> UUID {
        if let current, date.timeIntervalSince(current.updatedAt) < Self.idleGap || current.messages.isEmpty {
            return current.id
        }
        return startNew(at: date)
    }

    mutating func append(_ message: ChatMessage, to conversationID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        var conversation = conversations.remove(at: index)
        conversation.messages.append(message)
        conversation.messages = Array(conversation.messages.suffix(Self.maximumMessages))
        conversation.updatedAt = max(conversation.updatedAt, message.date)
        conversations.insert(conversation, at: 0)
    }

    mutating func updateMessage(_ messageID: UUID, in conversationID: UUID, _ change: (inout ChatMessage) -> Void) {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
              let messageIndex = conversations[index].messages.firstIndex(where: { $0.id == messageID })
        else { return }
        change(&conversations[index].messages[messageIndex])
    }

    mutating func delete(_ id: UUID) {
        conversations.removeAll { $0.id == id }
        if currentID == id { currentID = conversations.first?.id }
    }

    private mutating func trim() {
        guard conversations.count > Self.maximumConversations else { return }
        conversations = Array(conversations.prefix(Self.maximumConversations))
        if let currentID, !conversations.contains(where: { $0.id == currentID }) {
            self.currentID = conversations.first?.id
        }
    }
}
