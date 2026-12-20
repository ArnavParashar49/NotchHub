import Foundation
import Testing
@testable import NotchHubCore
@testable import NotchHubSystem

@Suite("Tray persistence", .serialized)
struct TrayPersistenceTests {

    /// Each test owns the file and its legacy images. Never move the user's clipboard history.
    private func withCleanTray(_ body: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("notchhub-tray-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try body(root.appendingPathComponent("tray.json"), root.appendingPathComponent("TrayImages", isDirectory: true))
    }

    @Test("a Tray written by this build round-trips")
    func roundTrip() throws {
        try withCleanTray { file, _ in
            let store = TrayStore()
            store.add(TrayClip(kind: .text, text: "hello"))
            store.add(TrayClip(kind: .link, text: "https://example.com", pinned: true))
            TrayPersistence.save(store, to: file)

            let loaded = TrayPersistence.load(from: file)
            #expect(loaded.clips.count == 2)
            #expect(loaded.clips.contains { $0.text == "hello" })
            #expect(loaded.clips.first { $0.kind == .link }?.pinned == true)
        }
    }

    @Test("a Tray from before the text-only change is discarded, images and all")
    func legacyTrayIsWiped() throws {
        try withCleanTray { file, images in
            let fm = FileManager.default
            // Exactly what the old build wrote: a bare array, with clips
            // referring to images kept in their own directory.
            let legacy = """
            [{"id":"\(UUID().uuidString)","kind":"screenshot","filePaths":[],\
            "imagePath":"\(images.path)/old.png","pinned":false,\
            "createdAt":752000000}]
            """
            try legacy.write(to: file, atomically: true, encoding: .utf8)
            try fm.createDirectory(at: images, withIntermediateDirectories: true)
            try Data("not really a png".utf8).write(to: images.appendingPathComponent("old.png"))
            #expect(fm.fileExists(atPath: images.path))

            let loaded = TrayPersistence.load(from: file)

            // Started clean…
            #expect(loaded.clips.isEmpty)
            // …and left nothing behind on disk from a feature that is gone.
            #expect(!fm.fileExists(atPath: images.path), "the old image directory survived")
            #expect(!fm.fileExists(atPath: file.path), "the old tray file survived")
        }
    }

    @Test("a corrupt or truncated Tray starts clean instead of failing")
    func corruptTrayIsSafe() throws {
        try withCleanTray { file, _ in
            try Data("{ this is not json".utf8).write(to: file)
            #expect(TrayPersistence.load(from: file).clips.isEmpty)
        }
    }

    @Test("no Tray on disk is simply an empty Tray")
    func missingTray() throws {
        try withCleanTray { file, _ in
            #expect(TrayPersistence.load(from: file).clips.isEmpty)
        }
    }

    @Test("the saved file is readable by its owner only")
    func filePermissions() throws {
        try withCleanTray { file, _ in
            let store = TrayStore()
            store.add(TrayClip(kind: .text, text: "something private"))
            TrayPersistence.save(store, to: file)
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            #expect(mode?.int16Value == 0o600, "clipboard contents were world-readable")
        }
    }

    @Test("cleaning a missing tray only removes images beside that tray")
    func cleanupIsLocal() throws {
        try withCleanTray { file, images in
            try withCleanTray { otherFile, otherImages in
                let fm = FileManager.default
                try fm.createDirectory(at: images, withIntermediateDirectories: false)
                try fm.createDirectory(at: otherImages, withIntermediateDirectories: false)
                let sentinel = Data("unrelated tray".utf8)
                try sentinel.write(to: otherFile)
                #expect(TrayPersistence.load(from: file).clips.isEmpty)
                #expect(!fm.fileExists(atPath: images.path))
                #expect(fm.fileExists(atPath: otherImages.path))
                #expect(try Data(contentsOf: otherFile) == sentinel)
            }
        }
    }
}
