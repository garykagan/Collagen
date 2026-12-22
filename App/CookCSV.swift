import CoreTransferable
import CollagenKinetics

/// A saved cook's temperatures, shared as a .csv file.
struct CookCSV: Transferable {
    let record: CookRecord

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { item in
            // Its own folder, so two cooks with the same name don't collide.
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent(item.record.id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(item.record.csvFileName)
            try Data(item.record.csv.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
