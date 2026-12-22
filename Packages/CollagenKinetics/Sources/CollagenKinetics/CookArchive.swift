import Foundation

/// Saved cooks on disk, one JSON file each.
public struct CookArchive: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Newest first. Skips files it can't read.
    public func load() -> [CookRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CookRecord.self, from: $0) } }
            .sorted { $0.date > $1.date }
    }

    public func save(_ record: CookRecord) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: url(for: record.id), options: .atomic)
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: url(for: id))
    }

    private func url(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }
}

extension CookRecord {
    /// time_s, T1…T8 in °C, number of sensors in the meat.
    public var csv: String {
        var lines = ["time_s,T1,T2,T3,T4,T5,T6,T7,T8,in_meat_count"]
        for s in samples {
            let temps = s.temperatures.map { String(format: "%.2f", $0) }.joined(separator: ",")
            lines.append("\(Int(s.time)),\(temps),\(s.inMeatSensors.count)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The cook's name with the characters a file name can't have replaced.
    public var csvFileName: String {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.newlines).union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return (safe.isEmpty ? "Cook" : String(safe.prefix(100))) + ".csv"
    }
}
