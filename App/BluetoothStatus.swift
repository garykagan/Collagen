import CoreBluetooth
import SwiftUI

/// Whether the app can use Bluetooth. The Combustion SDK keeps this to itself,
/// so this has its own manager, which only listens for the state.
@MainActor
final class BluetoothStatus: NSObject, ObservableObject {
    enum Problem {
        case off, notAllowed, unsupported
    }

    /// nil when Bluetooth works, and until iOS has said.
    @Published private(set) var problem: Problem?
    private var manager: CBCentralManager?

    override init() {
        super.init()
        // The app shows its own message, so no system alert.
        manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }
}

extension BluetoothStatus: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let problem: Problem? = switch central.state {
        case .poweredOff: .off
        // Also reported while iOS is still asking the person.
        case .unauthorized where CBManager.authorization != .notDetermined: .notAllowed
        case .unsupported: .unsupported
        default: nil
        }
        // The manager was made with the main queue.
        MainActor.assumeIsolated { self.problem = problem }
    }
}

/// Says what's wrong with Bluetooth and how to fix it.
struct BluetoothNotice: View {
    let problem: BluetoothStatus.Problem
    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label { Text(title) } icon: { BluetoothSlashIcon(height: 52, relativeTo: .largeTitle) }
        } description: {
            Text(message)
        } actions: {
            if problem == .notAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
            }
        }
    }

    var title: String {
        switch problem {
        case .off: "Bluetooth is off"
        case .notAllowed: "Bluetooth is not allowed"
        case .unsupported: "No Bluetooth"
        }
    }

    var message: String {
        switch problem {
        case .off: "The app gets temperatures through Bluetooth. Set Bluetooth to on in Control Center or in Settings."
        case .notAllowed: "The app gets temperatures through Bluetooth. Allow Bluetooth for Collagen in Settings."
        case .unsupported: "This device cannot use Bluetooth, so the app cannot find a thermometer."
        }
    }
}
