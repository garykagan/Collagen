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

    /// For the list of probes, in °C.
    var coreTemperature: Double? {
        if let newest = temperatureLogs.last?.dataPoints.last, let sample = simulatedSample(for: newest) {
            return sample.inMeatSensors.map { sample.temperatures[$0] }.min()
        }
        return virtualTemperatures?.coreTemperature
    }
}
