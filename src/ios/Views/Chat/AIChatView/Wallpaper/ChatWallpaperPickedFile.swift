import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Photos grants a temporary file only for the duration of this callback.
/// Copy it without loading its encoded contents into a giant Data allocation.
struct ChatWallpaperPickedFile: Transferable {
    let url: URL
    static let maximumBytes: Int64 = 512 * 1024 * 1024

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try Task.checkCancellation()
            let size = try received.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, Int64(size) <= maximumBytes else {
                throw ChatWallpaperFiles.Failure.invalidImage
            }
            var directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("ChatWallpaperImports", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let copy = directory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.copyItem(at: received.file, to: copy)
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: copy.path)
                try Task.checkCancellation()
                return Self(url: copy)
            } catch {
                try? FileManager.default.removeItem(at: copy)
                throw error
            }
        }
    }
}
