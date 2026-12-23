import Foundation
import Combine
import CombustionBLE
import CollagenKinetics

@MainActor
final class AppModel: ObservableObject {
    @Published var parameters: KineticParameters {
        didSet {
            guard parameters != oldValue else { return }
            Self.save(parameters, key: "parameters")
            for session in sessions.values { session.update(parameters: parameters) }
        }
    }

    /// Built-in cuts first, then custom ones.
    @Published private(set) var cuts: [CutProfile] {
        didSet {
            guard cuts != oldValue else { return }
            Self.save(cuts, key: "cuts")
            for session in sessions.values { session.update(cut: cut(session.cut.id)) }
        }
    }

    /// Cut chosen for each probe, so a relaunch mid-cook keeps the right target.
    private var cutIDs: [String: String] {
        didSet { UserDefaults.standard.set(cutIDs, forKey: "cutByProbe") }
    }

    /// Names given to probes in this app. The probe can't store a name: it only
    /// has an ID number and a color code, which this app doesn't show.
    @Published private(set) var probeNames: [String: String] {
        didSet { UserDefaults.standard.set(probeNames, forKey: "nameByProbe") }
    }

    /// Each probe's latest cook, so a restart carries on where the app left off.
    private var activeCooks: [String: ActiveCook] {
        didSet { Self.save(activeCooks, key: "cookByProbe") }
    }

    let store = CookStore()
    let bluetooth = BluetoothStatus()

    // Not @Published: sessions are created lazily while views are being built.
    private var sessions: [String: CookSession] = [:]
    private var deviceSubscription: AnyCancellable?
    /// By Booster or Display.
    private var repeaterSubscriptions: [String: AnyCancellable] = [:]

    init() {
        parameters = Self.load(KineticParameters.self, key: "parameters") ?? .default
        var saved = Self.load([CutProfile].self, key: "cuts") ?? []
        if saved.isEmpty, let old = UserDefaults.standard.object(forKey: "target") as? Double {
            // Before there were cuts, the app had one target, for brisket.
            saved = [CutProfile(id: CutProfile.brisket.id, name: CutProfile.brisket.name, target: old)]
        }
        cuts = CutProfile.merged(saved: saved)
        cutIDs = UserDefaults.standard.dictionary(forKey: "cutByProbe") as? [String: String] ?? [:]
        probeNames = UserDefaults.standard.dictionary(forKey: "nameByProbe") as? [String: String] ?? [:]
        activeCooks = Self.load([String: ActiveCook].self, key: "cookByProbe") ?? [:]
        // Also get readings through a Booster or Display. There is no way to turn
        // this off again, and the SDK then connects to every probe it finds.
        DeviceManager.shared.enableMeatNet()
        DeviceManager.shared.initBluetooth()
        // A cook that was running when the app closed carries on as soon as its
        // probe turns up, without the person opening its screen.
        deviceSubscription = DeviceManager.shared.$devices
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.resumeCooks()
                self?.watchRepeaters()
            }
    }

    private func watchRepeaters() {
        for node in DeviceManager.shared.getMeatnetNodes() where repeaterSubscriptions[node.uniqueIdentifier] == nil {
            repeaterSubscriptions[node.uniqueIdentifier] = node.$connectionState
                .removeDuplicates()
                .dropFirst()
                .filter { $0 == .disconnected }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.sessions.values.forEach { $0.repeaterLost() } }
        }
    }

    private func resumeCooks() {
        for probe in DeviceManager.shared.getProbes()
        where sessions[probe.storageID] == nil && activeCooks[probe.storageID]?.shouldResume() == true {
            _ = session(for: probe)
        }
    }

    /// The cook on this probe, if the app follows one. Unlike `session(for:)`, this
    /// doesn't start one: a probe that is only nearby isn't always cooking.
    func currentSession(for probe: Probe) -> CookSession? {
        sessions[probe.storageID]
    }

    func session(for probe: Probe) -> CookSession {
        if let existing = sessions[probe.storageID] { return existing }
        let id = probe.storageID
        let session = CookSession(probe: probe, parameters: parameters, cut: cut(cutIDs[id]), name: name(for: probe),
                                  cook: activeCooks[id], store: store,
                                  remember: { [weak self] in self?.activeCooks[id] = $0 })
        sessions[id] = session
        return session
    }

    func appBecameActive() {
        for session in sessions.values { session.resumeLiveActivity() }
    }

    /// iOS can close the app at any time once it's in the background.
    func appLeftForeground() {
        for session in sessions.values { session.save(now: true) }
    }

    /// Whether a saved cook is still running.
    func isRunning(_ record: CookRecord) -> Bool {
        sessions.values.contains { $0.recordID == record.id && !$0.hasEnded }
    }

    // MARK: - Probe names

    /// The name given in this app, else "Probe" and the serial number.
    func name(for probe: Probe) -> String {
        customName(for: probe)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Probe \(probe.name)"
    }

    /// As typed, so a space between words survives while typing.
    func customName(for probe: Probe) -> String? {
        probeNames[probe.storageID]
    }

    /// A blank name goes back to the serial number.
    func setName(_ name: String, for probe: Probe) {
        let blank = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        probeNames[probe.storageID] = blank ? nil : name
        sessions[probe.storageID]?.update(name: self.name(for: probe))
    }

    // MARK: - Cuts

    /// Falls back to brisket for a cut that was deleted or never chosen.
    func cut(_ id: String?) -> CutProfile {
        cuts.first { $0.id == id } ?? cuts.first { $0.id == CutProfile.brisket.id } ?? .brisket
    }

    func choose(_ cutID: String, for session: CookSession) {
        cutIDs[session.probe.storageID] = cutID
        session.update(cut: cut(cutID))
    }

    func add(_ cut: CutProfile) {
        cuts.append(cut)
    }

    func setTarget(_ target: Double, for cutID: String) {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }) else { return }
        cuts[i].target = target
    }

    /// Custom cuts only. Ignores a blank name or one another cut uses.
    func rename(_ cutID: String, to name: String) {
        guard let i = cuts.firstIndex(where: { $0.id == cutID }), cuts[i].builtIn == nil,
              isAvailable(name: name, for: cutID) else { return }
        cuts[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Custom cuts only.
    func deleteCut(_ cutID: String) {
        cuts.removeAll { $0.id == cutID && $0.builtIn == nil }
    }

    func isAvailable(name: String, for cutID: String? = nil) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !cuts.contains {
            $0.id != cutID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }

    // MARK: - Storage

    private static func save<T: Encodable>(_ value: T, key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
