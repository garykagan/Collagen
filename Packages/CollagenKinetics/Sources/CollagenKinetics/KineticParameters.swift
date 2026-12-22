import Foundation

/// First-order Arrhenius kinetics for collagen solubilisation, written in
/// reference-temperature form:
///
///     k(T) = k_ref · exp[ −(Ea / R) · (1/T − 1/T_ref) ]
///
/// so the number you tune (`referenceRatePerHour`) is the rate at a temperature
/// you can reason about, instead of a raw pre-exponential factor.
public struct KineticParameters: Codable, Equatable, Sendable {
    /// Apparent activation energy, J/mol.
    public var activationEnergy: Double
    /// Rate constant at `referenceTemperature`, per hour.
    public var referenceRatePerHour: Double
    /// Reference temperature, °C.
    public var referenceTemperature: Double

    public static let gasConstant = 8.314_462_618 // J/(mol·K)

    /// Starting guesses, not measurements of brisket. Calibrate them.
    ///
    /// - `referenceRatePerHour` ≈ ln(5)/9.5 h: a first-order fit to the one
    ///   endpoint reported by Fareh (2018, Massey University), ~80 % of collagen
    ///   dissolved in beef semitendinosus after 9.5 h at 90 °C. Brisket collagen
    ///   is more cross-linked, so the true value is probably lower.
    /// - `activationEnergy` = 75 kJ/mol: the "rate doubles every ~10 °C" rule of
    ///   thumb near 85 °C. Published values for collagen *denaturation*
    ///   (shrinkage) are far higher (hundreds of kJ/mol) and do not describe the
    ///   slow dissolving step that makes brisket tender.
    public static let `default` = KineticParameters(
        activationEnergy: 75_000,
        referenceRatePerHour: log(5.0) / 9.5,
        referenceTemperature: 90
    )

    public init(activationEnergy: Double, referenceRatePerHour: Double, referenceTemperature: Double) {
        self.activationEnergy = activationEnergy
        self.referenceRatePerHour = referenceRatePerHour
        self.referenceTemperature = referenceTemperature
    }

    /// What the settings accept. Wide enough for any published value of the slow
    /// dissolving step, narrow enough to catch a slip such as 875 for 87.5.
    public static let activationEnergyLimits = 20_000.0...300_000.0
    public static let referenceRateLimits = 0.01...2.0

    public var isWithinLimits: Bool {
        Self.activationEnergyLimits.contains(activationEnergy) && Self.referenceRateLimits.contains(referenceRatePerHour)
    }

    public var referenceRatePerSecond: Double { referenceRatePerHour / 3600 }

    /// k(T) / k(T_ref). Dimensionless; does not depend on `referenceRatePerHour`.
    public func relativeRate(atCelsius celsius: Double) -> Double {
        guard celsius.isFinite, celsius > -273 else { return 0 }
        let t = celsius + 273.15
        let tRef = referenceTemperature + 273.15
        return exp(-(activationEnergy / Self.gasConstant) * (1 / t - 1 / tRef))
    }

    /// First-order rate constant, per second.
    public func rate(atCelsius celsius: Double) -> Double {
        referenceRatePerSecond * relativeRate(atCelsius: celsius)
    }

    /// Fraction converted after `equivalentSeconds` at the reference temperature.
    public func conversion(equivalentSeconds: Double) -> Double {
        1 - exp(-referenceRatePerSecond * equivalentSeconds)
    }

    /// Inverse of `conversion(equivalentSeconds:)`.
    public func equivalentSeconds(forConversion x: Double) -> Double {
        let clamped = min(max(x, 0), 0.999_999)
        return -log(1 - clamped) / referenceRatePerSecond
    }
}
