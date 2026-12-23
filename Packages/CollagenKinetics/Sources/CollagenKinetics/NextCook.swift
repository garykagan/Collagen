import Foundation

/// A target for a cut, from its rated cooks.
public struct TargetSuggestion: Equatable, Sendable {
    public var target: Double
    /// Only tough or only overdone cooks so far: a small step the right way, not
    /// a measurement.
    public var isFirstGuess: Bool

    /// Whether the cut already has this target, in the whole percents people see.
    public func matches(_ current: Double) -> Bool { abs(target - current) < 0.005 }
}

extension Calibration {
    /// How far a first guess goes, as a ratio of equivalent times. From 45 %
    /// converted it goes to 51 %, or down to 39 %.
    static let firstStep = 1.2
    private static let firstGuessLimits = 0.05...0.95

    /// `suggestedTarget`, or a first guess while there are only tough or only
    /// overdone cooks. The guess never undoes the cut's target: a cook that was
    /// tough because it stopped before the target says nothing against it.
    public static func suggestion(for cut: CutProfile, records: [CookRecord], parameters: KineticParameters) -> TargetSuggestion? {
        if let target = suggestedTarget(for: cut.id, records: records, parameters: parameters) {
            return TargetSuggestion(target: target, isFirstGuess: false)
        }
        func hours(_ d: Doneness) -> [Double] {
            records.filter { $0.cutID == cut.id && $0.doneness == d }.compactMap { $0.equivalentHours(parameters: parameters) }
        }
        func conversion(_ hours: Double) -> Double {
            let x = parameters.conversion(equivalentSeconds: hours * 3600)
            return min(max(x, firstGuessLimits.lowerBound), firstGuessLimits.upperBound)
        }
        if let tough = hours(.tough).max() {
            return TargetSuggestion(target: max(cut.target, conversion(tough * firstStep)), isFirstGuess: true)
        }
        if let overdone = hours(.overdone).min() {
            return TargetSuggestion(target: min(cut.target, conversion(overdone / firstStep)), isFirstGuess: true)
        }
        return nil
    }
}

/// What to try next time, from how one cook turned out.
public struct NextCook: Equatable, Sendable {
    public enum Moisture: Equatable, Sendable {
        /// Keep the core at or below `core` °C. The hot part of the cook then
        /// takes `timeFactor` times as long to convert as much.
        case cookCooler(core: Double, timeFactor: Double)
        /// Too much conversion dries meat too, so change only the target first.
        case changeTargetFirst
        /// The meat didn't get hot, so cooking cooler is unlikely to help.
        case notFromHeat
    }

    /// nil if the tenderness isn't rated.
    public var target: TargetSuggestion?
    /// nil unless it was dry.
    public var moisture: Moisture?

    /// °C to go down by after a dry cook. Small, so the cook doesn't get much longer.
    static let coolerStep = 5.0
    /// °C. Below this, the highest core temperature is already low for a tough cut.
    static let hotCore = 85.0

    /// nil if the cook isn't rated.
    public init?(after record: CookRecord, cut: CutProfile, records: [CookRecord], parameters: KineticParameters) {
        guard record.doneness != nil || record.juiciness != nil else { return nil }
        if record.doneness != nil {
            target = Calibration.suggestion(for: cut, records: records, parameters: parameters)
        }
        guard record.juiciness == .dry else { return }
        if record.doneness == .overdone {
            moisture = .changeTargetFirst
        } else if let highest = record.highestCoreTemperature, highest >= Self.hotCore {
            let core = highest - Self.coolerStep
            moisture = .cookCooler(core: core, timeFactor: parameters.relativeRate(atCelsius: highest) / parameters.relativeRate(atCelsius: core))
        } else {
            moisture = .notFromHeat
        }
    }
}
