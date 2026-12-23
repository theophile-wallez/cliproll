import AppKit
import CryptoKit
import Testing
@testable import ClipRoll

@MainActor struct LocalHistoryTests {
    @Test func normalUseNeverRequestsAKey() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let legacy = root.appending(path: "History-v1")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let oldFile = legacy.appending(path: "old.clip")
        let original = Data("unavailable legacy fixture".utf8)
        try original.write(to: oldFile)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
        func session() async -> Clipboard {
            let vault = ClipVault(folder: root.appending(path: "History-v2"), legacyFolder: legacy) {
                Issue.record("Normal history operations requested a Keychain key")
                throw ClipVault.Failure.unavailable
            }
            let clipboard = Clipboard(board: board, vault: vault)
            clipboard.start()
            await clipboard.finishLoading()
            return clipboard
        }
        let first = await session()
        #expect(first.storageError == nil)
        let clip = Clip(text: "generated pin")
        _ = first.restore(clip)
        first.togglePin(clip)
        #expect(await first.prepareForUpdate())
        first.shutdown()
        let second = await session()
        #expect(second.history.pins.map(\.id) == [clip.id])
        #expect(second.canImportHistory)
        second.shutdown()
        #expect(try Data(contentsOf: oldFile) == original)
    }

    @Test(arguments: [true, false])
    func importIsExplicitAndPreservesTheOriginal(persistent: Bool) async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let legacy = root.appending(path: "History-v1")
        let current = root.appending(path: "History-v2")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let key = SymmetricKey(size: .bits256)
        let pixels = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 10,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(pixels.representation(using: .png, properties: [:]))
        let image = Clip(image: try Picture(data: png, filename: "sample.png"))
        let source = ClipSource(bundleID: "test.source", name: "Sample")
        var originals: [URL: Data] = [:]
        func fixture(_ clip: Clip, secondsAgo: Double, pinned: Bool) throws {
            var record: [String: Any] = ["image": clip.isImage, "pinned": pinned,
                "date": Date().addingTimeInterval(-secondsAgo), "source": ["bundleID": source.bundleID, "name": source.name]]
            if clip.isImage {
                record["content"] = png
                record["filename"] = clip.title
                record["recognizedText"] = "sample OCR"
            } else { record["content"] = Data(clip.title.utf8) }
            let bytes = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            let sealed = try #require(AES.GCM.seal(bytes, using: key).combined)
            let tag = HMAC<SHA256>.authenticationCode(for: Data(clip.id), using: key)
            let name = Data(tag).base64EncodedString().replacingOccurrences(of: "/", with: "_")
            let url = legacy.appending(path: name + ".clip")
            try sealed.write(to: url)
            originals[url] = sealed
        }
        let previous = Clip(text: "previous")
        let recent = Clip(text: "recent")
        try fixture(image, secondsAgo: 100_000, pinned: true)
        try fixture(Clip(text: "expired"), secondsAgo: 100_000, pinned: false)
        try fixture(previous, secondsAgo: 600, pinned: false)
        try fixture(recent, secondsAgo: 300, pinned: false)

        let denied = Clipboard(board: board, vault: ClipVault(folder: current, legacyFolder: legacy) {
            throw ClipVault.Failure.unavailable
        })
        denied.start(keepAfterQuit: persistent)
        await denied.finishLoading()
        #expect(denied.canImportHistory && denied.history.clips.isEmpty)
        await denied.importPreviousHistory()
        #expect(denied.canImportHistory && denied.importMessage != nil && denied.storageError == nil)
        _ = denied.restore(recent)
        denied.shutdown()

        let vault = ClipVault(folder: current, legacyFolder: legacy) { key }
        let session = Clipboard(board: board, vault: vault)
        session.start(keepAfterQuit: persistent)
        await session.finishLoading()
        if !persistent { _ = session.restore(recent) }
        let copyDate = try #require(session.history.clips.first?.date)
        await session.importPreviousHistory()
        #expect(!session.canImportHistory && !vault.hasPreviousHistory)
        #expect(session.history.clips.map(\.id) == (persistent ? [recent.id, previous.id, image.id] : [recent.id, image.id]))
        #expect(session.history.clips.first?.date == copyDate)
        session.shutdown()
        let disk = try ClipVault(folder: current).load()
        #expect(disk.map(\.id) == (persistent ? [recent.id, previous.id, image.id] : [image.id]))
        let pin = try #require(disk.last)
        #expect(pin.pinned && pin.recognizedText == "sample OCR" && pin.source == source)
        guard case .image(let picture) = pin.content else { Issue.record("Missing image"); return }
        #expect(picture.png == png && picture.filename == "sample.png")
        for (file, bytes) in originals { #expect(try Data(contentsOf: file) == bytes) }
    }
}
