import SwiftUI
import CombustionBLE

struct ProbeListView: View {
    @EnvironmentObject private var model: AppModel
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
                if probes.isEmpty {
                    ContentUnavailableView("Looking for your thermometer",
                                           systemImage: "thermometer.medium",
                                           description: Text("Take it out of the charger and keep the phone nearby."))
                }
                ForEach(probes, id: \.uniqueIdentifier) { probe in
                    NavigationLink(value: probe.uniqueIdentifier) {
                        ProbeRow(probe: probe)
                    }
                }
            }
            .navigationTitle("Collagen")
            .navigationDestination(for: String.self) { id in
                if let probe = probes.first(where: { $0.uniqueIdentifier == id }) {
                    CookView(session: model.session(for: probe))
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
    @AppStorage("useFahrenheit") private var useFahrenheit = true

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Probe \(probe.name)").font(.headline)
                Text(probe.connectionState.label).font(.caption).foregroundStyle(.secondary)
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
