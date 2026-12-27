import Foundation

/// Advisory only. A renderer can host several tabs, so a busy process is never a reason to close one.
public struct ViaLoadWatch: Sendable {
    private var streak: [Int32: Int] = [:]
    private var previous: TimeInterval?
    public init() {}

    /// Six consecutive five-second samples. Don't count a recording pause or a disappeared PID.
    public mutating func sample(_ usage: [PerfProcessUsage], at now: TimeInterval) -> Set<Int32> {
        let contiguous = previous.map { (3...8).contains(now - $0) } ?? false
        previous = now
        var next: [Int32: Int] = [:]
        for item in usage where item.kind == .renderer && item.cpuPct >= 20 {
            next[item.pid] = contiguous ? min(6, (streak[item.pid] ?? 0) + 1) : 1
        }
        streak = next
        return Set(next.compactMap { $0.value == 6 ? $0.key : nil })
    }
}
