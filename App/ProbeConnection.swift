import CombustionBLE

extension Probe {
    /// The key for what the app remembers about a probe: its name, cut and running
    /// cook. Not the SDK's `uniqueIdentifier`, because its format changed after 1.0.0.
    var storageID: String { String(serialNumber) }

    /// Readings come through a MeatNet repeater (a Booster or Display). The SDK
    /// then drops the direct connection, so `connectionState` says disconnected.
    var isRelayed: Bool {
        guard connectionState != .connected, sequenceNumberRange != nil, !statusNotificationsStale else { return false }
        // Right after the switch, the last reading still came directly. Only the
        // SDK calls disconnect(), and only when a repeater has taken over.
        return lastNormalModeHopCount != nil || !maintainingConnection
    }

    var connectionLabel: String {
        if isRelayed { return "Connected through MeatNet" }
        switch connectionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .failed: return "Connection failed"
        }
    }

    /// Connects directly when no repeater passes on readings anymore. The SDK does
    /// this too, but only when it sees the probe advertise, which iOS holds back
    /// while the app is in the background. This request waits until the probe is
    /// in range, also in the background.
    func connectIfSilent() {
        if connectionState != .connected, !maintainingConnection, statusNotificationsStale { connect() }
    }
}
