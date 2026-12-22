import Foundation

public enum CookAlert: Equatable, Sendable {
    case soon(secondsToTarget: TimeInterval)
    case done(conversion: Double)
}

/// Decides when to alert. Each alert goes out once per cook.
public struct CookAlerts: Codable, Equatable, Sendable {
    private var sentSoon = false
    private var sentDone = false

    public static let soonThreshold: TimeInterval = 30 * 60

    public init() {}

    /// Only pass a summary of the whole cook, not one with hours still downloading.
    public mutating func check(_ s: CollagenSummary) -> CookAlert? {
        if s.reachedTarget {
            guard !sentDone else { return nil }
            sentDone = true
            sentSoon = true
            return .done(conversion: s.conversion)
        }
        guard !sentSoon, let eta = s.secondsToTarget, eta < Self.soonThreshold else { return nil }
        sentSoon = true
        return .soon(secondsToTarget: eta)
    }

    /// The person just changed a setting and can see the result, so don't alert
    /// for it. A target that moved out of reach again can alert later.
    public mutating func settle(_ s: CollagenSummary) {
        sentDone = s.reachedTarget
        sentSoon = sentDone || (s.secondsToTarget.map { $0 < Self.soonThreshold } ?? false)
    }
}

/// What the app remembers about a probe's cook, so it carries on after a restart.
public struct ActiveCook: Codable, Equatable, Sendable {
    /// The probe's session. Docking the probe starts a new one, and a new cook.
    public var sessionID: UInt32
    /// The saved cook it's kept in.
    public var recordID: UUID
    /// Where on the probe's log the cook starts and ends, in seconds.
    public var start: TimeInterval
    public var end: TimeInterval?
    public var alerts = CookAlerts()
    /// The person swiped the Live Activity away or turned it off for this cook.
    public var hidesLiveActivity = false
    /// It was saved at least once, so if the saved cook is gone, the person deleted it.
    public var wasSaved = false
    /// When the app last followed it.
    public var lastSeen: Date

    public init(sessionID: UInt32, start: TimeInterval = 0, now: Date = .now) {
        self.sessionID = sessionID
        self.recordID = UUID()
        self.start = start
        self.lastSeen = now
    }

    public var hasEnded: Bool { end != nil }

    /// Whether to follow it again when the app opens, without the person opening
    /// its screen. Not after a day: by then it's another cook, or none.
    public func shouldResume(now: Date = .now) -> Bool {
        !hasEnded && now.timeIntervalSince(lastSeen) < 24 * 3600
    }
}
