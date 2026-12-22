import Foundation

/// Tells when the probe was taken out of the meat, say to wrap it, and when
/// it's back and reads the meat again.
///
/// Meat holds a lot of heat, so its inside can't cool by many degrees in a
/// minute; a bare probe does. T1–T4 are always in the meat when the probe is, so
/// all four have to drop. A single sensor can: the surface cools fast.
///
/// A probe moved into hotter surroundings doesn't show, such as one that is left
/// lying in the smoker.
struct ProbeRemoval: Sendable {
    /// The last reading in the meat. nil while the probe is in it.
    private(set) var lastInMeat: ProbeSample?
    /// The last minute or so of readings.
    private var recent: [ProbeSample] = []

    enum Change: Equatable {
        /// Out since `ProbeSample`, the last reading in the meat.
        case removed(ProbeSample)
        /// Reading the meat again; it was out since `ProbeSample`.
        case returned(ProbeSample)
        /// Out for so long that nobody knows what the meat did, or it's other meat.
        case gaveUp
    }

    /// Sensors that are in the meat whenever the probe is.
    private static let deepSensors = 0..<4
    /// °C at every deep sensor, within `span`.
    static let drop = 10.0
    static let span: TimeInterval = 60
    /// Readings further apart than this don't show how fast something changed.
    static let longestSpan: TimeInterval = 120
    /// °C within `span`. A probe that is warming up in the meat changes faster.
    private static let stable = 1.0
    /// °C. Meat doesn't lose this much while someone wraps it, so stable readings
    /// further below the last ones are of the room.
    private static let largestLoss = 25.0
    /// °C. In the room, the handle reads the same as the other sensors. This far
    /// apart, the probe is in something: other meat, or the same after the fridge.
    private static let handleDifference = 10.0
    /// °C. Below this nothing converts, and a probe from the kitchen that goes
    /// into cold meat isn't a removal.
    private static let warm = 40.0
    static let patience: TimeInterval = 30 * 60

    /// Readings must arrive in time order.
    mutating func update(_ sample: ProbeSample) -> Change? {
        recent.removeAll { $0.time < sample.time - Self.longestSpan }
        // One reading from before the span, so there is always something to compare with.
        while recent.count > 1, recent[1].time <= sample.time - Self.span { recent.removeFirst() }
        defer { recent.append(sample) }

        guard let before = lastInMeat else {
            guard let warmest = recent.max(by: { Self.mean($0) < Self.mean($1) }), Self.mean(warmest) >= Self.warm,
                  Self.changes(from: warmest, to: sample).allSatisfy({ $0 <= -Self.drop }) else { return nil }
            lastInMeat = warmest
            return .removed(warmest)
        }
        let isStable = recent.first.map { first in
            sample.time - first.time >= Self.span * 0.75
                && Self.changes(from: first, to: sample).allSatisfy { abs($0) < Self.stable }
        } ?? false
        let change: Change
        if sample.time - before.time > Self.patience {
            change = .gaveUp
        } else if isStable, Self.mean(before) - Self.mean(sample) < Self.largestLoss {
            change = .returned(before)
        } else if isStable, let handle = sample.temperatures.last, abs(handle - Self.mean(sample)) > Self.handleDifference {
            change = .gaveUp
        } else {
            return nil
        }
        lastInMeat = nil
        recent = [] // Next time, don't compare with readings from outside the meat.
        return change
    }

    private static func deep(_ s: ProbeSample) -> ArraySlice<Double> { s.temperatures.prefix(deepSensors.count) }

    private static func mean(_ s: ProbeSample) -> Double {
        deep(s).reduce(0, +) / Double(max(deep(s).count, 1))
    }

    private static func changes(from a: ProbeSample, to b: ProbeSample) -> [Double] {
        zip(deep(a), deep(b)).map { $1 - $0 }
    }
}
