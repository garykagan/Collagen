import CombustionBLE
import CollagenKinetics

/// The SDK's simulated probe reports random temperatures around 50 °C, so it
/// never cooks anything. The app reads a simulated brisket cook in their place,
/// at one minute of cooking per second. Debug builds only.
extension Probe {
    /// nil for a real probe.
    func simulatedSample(for point: LoggedProbeDataPoint) -> ProbeSample? {
        #if DEBUG
        self is SimulatedProbe ? SimulatedCook.steamThenSmoke.sample(at: Int(point.sequenceNum)) : nil
        #else
        nil
        #endif
    }

    /// Core, surface and ambient in °C, for a probe without a cook. The sensors
    /// are the probe's own choice, so they can differ a little from a cook's.
    var currentTemperatures: [(String, Double)] {
        if let newest = temperatureLogs.last?.dataPoints.last, let sample = simulatedSample(for: newest) {
            return TemperatureChart.values(for: sample, mode: .overview)
        }
        guard let t = virtualTemperatures else { return [] }
        return [("Core", t.coreTemperature), ("Surface", t.surfaceTemperature), ("Ambient", t.ambientTemperature)]
    }
}
