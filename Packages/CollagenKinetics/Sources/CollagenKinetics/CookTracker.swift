import Foundation

/// Turns a probe's log into one cook: the samples, the integral and the graph points.
///
/// The log is passed in whole each time. Usually it only grew at the end, and
/// the new points are appended. While older points download, they arrive in
/// front of the newest one, and then everything is worked out again.
///
/// A cook is a window on the log. It starts at the first reading, or later if
/// the person started a new cook without docking the probe, and stops when they
/// end it.
public struct CookTracker: Sendable {
    public private(set) var parameters: KineticParameters
    public private(set) var start: TimeInterval
    /// nil while the cook is running.
    public private(set) var end: TimeInterval?

    /// The cook's samples.
    public private(set) var samples: [ProbeSample] = []
    /// One point a minute.
    public private(set) var graphPoints: [GraphPoint] = []
    public private(set) var integrator: CollagenIntegrator

    /// Every sample in the log, also those outside the cook.
    private var log: [ProbeSample] = []
    private var lastSequence: UInt32?

    /// Between graph points, and between the samples of a saved cook.
    public static let spacing: TimeInterval = 60

    public init(parameters: KineticParameters, start: TimeInterval = 0, end: TimeInterval? = nil) {
        self.parameters = parameters
        self.start = start
        self.end = end
        integrator = CollagenIntegrator(parameters: parameters)
    }

    /// The probe's newest sample time, also after the cook ended.
    public var newestTime: TimeInterval? { log.last?.time }

    /// Reads the log, sorted by sequence number. Returns whether it changed.
    @discardableResult
    public mutating func update<Point>(points: [Point], sequence: (Point) -> UInt32, sample: (Point) -> ProbeSample) -> Bool {
        let newest = points.last.map(sequence)
        guard points.count != log.count || newest != lastSequence else { return false }

        // If the point at our old end is unchanged, nothing was inserted before it.
        let appendOnly = !log.isEmpty && points.count > log.count && sequence(points[log.count - 1]) == lastSequence
        lastSequence = newest
        if appendOnly {
            let new = points[log.count...].map(sample)
            log.append(contentsOf: new)
            for s in new { ingest(s) }
        } else {
            log = points.map(sample)
            rebuild()
        }
        return true
    }

    public mutating func set(parameters: KineticParameters) {
        self.parameters = parameters
        rebuild()
    }

    /// Moves the ends of the cook on the log.
    public mutating func setWindow(start: TimeInterval, end: TimeInterval?) {
        self.start = start
        self.end = end
        rebuild()
    }

    private mutating func rebuild() {
        integrator = CollagenIntegrator(parameters: parameters)
        samples = []
        graphPoints = []
        for s in log { ingest(s) }
    }

    private mutating func ingest(_ s: ProbeSample) {
        guard s.time >= start, s.time <= end ?? .infinity else { return }
        samples.append(s)
        integrator.add(s)
        if graphPoints.last.map({ s.time - $0.time >= Self.spacing }) ?? true {
            graphPoints.append(GraphPoint(sample: s, conversion: integrator.limitingConversion ?? 0))
        }
    }

    // MARK: - Saving

    /// One sample a minute, and the last one.
    public var samplesToSave: [ProbeSample] {
        var kept = graphPoints.map(\.sample)
        if let last = samples.last, kept.last != last { kept.append(last) }
        return kept
    }

    /// Whether this looks like a cook, and not a probe lying on the counter: the
    /// coldest sensor in the meat has been warm, over at least 10 minutes.
    public var isWorthSaving: Bool {
        guard let first = samples.first, let last = samples.last, last.time - first.time >= 600 else { return false }
        return graphPoints.contains { p in
            let t = p.sample.temperatures
            return (p.sample.inMeatSensors.filter { t.indices.contains($0) }.map { t[$0] }.min() ?? 0) >= 40
        }
    }
}

/// Tells when the probe's log has downloaded, from the percentage the SDK reports.
///
/// Until then the newest reading is there and the hours before it are missing,
/// so the percent converted is a guess.
public struct LogDownload: Equatable, Sendable {
    /// Percent downloaded; nil once it's complete.
    public private(set) var percent: Int? = 0
    private var last: (percent: Int, time: TimeInterval)?
    private var gaveUp = false

    /// The last percent is minutes of a long cook, and bridging it is accurate.
    private static let complete = 99
    /// How long new readings may arrive without the download moving. After
    /// that, the missing part isn't coming.
    private static let patience: TimeInterval = 120

    public init() {}

    /// `newestTime` is the probe's time, not the clock's: while the probe is out
    /// of range it stands still, and the download hasn't stalled.
    public mutating func update(percent reported: Int?, newestTime: TimeInterval) {
        guard let reported, reported < Self.complete else {
            percent = nil
            last = nil
            gaveUp = false
            return
        }
        // Without the missing part, the percentage still creeps up as new
        // readings come in. Only a drop means there is something new to wait for.
        if let last, reported < last.percent { gaveUp = false }
        if last?.percent != reported { last = (reported, newestTime) }
        if newestTime - (last?.time ?? newestTime) > Self.patience { gaveUp = true }
        percent = gaveUp ? nil : reported
    }

    public static func == (a: LogDownload, b: LogDownload) -> Bool { a.percent == b.percent }
}
