import Foundation

/// Several cooks at once, for the line above them on the first screen: when the
/// last one reaches its target.
public struct CookOverview: Equatable, Sendable {
    public struct Cook: Equatable, Sendable {
        public var name: String
        public var reachedTarget: Bool
        /// nil without an estimate.
        public var secondsToTarget: TimeInterval?

        public init(name: String, reachedTarget: Bool, secondsToTarget: TimeInterval?) {
            self.name = name
            self.reachedTarget = reachedTarget
            self.secondsToTarget = secondsToTarget
        }
    }

    public enum Status: Equatable, Sendable {
        case allReached
        /// Every cook that isn't done has an estimate, and this one is the last.
        case lastDone(name: String, seconds: TimeInterval)
        /// These have no estimate, so there is none for all of them.
        case noEstimate(names: [String])
    }

    public let status: Status
    public let reached: Int
    public let total: Int

    /// nil for fewer than two cooks: one says it all itself.
    public init?(_ cooks: [Cook]) {
        guard cooks.count > 1 else { return nil }
        let running = cooks.filter { !$0.reachedTarget }
        total = cooks.count
        reached = cooks.count - running.count
        let unknown = running.filter { $0.secondsToTarget == nil }.map(\.name)
        if !unknown.isEmpty {
            status = .noEstimate(names: unknown)
        } else if let last = running.max(by: { $0.secondsToTarget ?? 0 < $1.secondsToTarget ?? 0 }) {
            status = .lastDone(name: last.name, seconds: last.secondsToTarget ?? 0)
        } else {
            status = .allReached
        }
    }
}
