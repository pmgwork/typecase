import Foundation

/// An actor-confined LRU with hard entry and estimated-cost limits.
/// Cost describes retained payload, not the framework's internal allocations.
nonisolated struct BoundedCache<Key: Hashable, Value> {
    private struct Entry {
        let value: Value
        let cost: Int
        var access: UInt64
    }
    let countLimit: Int
    let costLimit: Int
    private var entries: [Key: Entry] = [:]
    private var clock: UInt64 = 0
    private(set) var totalCost = 0
    var count: Int { entries.count }

    init(countLimit: Int, costLimit: Int = .max) {
        self.countLimit = max(0, countLimit)
        self.costLimit = max(0, costLimit)
    }

    mutating func value(forKey key: Key) -> Value? {
        guard var entry = entries[key] else { return nil }
        clock &+= 1
        entry.access = clock
        entries[key] = entry
        return entry.value
    }

    mutating func insert(_ value: Value, forKey key: Key, cost: Int = 1) {
        removeValue(forKey: key)
        let cost = max(1, cost)
        guard countLimit > 0, cost <= costLimit else { return }
        while entries.count >= countLimit || totalCost > costLimit - cost {
            guard let oldest = entries.min(by: { $0.value.access < $1.value.access })?.key else { break }
            removeValue(forKey: oldest)
        }
        clock &+= 1
        entries[key] = Entry(value: value, cost: cost, access: clock)
        totalCost += cost
    }

    mutating func removeValue(forKey key: Key) {
        if let entry = entries.removeValue(forKey: key) { totalCost -= entry.cost }
    }

    mutating func remove(where predicate: (Key) -> Bool) {
        for key in Array(entries.keys) where predicate(key) { removeValue(forKey: key) }
    }

    mutating func removeAll() {
        entries.removeAll()
        totalCost = 0
    }
}
