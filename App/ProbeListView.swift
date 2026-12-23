import SwiftUI
import CombustionBLE

struct ProbeListView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var bluetooth: BluetoothStatus
    @ObservedObject private var deviceManager = DeviceManager.shared
    @State private var showSettings = false
    @State private var showCooks = false
    /// The `storageID` of the probe whose cook is open.
    @State private var path: [String] = []
    /// A new number makes a new navigation stack.
    @State private var stackID = 0
    /// Worked out on a timer, because a view can't observe a changing number of cooks.
    @State private var overview: CookOverviewText?

    private var probes: [Probe] {
        // Reading `devices` subscribes this view to changes in the device list.
        _ = deviceManager.devices
        return deviceManager.getProbes().sorted { $0.serialNumber < $1.serialNumber }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let problem = bluetooth.problem {
                    BluetoothNotice(problem: problem)
                } else if probes.isEmpty {
                    LookingForThermometer()
                }
                if let overview {
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(overview.title).font(.headline)
                            if let detail = overview.detail {
                                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    ForEach(probes, id: \.storageID) { probe in
                        NavigationLink(value: probe.storageID) {
                            ProbeRow(probe: probe)
                        }
                    }
                }
            }
            .task {
                while !Task.isCancelled {
                    let new = CookOverviewText(probes: probes, model: model)
                    if new != overview { overview = new }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            .navigationTitle("Collagen")
            .navigationDestination(for: String.self) { id in
                if let probe = probes.first(where: { $0.storageID == id }) {
                    CookView(session: model.session(for: probe), store: model.store, bluetooth: model.bluetooth)
                } else if let problem = bluetooth.problem {
                    BluetoothNotice(problem: problem)
                } else {
                    // A Live Activity can open the app before its probe turns up.
                    LookingForThermometer()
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
        .id(stackID)
        .onOpenURL { url in
            guard let id = CookActivityAttributes.probeID(from: url) else { return }
            showSettings = false
            showCooks = false
            // If this cook is open already, leave it as it is: its rating may be half done.
            guard path != [id] else { return }
            // A new stack closes another cook's sheets. Without it, this cook also keeps
            // the other one's scrolling, which can hide the title.
            if !path.isEmpty { stackID += 1 }
            path = [id]
        }
    }
}

private struct LookingForThermometer: View {
    var body: some View {
        ContentUnavailableView {
            Label("Looking for your thermometer", systemImage: "thermometer.medium")
        } description: {
            Text("Remove it from the charger. Keep your phone near the thermometer, a Booster or a Display.")
        } actions: {
            ProgressView()
        }
    }
}
