import Combine
import Darwin
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit

/// One local wallpaper for every conversation. Originals never enter ChatStore,
/// sync, attachments, caches, or the agent's /var/minis filesystem.
@MainActor
final class ChatWallpaperStore: ObservableObject {
    static let shared = ChatWallpaperStore(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChatAppearance", isDirectory: true),
        defaults: .standard)

    static let opacityKey = "chat.wallpaper.opacity"
    static let composerKey = "chat.wallpaper.transparentComposer"
    static let headerKey = "chat.wallpaper.transparentHeader"
    @Published private(set) var image: UIImage?
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var opacity: Double {
        didSet {
            let value = Self.clampedOpacity(opacity)
            if opacity != value { opacity = value }
            defaults.set(value, forKey: Self.opacityKey)
        }
    }
    @Published var transparentComposer: Bool {
        didSet { defaults.set(transparentComposer, forKey: Self.composerKey) }
    }
    @Published var transparentHeader: Bool {
        didSet { defaults.set(transparentHeader, forKey: Self.headerKey) }
    }
    private let defaults: UserDefaults
    let originalURL: URL
    private let files: ChatWallpaperFiles
    private var revision = UUID()
    private var selectionTask: Task<Void, Never>?
    var hasWallpaper: Bool { image != nil }

    init(directory: URL, defaults: UserDefaults, loadImmediately: Bool = true) {
        self.defaults = defaults
        originalURL = directory.appendingPathComponent("original.image")
        files = ChatWallpaperFiles(directory: directory)
        opacity = Self.clampedOpacity(defaults.object(forKey: Self.opacityKey) as? Double ?? 1)
        transparentComposer = defaults.bool(forKey: Self.composerKey)
        transparentHeader = defaults.bool(forKey: Self.headerKey)
        if loadImmediately {
            selectionTask = Task { [weak self] in
                guard !Task.isCancelled else { return }
                await self?.reload()
            }
        }
    }

    static func clampedOpacity(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 1
    }

    /// Invalidates startup loading and all earlier picks, even if Photos ignores
    /// cancellation. Reset uses the same gate, so a late iCloud download cannot
    /// resurrect a deleted wallpaper.
    func beginImport() -> UUID {
        selectionTask?.cancel()
        revision = UUID()
        isLoading = true
        errorMessage = nil
        return revision
    }

    func select(_ item: PhotosPickerItem) {
        let request = beginImport()
        selectionTask = Task { [weak self] in
            var pickedURL: URL?
            defer { if let pickedURL { try? FileManager.default.removeItem(at: pickedURL) } }
            do {
                guard let picked = try await item.loadTransferable(type: ChatWallpaperPickedFile.self) else {
                    throw ChatWallpaperFiles.Failure.invalidImage
                }
                pickedURL = picked.url
                try Task.checkCancellation()
                guard let self, self.isCurrent(request) else { return }
                let prepared = try await self.files.prepare(fileAt: picked.url)
                defer { try? FileManager.default.removeItem(at: prepared.url) }
                try Task.checkCancellation()
                try self.accept(prepared, request: request)
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(request)
            }
        }
    }

    private func isCurrent(_ request: UUID) -> Bool { request == revision }

    /// Kept as a deterministic fixture seam for the isolated XCTest suite.
    func importOriginal(_ data: Data, request: UUID) async {
        guard request == revision else { return }
        do {
            let prepared = try await files.prepare(data)
            try accept(prepared, request: request)
        } catch {
            fail(request)
        }
    }

    /// Main-actor commit gate also used by deterministic out-of-order tests.
    func accept(_ prepared: ChatWallpaperFiles.Prepared, request: UUID) throws {
        defer { try? FileManager.default.removeItem(at: prepared.url) }
        // No await between revision check and same-volume atomic rename.
        guard request == revision else { return }
        try Self.publish(prepared.url, to: originalURL)
        image = prepared.image
        isLoading = false
    }

    private func fail(_ request: UUID) {
        guard request == revision else { return }
        isLoading = false
        errorMessage = AppLocalized("The wallpaper could not be loaded. Choose another photo or try again.")
    }

    func reload() async {
        let request = revision
        do {
            let loaded = try await files.load()
            guard request == revision else { return }
            image = loaded
        } catch {
            fail(request)
        }
    }

    func restoreDefault() {
        _ = beginImport()
        do {
            if FileManager.default.fileExists(atPath: originalURL.path) {
                try FileManager.default.removeItem(at: originalURL)
            }
            image = nil
            opacity = 1
            transparentComposer = false
            transparentHeader = false
            isLoading = false
        } catch {
            isLoading = false
            fail(revision)
        }
    }

    private static func publish(_ staged: URL, to original: URL) throws {
        // Same-directory POSIX rename atomically replaces the old original.
        // Never remove the old file first: failed imports must leave it usable.
        guard rename(staged.path, original.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}

/// Disk I/O and bounded ImageIO decoding never run on the main actor. The only
/// decoded image retained by the UI is <= 2048 pixels on its longest side.
actor ChatWallpaperFiles {
    enum Failure: Error { case invalidImage }
    struct Prepared {
        let url: URL
        let image: UIImage
    }
    private let directory: URL
    init(directory: URL) { self.directory = directory }

    func prepare(fileAt source: URL) throws -> Prepared {
        try Task.checkCancellation()
        try configureDirectory()
        let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, Int64(size) <= ChatWallpaperPickedFile.maximumBytes else { throw Failure.invalidImage }
        let staging = directory.appendingPathComponent("incoming-\(UUID().uuidString).image")
        do {
            try FileManager.default.copyItem(at: source, to: staging)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: staging.path)
            try Task.checkCancellation()
            let image = try Self.thumbnail(at: staging)
            try Task.checkCancellation()
            return Prepared(url: staging, image: image)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private func configureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var protectedDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(values)
    }

    func prepare(_ original: Data) throws -> Prepared {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Match the local-only UI promise: not included in iCloud/device backup.
        var protectedDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(values)
        let staging = directory.appendingPathComponent("incoming-\(UUID().uuidString).image")
        do {
            // These are precisely the bytes delivered by Photos (.current).
            // No UIImage(data:), jpegData, pngData, resize, or re-encode here.
            try original.write(to: staging, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return Prepared(url: staging, image: try Self.thumbnail(at: staging))
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    func load() throws -> UIImage? {
        // A killed import can leave a staging file, but not a partial original.
        // This actor serializes startup cleanup with prepare().
        if let entries = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in entries where url.lastPathComponent.hasPrefix("incoming-") {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let url = directory.appendingPathComponent("original.image")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Self.thumbnail(at: url)
    }

    static func thumbnail(at url: URL) throws -> UIImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [
            kCGImageSourceShouldCache: false
        ] as CFDictionary), CGImageSourceGetStatus(source) == .statusComplete,
        let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw Failure.invalidImage }
        // ImageIO already applied EXIF orientation; do not rotate it twice.
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }
}
