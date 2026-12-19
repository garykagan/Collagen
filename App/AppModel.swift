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

    /// Conversion (0…1) at the limiting sensor that counts as done.
    @Published var target: Double {
        didSet {
            UserDefaults.standard.set(target, forKey: "target")
            for session in sessions.values { session.target = target }
        }
    }

    let store = CookStore()

    // Not @Published: sessions are created lazily while views are being built.
    private var sessions: [String: CookSession] = [:]

    /// Default target: what a typical smoke reaches under the default constants
    /// (in at ~5 °C, stall around 65–72 °C, pulled at ~94 °C, rested). It is a
    /// placeholder until you rate a few cooks.
    static let defaultTarget = 0.5

    init() {
        parameters = Self.load(KineticParameters.self, key: "parameters") ?? .default
        target = UserDefaults.standard.object(forKey: "target") as? Double ?? Self.defaultTarget
        DeviceManager.shared.initBluetooth()
    }

    func session(for probe: Probe) -> CookSession {
        if let existing = sessions[probe.uniqueIdentifier] { return existing }
        let session = CookSession(probe: probe, parameters: parameters, target: target)
        sessions[probe.uniqueIdentifier] = session
        return session
    }

    func appBecameActive() {
        for session in sessions.values { session.resumeLiveActivity() }
    }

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
