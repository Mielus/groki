import Foundation

/// A message that could not reach the webhook. It is resent later with the same
/// replyId, so a routine that already received it can ignore the duplicate.
struct PendingRequest: Codable, Sendable, Identifiable, Equatable {
    let replyID: UUID
    let text: String
    let conversationID: UUID
    let messageID: UUID
    let createdAt: Date
    var attempts: Int
    var nextAttemptAt: Date

    var id: UUID { replyID }
}

struct OfflineQueue: Codable, Sendable, Equatable {
    static let maximumItems = 20
    static let maximumAge: TimeInterval = 24 * 60 * 60

    private(set) var items: [PendingRequest] = []

    init() {}

    var isEmpty: Bool { items.isEmpty }
    var count: Int { items.count }

    /// 10 s, 20 s, 40 s… capped at five minutes.
    static func backoff(afterAttempts attempts: Int) -> TimeInterval {
        let exponent = min(max(attempts - 1, 0), 10)
        return min(10 * pow(2, Double(exponent)), 300)
    }

    /// Returns the request dropped to make room, if the queue was full.
    @discardableResult
    mutating func enqueue(_ request: PendingRequest) -> PendingRequest? {
        guard !items.contains(where: { $0.replyID == request.replyID }) else { return nil }
        items.append(request)
        guard items.count > Self.maximumItems else { return nil }
        return items.removeFirst()
    }

    /// Oldest first, so the assistant receives messages in the order they were spoken.
    func nextDue(at date: Date = Date()) -> PendingRequest? {
        guard let first = items.first, first.nextAttemptAt <= date else { return nil }
        return first
    }

    mutating func markFailedAttempt(_ replyID: UUID, at date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.replyID == replyID }) else { return }
        items[index].attempts += 1
        items[index].nextAttemptAt = date.addingTimeInterval(Self.backoff(afterAttempts: items[index].attempts))
    }

    /// Called when there is evidence that the network is back.
    mutating func retryAllNow(at date: Date = Date()) {
        for index in items.indices { items[index].nextAttemptAt = date }
    }

    mutating func remove(_ replyID: UUID) {
        items.removeAll { $0.replyID == replyID }
    }

    mutating func removeExpired(at date: Date = Date()) -> [PendingRequest] {
        let expired = items.filter { date.timeIntervalSince($0.createdAt) > Self.maximumAge }
        items.removeAll { date.timeIntervalSince($0.createdAt) > Self.maximumAge }
        return expired
    }
}
