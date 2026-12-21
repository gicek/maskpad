import Foundation

struct AutoEngageState {
    private(set) var generation = 0
    private(set) var failed = false
    private(set) var lastActivity: Date?
    private var wasLocked = false

    mutating func invalidate() { generation += 1 }

    mutating func activity(at now: Date) {
        invalidate()
        lastActivity = now
    }

    mutating func observeLock(_ locked: Bool, at now: Date) {
        if locked != wasLocked {
            if locked { invalidate() } else { activity(at: now) }
            wasLocked = locked
        }
    }

    mutating func recordFailure(_ value: Bool) {
        failed = value
        if value { invalidate() }
    }

    /// Effective idle time: the smaller of HID idle time and time since the latest activity.
    static func effectiveIdleSeconds(hidIdle: TimeInterval, now: Date, activity: [Date?]) -> TimeInterval {
        activity.compactMap { $0 }.reduce(hidIdle) { min($0, now.timeIntervalSince($1)) }
    }

    func eligible(token: Int, threshold: TimeInterval, idle: TimeInterval, now: Date) -> Bool {
        token == generation && !wasLocked && threshold > 0 &&
            Self.effectiveIdleSeconds(hidIdle: idle, now: now, activity: [lastActivity]) >= threshold
    }

    func shouldHold(armed: Bool, permitted: Bool, locked: Bool) -> Bool {
        armed && permitted && !locked && !failed
    }
}
