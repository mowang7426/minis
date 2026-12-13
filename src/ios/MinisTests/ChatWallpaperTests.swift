import ImageIO
import UniformTypeIdentifiers
import UIKit
import XCTest
@testable import Minis

/// No singleton or real app data: each test owns a temporary directory and defaults suite.
@MainActor
final class ChatWallpaperTests: XCTestCase {
    private func fixture() throws -> (URL, UserDefaults, String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-test-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "wallpaper-test-\(UUID())"
        return (directory, try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    private func photo(width: Int = 24, height: Int = 12, orientation: Int = 1) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(height)), format: format).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testOriginalBytesAndPreferencesSurviveRelaunch() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        let original = try photo()
        await store.importOriginal(original, request: store.beginImport())
        XCTAssertEqual(try Data(contentsOf: store.originalURL), original)
        store.opacity = 0.37
        store.transparentComposer = true
        store.transparentHeader = false
        let reopened = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        await reopened.reload()
        XCTAssertTrue(reopened.hasWallpaper)
        XCTAssertEqual(reopened.opacity, 0.37)
        XCTAssertTrue(reopened.transparentComposer)
        XCTAssertFalse(reopened.transparentHeader)
    }

    func testCorruptReplacementPreservesPreviousOriginal() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        let good = try photo()
        await store.importOriginal(good, request: store.beginImport())
        await store.importOriginal(Data("not an image".utf8), request: store.beginImport())
        XCTAssertEqual(try Data(contentsOf: store.originalURL), good)
        XCTAssertTrue(store.hasWallpaper)
        XCTAssertFalse(store.isLoading)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["original.image"])
    }

    func testLateDecodedResultCannotUndoRestore() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        let request = store.beginImport()
        let files = ChatWallpaperFiles(directory: directory)
        let prepared = try await files.prepare(photo())
        store.opacity = 0.2
        store.transparentComposer = true
        store.transparentHeader = true
        store.restoreDefault()
        try store.accept(prepared, request: request)
        XCTAssertFalse(store.hasWallpaper)
        XCTAssertFalse(store.isLoading)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.originalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: prepared.url.path))
        XCTAssertEqual(store.opacity, 1)
        XCTAssertFalse(store.transparentComposer)
        XCTAssertFalse(store.transparentHeader)
    }

    func testNewerPickWinsWhenDecodesFinishOutOfOrder() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        let files = ChatWallpaperFiles(directory: directory)
        let oldRequest = store.beginImport()
        let old = try await files.prepare(photo(width: 24))
        let newRequest = store.beginImport()
        let newData = try photo(width: 30)
        let newest = try await files.prepare(newData)
        try store.accept(newest, request: newRequest)
        try store.accept(old, request: oldRequest)
        XCTAssertEqual(try Data(contentsOf: store.originalURL), newData)
        XCTAssertEqual(store.image?.size.width, 30)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.url.path))
    }

    func testThumbnailIsBoundedAndAppliesEXIFOrientation() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        let original = try photo(width: 4096, height: 512, orientation: 6)
        await store.importOriginal(original, request: store.beginImport())
        let image = try XCTUnwrap(store.image)
        XCTAssertEqual(image.imageOrientation, .up)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 2048)
        XCTAssertGreaterThan(image.size.height, image.size.width)
        XCTAssertEqual(try Data(contentsOf: store.originalURL), original)
    }

    func testEmptyDefaultsAndOpacityClamping() throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        XCTAssertFalse(store.hasWallpaper)
        XCTAssertFalse(store.transparentComposer)
        XCTAssertFalse(store.transparentHeader)
        XCTAssertEqual(store.opacity, 1)
        store.opacity = -1
        XCTAssertEqual(store.opacity, 0)
        store.opacity = 2
        XCTAssertEqual(store.opacity, 1)
        XCTAssertEqual(ChatWallpaperStore.clampedOpacity(.nan), 1)
        XCTAssertEqual(ChatWallpaperStore.clampedOpacity(.infinity), 1)
    }
    func testWallpaperFolderIsExcludedFromSystemBackup() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        await store.importOriginal(try photo(), request: store.beginImport())
        let values = try store.originalURL.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testCorruptPersistedImageNeverRendersAndCanBeReplaced() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not an image".utf8).write(to: store.originalURL)
        await store.reload()
        XCTAssertFalse(store.hasWallpaper)
        XCTAssertNotNil(store.errorMessage)
        await store.importOriginal(try photo(), request: store.beginImport())
        XCTAssertTrue(store.hasWallpaper)
        XCTAssertNil(store.errorMessage)
    }

    func testCorruptPersistedImageCanBeRestoredAfterDismissedError() async throws {
        let (directory, defaults, name) = try fixture()
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: name) }
        let store = ChatWallpaperStore(directory: directory, defaults: defaults, loadImmediately: false)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not an image".utf8).write(to: store.originalURL)
        await store.reload()
        XCTAssertFalse(store.hasWallpaper)
        XCTAssertNotNil(store.errorMessage)
        store.errorMessage = nil // mirror dismissing the alert
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.originalURL.path))
        store.restoreDefault()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.originalURL.path))
        XCTAssertFalse(store.isLoading)
        await store.reload()
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.hasWallpaper)
    }
}
