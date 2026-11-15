import Foundation

/// An actor-confined LRU with hard entry and estimated-cost limits.
/// Cost describes retained payload, not the framework's internal allocations.
nonisolated struct BoundedCache<Key: Hashable, Value> {
    private struct Entry {
        let value: Value
        let cost: Int
        var previous: Key?
        var next: Key?
    }
    let countLimit: Int
    let costLimit: Int
    // Links are keys rather than reference nodes, preserving value semantics
    // when a snapshot copies the cache. Hits and evictions do no full scan.
    private var entries: [Key: Entry] = [:]
    private var oldest: Key?
    private var newest: Key?
    private(set) var totalCost = 0
    var count: Int { entries.count }

    init(countLimit: Int, costLimit: Int = .max) {
        self.countLimit = max(0, countLimit)
        self.costLimit = max(0, costLimit)
    }

    mutating func value(forKey key: Key) -> Value? {
        guard let entry = entries[key] else { return nil }
        if newest != key {
            unlink(entry)
            entries[key]?.previous = newest
            entries[key]?.next = nil
            if let newest { entries[newest]?.next = key }
            else { oldest = key }
            newest = key
        }
        return entry.value
    }

    mutating func insert(_ value: Value, forKey key: Key, cost: Int = 1) {
        removeValue(forKey: key)
        let cost = max(1, cost)
        guard countLimit > 0, cost <= costLimit else { return }
        while entries.count >= countLimit || totalCost > costLimit - cost {
            guard let oldest else { break }
            removeValue(forKey: oldest)
        }
        entries[key] = Entry(value: value, cost: cost, previous: newest, next: nil)
        if let newest { entries[newest]?.next = key }
        else { oldest = key }
        newest = key
        totalCost += cost
    }

    private mutating func unlink(_ entry: Entry) {
        if let previous = entry.previous { entries[previous]?.next = entry.next }
        else { oldest = entry.next }
        if let next = entry.next { entries[next]?.previous = entry.previous }
        else { newest = entry.previous }
    }

    mutating func removeValue(forKey key: Key) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        unlink(entry)
        totalCost -= entry.cost
    }

    mutating func remove(where predicate: (Key) -> Bool) {
        for key in Array(entries.keys) where predicate(key) { removeValue(forKey: key) }
    }

    mutating func removeAll() {
        entries.removeAll()
        oldest = nil
        newest = nil
        totalCost = 0
    }
}
