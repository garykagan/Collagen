import Foundation
import CollagenKinetics

/// Saved cooks, one JSON file each in Documents/Cooks. A running cook is in here
/// too: `CookSession` saves it as it goes.
@MainActor
final class CookStore: ObservableObject {
    @Published private(set) var records: [CookRecord]
    /// What to tell the person when the last save or delete failed.
    @Published var problem: String?

    private let archive: CookArchive

    init() {
        archive = CookArchive(directory: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cooks", isDirectory: true))
        records = archive.load()
    }

    func record(_ id: UUID) -> CookRecord? {
        records.first { $0.id == id }
    }

    /// Adds the cook, or replaces the one with its ID. Returns whether it worked.
    @discardableResult
    func save(_ record: CookRecord) -> Bool {
        do {
            try archive.save(record)
        } catch {
            problem = "The app could not save “\(record.name)”. \(error.localizedDescription)"
            return false
        }
        problem = nil
        records = (records.filter { $0.id != record.id } + [record]).sorted { $0.date > $1.date }
        return true
    }

    func delete(_ record: CookRecord) {
        do {
            try archive.delete(record.id)
        } catch {
            problem = "The app could not delete “\(record.name)”. \(error.localizedDescription)"
            return
        }
        records.removeAll { $0.id == record.id }
    }
}
