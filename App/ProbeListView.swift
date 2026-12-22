import SwiftUI
import CombustionBLE

struct ProbeListView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var bluetooth: BluetoothStatus
    @ObservedObject private var deviceManager = DeviceManager.shared
    @State private var showSettings = false
    @State private var showCooks = false

    private var probes: [Probe] {
        // Reading `devices` subscribes this view to changes in the device list.
        _ = deviceManager.devices
        return deviceManager.getProbes().sorted { $0.serialNumber < $1.serialNumber }
    }

    var body: some View {
        NavigationStack {
            List {
                if let problem = bluetooth.problem {
                    BluetoothNotice(problem: problem)
                } else if probes.isEmpty {
                    ContentUnavailableView {
                        Label("Looking for your thermometer", systemImage: "thermometer.medium")
                    } description: {
                        Text("Remove it from the charger. Keep your phone near it.")
                    } actions: {
                        ProgressView()
                    }
                }
                Section {
                    ForEach(probes, id: \.uniqueIdentifier) { probe in
                        NavigationLink(value: probe.uniqueIdentifier) {
                            ProbeRow(probe: probe)
                        }
                    }
                }
            }
            .navigationTitle("Collagen")
            .navigationDestination(for: String.self) { id in
                if let probe = probes.first(where: { $0.uniqueIdentifier == id }) {
                    CookView(session: model.session(for: probe), store: model.store, bluetooth: model.bluetooth)
                } else {
                    ContentUnavailableView("Thermometer not found", systemImage: "wifi.slash")
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showCooks = true } label: { Label("Cooks", systemImage: "list.bullet.rectangle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Label("Settings", systemImage: "slider.horizontal.3") }
                }
                #if DEBUG
                ToolbarItem(placement: .bottomBar) {
                    Button("Add simulated probe") { DeviceManager.shared.addSimulatedProbe() }
                }
                #endif
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showCooks) { CooksView(store: model.store) }
        }
    }
}

private struct ProbeRow: View {
    @ObservedObject var probe: Probe
    @EnvironmentObject private var model: AppModel
    @AppStorage(Units.fahrenheitKey) private var useFahrenheit = Units.regionUsesFahrenheit

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(model.name(for: probe)).font(.headline)
                Text(model.customName(for: probe) == nil
                     ? probe.connectionState.label
                     : "Probe \(probe.name) · \(probe.connectionState.label)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(Units.temperature(probe.virtualTemperatures?.coreTemperature, fahrenheit: useFahrenheit))
                .font(.title3.monospacedDigit())
        }
    }
}

extension Device.ConnectionState {
    var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .failed: return "Connection failed"
        }
    }
}
