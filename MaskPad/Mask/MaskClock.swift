import Foundation

/// Use one continuous timeline for elapsed-time calculations, including sleep.
/// Date is a coordinate for existing state machines, never a timestamp for display.
enum MaskClock {
    private static let origin = (Date(), ContinuousClock.now)

    static func now() -> Date {
        let (base, start) = origin
        return date(base: base, elapsed: start.duration(to: .now))
    }

    static func date(base: Date, elapsed: Duration) -> Date {
        let parts = elapsed.components
        return base.addingTimeInterval(Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
    }
}
