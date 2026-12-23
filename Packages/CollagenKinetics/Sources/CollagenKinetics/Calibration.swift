import Foundation

/// How tender the finished meat was. Only this calibrates the target.
public enum Doneness: String, Codable, CaseIterable, Sendable {
    case tough, perfect, overdone
}

/// How juicy the finished meat was. Kept apart from `Doneness`, because meat can
/// be tender and dry: water loss follows how hot it got more than how much
/// collagen converted.
public enum Juiciness: String, Codable, CaseIterable, Sendable {
    case dry, juicy
}

/// A saved cook. Samples are kept so the cook can be re-scored under new parameters.
public struct CookRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var name: String
    public var samples: [ProbeSample]
    public var doneness: Doneness?
    /// nil when not rated, and for cooks saved before it was kept.
    public var juiciness: Juiciness?
    public var notes: String
    /// `CutProfile.id`. Ratings only calibrate the target of their own cut.
    public var cutID: String
    /// The clock time of sample time 0, when the probe left its charger. nil for
    /// cooks saved before it was kept.
    public var startDate: Date?

    public init(id: UUID = UUID(), date: Date, name: String, cutID: String = CutProfile.brisket.id, samples: [ProbeSample], doneness: Doneness? = nil, juiciness: Juiciness? = nil, notes: String = "", startDate: Date? = nil) {
        self.id = id
        self.startDate = startDate
        self.date = date
        self.name = name
        self.samples = samples
        self.doneness = doneness
        self.juiciness = juiciness
        self.notes = notes
        self.cutID = cutID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        name = try c.decode(String.self, forKey: .name)
        samples = try c.decode([ProbeSample].self, forKey: .samples)
        doneness = try c.decodeIfPresent(Doneness.self, forKey: .doneness)
        juiciness = try c.decodeIfPresent(Juiciness.self, forKey: .juiciness)
        notes = try c.decode(String.self, forKey: .notes)
        // Cooks saved before there were cuts were all briskets.
        cutID = try c.decodeIfPresent(String.self, forKey: .cutID) ?? CutProfile.brisket.id
        startDate = try c.decodeIfPresent(Date.self, forKey: .startDate)
    }

    /// Final equivalent time at the limiting sensor, hours at the reference temperature.
    public func equivalentHours(parameters: KineticParameters) -> Double? {
        var integrator = CollagenIntegrator(parameters: parameters)
        integrator.add(contentsOf: samples)
        return integrator.summary(target: 1)?.equivalentHoursAtReference
    }

    /// From the first reading to the last, in seconds. nil without readings.
    public var recordedTime: TimeInterval? {
        guard let first = samples.first, let last = samples.last else { return nil }
        return last.time - first.time
    }

    /// The hottest that the coldest sensor in the meat got, °C.
    public var highestCoreTemperature: Double? {
        samples.compactMap(\.coreTemperature).max()
    }

    public func conversion(parameters: KineticParameters) -> Double? {
        equivalentHours(parameters: parameters).map { parameters.conversion(equivalentSeconds: $0 * 3600) }
    }
}

public enum Calibration {
    /// Suggests a target conversion for one cut from its rated cooks, under the given parameters.
    ///
    /// - Cooks rated perfect: the median of their final conversions.
    /// - Otherwise, when there are both tough and overdone cooks: halfway between
    ///   the most-converted tough cook and the least-converted overdone cook.
    ///
    /// Only the target needs calibrating for a given Ea: with first-order kinetics,
    /// the reference rate and the target trade off exactly, so the equivalent time in
    /// equivalent hours is the real quantity being calibrated.
    public static func suggestedTarget(for cutID: String, records: [CookRecord], parameters: KineticParameters) -> Double? {
        func doses(_ d: Doneness) -> [Double] {
            records.filter { $0.cutID == cutID && $0.doneness == d }.compactMap { $0.equivalentHours(parameters: parameters) }.sorted()
        }
        let perfect = doses(.perfect)
        let hours: Double
        if !perfect.isEmpty {
            let mid = perfect.count / 2
            hours = perfect.count % 2 == 1 ? perfect[mid] : 0.5 * (perfect[mid - 1] + perfect[mid])
        } else if let tough = doses(.tough).last, let over = doses(.overdone).first {
            hours = 0.5 * (tough + over)
        } else {
            return nil
        }
        return parameters.conversion(equivalentSeconds: hours * 3600)
    }
}
