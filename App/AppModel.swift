import Foundation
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

    let store = CookStore()

    // Not @Published: sessions are created lazily while views are being built.
    private var sessions: [String: CookSession] = [:]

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
        DeviceManager.shared.initBluetooth()
    }

    func session(for probe: Probe) -> CookSession {
        if let existing = sessions[probe.uniqueIdentifier] { return existing }
        let session = CookSession(probe: probe, parameters: parameters,
                                  cut: cut(cutIDs[probe.uniqueIdentifier]), name: name(for: probe))
        sessions[probe.uniqueIdentifier] = session
        return session
    }

    func appBecameActive() {
        for session in sessions.values { session.resumeLiveActivity() }
    }

    // MARK: - Probe names

    /// The name given in this app, else "Probe" and the serial number.
    func name(for probe: Probe) -> String {
        customName(for: probe)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Probe \(probe.name)"
    }

    /// As typed, so a space between words survives while typing.
    func customName(for probe: Probe) -> String? {
        probeNames[probe.uniqueIdentifier]
    }

    /// A blank name goes back to the serial number.
    func setName(_ name: String, for probe: Probe) {
        let blank = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        probeNames[probe.uniqueIdentifier] = blank ? nil : name
        sessions[probe.uniqueIdentifier]?.update(name: self.name(for: probe))
    }

    // MARK: - Cuts

    /// Falls back to brisket for a cut that was deleted or never chosen.
    func cut(_ id: String?) -> CutProfile {
        cuts.first { $0.id == id } ?? cuts.first { $0.id == CutProfile.brisket.id } ?? .brisket
    }

    func choose(_ cutID: String, for session: CookSession) {
        cutIDs[session.probe.uniqueIdentifier] = cutID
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

/// Saved cooks, one JSON file each in Documents/Cooks.
@MainActor
final class CookStore: ObservableObject {
    @Published private(set) var records: [CookRecord] = []
    private let directory: URL

    init() {
        directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        records = files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CookRecord.self, from: $0) } }
            .sorted { $0.date > $1.date }
    }

    func save(_ record: CookRecord) {
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: url(for: record), options: .atomic)
        }
        load()
    }

    func delete(_ record: CookRecord) {
        try? FileManager.default.removeItem(at: url(for: record))
        load()
    }

    private func url(for record: CookRecord) -> URL {
        directory.appendingPathComponent("\(record.id.uuidString).json")
    }
}
