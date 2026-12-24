import Foundation

// The app's rules that depend on the clock. Each takes the time as `now`, so
// tests can step through a whole cook without waiting.

/// When to save a running cook.
public struct AutosaveSchedule: Equatable, Sendable {
    public static let interval: TimeInterval = 5 * 60

    private var lastSave: Date?

    /// The first save is due right away.
    public init() {}

    public func isDue(now: Date = .now) -> Bool {
        guard let lastSave else { return true }
        return now.timeIntervalSince(lastSave) >= Self.interval
    }

    public mutating func saved(now: Date = .now) {
        lastSave = now
    }
}

/// Works out the clock time of sample time 0. The probe only counts samples, so
/// this goes by when they arrive: the newest sample is about now. Arrival can
/// only be late, so the earliest result is the best one.
public struct StartDateEstimate: Equatable, Sendable {
    /// nil until there are readings.
    public private(set) var date: Date?

    public init() {}

    public mutating func update(newestTime: TimeInterval, now: Date = .now) {
        let start = now.addingTimeInterval(-newestTime)
        date = date.map { min($0, start) } ?? start
    }
}

/// Decides when the Live Activity needs an update: when something the person
/// would notice changed, and otherwise often enough that it doesn't go stale.
public struct LiveActivityUpdates: Equatable, Sendable {
    /// What an update is judged by.
    public struct Content: Equatable, Sendable {
        public var conversion: Double
        public var target: Double
        public var doneBy: Date?
        public var cutName: String?
        public var probeName: String?
        public var fahrenheit: Bool
        /// Core, surface and ambient, °C.
        public var temperatures: [Double?]

        public init(conversion: Double, target: Double, doneBy: Date?, cutName: String?, probeName: String? = nil,
                    fahrenheit: Bool, temperatures: [Double?] = []) {
            self.conversion = conversion
            self.target = target
            self.doneBy = doneBy
            self.cutName = cutName
            self.probeName = probeName
            self.fahrenheit = fahrenheit
            self.temperatures = temperatures
        }

        /// In whole °F, for both units: that's what the activity shows in °F, and
        /// about half a degree in °C, where it shows tenths.
        var wholeDegrees: [Double?] { temperatures.map { $0.map { ($0 * 9 / 5 + 32).rounded() } } }

        var reached: Bool { TargetRule.isReached(conversion, target: target) }
    }

    /// Without an update for this long, the activity shows "Out of range".
    public static let staleAfter: TimeInterval = 10 * 60
    public static let heartbeat: TimeInterval = 5 * 60
    /// A temperature alone isn't worth more updates than this: ambient never sits still.
    public static let temperatureInterval: TimeInterval = 30

    private var last: Content?
    private var lastSentAt = Date.distantPast

    /// The first update is due right away.
    public init() {}

    public func shouldSend(_ new: Content, now: Date = .now) -> Bool {
        guard let last else { return true }
        if last.reached != new.reached || last.fahrenheit != new.fahrenheit || last.cutName != new.cutName
            || last.probeName != new.probeName || abs(last.target - new.target) > 0.0001 { return true }
        if Int(last.conversion * 100) != Int(new.conversion * 100) { return true }
        switch (last.doneBy, new.doneBy) {
        // A far-off forecast wanders by minutes; only send moves that matter.
        case let (a?, b?) where abs(a.timeIntervalSince(b)) > max(120, b.timeIntervalSince(now) * 0.05): return true
        case (nil, .some), (.some, nil): return true
        default: break
        }
        if last.wholeDegrees != new.wholeDegrees,
           now.timeIntervalSince(lastSentAt) >= Self.temperatureInterval { return true }
        // Keep pushing the stale date forward so "Out of range" only shows when data stops.
        return now.timeIntervalSince(lastSentAt) > Self.heartbeat
    }

    public mutating func sent(_ content: Content, now: Date = .now) {
        last = content
        lastSentAt = now
    }
}
