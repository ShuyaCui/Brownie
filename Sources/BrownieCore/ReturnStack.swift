import Foundation

/// LIFO, deduplicated breadcrumb stack tracking conversations the user left mid-read.
/// Backed by session IDs and capped to prevent unbounded growth across long workdays.
public struct ReturnBreadcrumbStack: Codable, Sendable, Equatable {
    public static let defaultMaxDepth = 10

    public private(set) var items: [String]
    public let maxDepth: Int

    public init(items: [String] = [], maxDepth: Int = defaultMaxDepth) {
        self.maxDepth = max(1, maxDepth)
        var deduped: [String] = []
        for id in items where !id.isEmpty {
            deduped.removeAll { $0 == id }
            deduped.append(id)
        }
        if deduped.count > self.maxDepth {
            deduped = Array(deduped.suffix(self.maxDepth))
        }
        self.items = deduped
    }

    public var top: String? {
        items.last
    }

    public var isEmpty: Bool {
        items.isEmpty
    }

    public var count: Int {
        items.count
    }

    public mutating func push(_ sessionId: String) {
        let trimmed = sessionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items.removeAll { $0 == trimmed }
        items.append(trimmed)
        if items.count > maxDepth {
            items.removeFirst(items.count - maxDepth)
        }
    }

    @discardableResult
    public mutating func pop() -> String? {
        guard !items.isEmpty else { return nil }
        return items.removeLast()
    }

    public mutating func remove(_ sessionId: String) {
        items.removeAll { $0 == sessionId }
    }

    /// Records a jump from `previousFocusId` to `targetId`.
    /// If `previousFocusId` is distinct and still active, it is pushed onto the stack.
    /// `targetId` is removed from the stack since the user is now viewing it.
    public mutating func recordInterruption(
        previousFocusId: String?,
        jumpingTo targetId: String,
        activeSessionIds: Set<String>
    ) {
        items.removeAll { $0 == targetId }
        if let prev = previousFocusId,
           prev != targetId,
           activeSessionIds.contains(prev) {
            push(prev)
        }
        prune(keeping: activeSessionIds)
    }

    public mutating func prune(keeping activeSessionIds: Set<String>) {
        items.removeAll { !activeSessionIds.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case items
        case maxDepth
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedItems = try container.decodeIfPresent([String].self, forKey: .items) ?? []
        let decodedDepth = try container.decodeIfPresent(Int.self, forKey: .maxDepth) ?? Self.defaultMaxDepth
        self.init(items: decodedItems, maxDepth: decodedDepth)
    }
}
