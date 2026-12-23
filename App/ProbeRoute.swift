import CombustionBLE
import Foundation

/// How the readings get from the thermometer to the phone, in words.
enum ProbeRoute: Equatable {
    case direct
    /// `devices` are the repeaters the phone is connected to that know the probe,
    /// such as "Booster". With more than one, the SDK doesn't say which one a
    /// reading came from. `count` is how many it passed through, nil until known.
    case relayed(devices: [String], count: Int?)

    var title: String {
        switch self {
        case .direct: return "Connected directly"
        case .relayed(let devices, _):
            return devices.count == 1 ? "Connected through a \(devices[0])" : "Connected through MeatNet"
        }
    }

    var explanation: String {
        switch self {
        case .direct:
            return "Your iPhone gets the readings from the thermometer through Bluetooth. There is no other device between them."
        case .relayed(let devices, let count):
            guard devices.count == 1 else {
                let these = devices.isEmpty ? "Other Combustion devices" : "Your iPhone is connected to \(Self.list(devices)). They"
                return "\(these) get the readings from the thermometer and send them to your iPhone through Bluetooth."
            }
            let device = devices[0]
            if let count, count > 1 {
                return "The readings go through \(count) Combustion devices. The last one is the \(device). It sends the readings to your iPhone through Bluetooth."
            }
            return "The \(device) gets the readings from the thermometer. Then it sends them to your iPhone through Bluetooth."
        }
    }

    var advice: String {
        switch self {
        case .direct:
            return "Keep your iPhone near the thermometer. The app can also get the readings through a Booster or a Display."
        case .relayed(let devices, _):
            guard devices.count == 1 else {
                return "Keep your iPhone near one of these devices. If all of them stop, the app tries to connect directly to the thermometer."
            }
            return "Keep your iPhone near the \(devices[0]). If the \(devices[0]) stops, the app tries to connect directly to the thermometer."
        }
    }

    /// "a Booster and a Display", "2 Boosters".
    private static func list(_ devices: [String]) -> String {
        Set(devices).sorted().map { name in
            let count = devices.filter { $0 == name }.count
            return count == 1 ? "a \(name)" : "\(count) \(name)s"
        }.joined(separator: " and ")
    }
}

extension Probe {
    /// nil when no readings come in.
    var route: ProbeRoute? {
        if connectionState == .connected { return .direct }
        guard isRelayed else { return nil }
        let nodes = DeviceManager.shared.getMeatnetNodes().filter {
            $0.connectionState == .connected && $0.hasReadings(of: self)
        }
        return .relayed(devices: nodes.map(\.kindName).sorted(), count: lastNormalModeHopCount.map { Int($0.rawValue) + 1 })
    }
}

private extension MeatNetNode {
    /// The SDK removes a probe from this list after 30 s without its readings.
    func hasReadings(of probe: Probe) -> Bool { devices[probe.serialNumberString] != nil }

    var kindName: String {
        switch dfuType {
        case .display: return "Display"
        case .charger: return "Booster" // Its model name says "Charger".
        case .gauge: return "Giant Grill Gauge"
        default: return "MeatNet device" // Not known yet, or another kind.
        }
    }
}
