import AppKit
import Testing
@testable import ClipRoll

@MainActor struct UpdateTests {
    @Test func restartRestoresLatestPendingCaptureAndRespectsOptOut() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "ClipRoll.Update.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        defer {
            try? FileManager.default.removeItem(at: folder)
            board.releaseGlobally()
            prefs.removePersistentDomain(forName: suite)
        }
        func session() async -> Clipboard {
            let clipboard = Clipboard(board: board, defaults: prefs, vault: ClipVault(folder: folder), frontmost: { "test.editor" })
            clipboard.start()
            await clipboard.finishLoading()
            return clipboard
        }
        HistoryLimits(persistent: false).save(to: prefs)
        let first = await session()
        let item = Clip(text: "generated entry")
        _ = first.restore(item)
        #expect(await first.prepareForUpdate() == false)
        #expect(first.history.clips.count == 1)
        first.apply(HistoryLimits(minutes: 60, persistent: true))
        first.togglePause()
        #expect(await first.prepareForUpdate() == false)
        first.togglePause()
        first.toggleQueue(item)
        #expect(await first.prepareForUpdate() == false)
        first.clearQueue()
        board.clearContents()
        board.setString("last copy before update", forType: .string)
        first.poll()
        #expect(await first.prepareForUpdate())
        first.shutdown()
        let second = await session()
        defer { second.shutdown() }
        #expect(second.history.limits == HistoryLimits(minutes: 60, persistent: true))
        #expect(second.history.clips.map(\.title) == ["last copy before update", "generated entry"])
        second.apply(HistoryLimits(persistent: false))
        #expect(await second.prepareForUpdate() == false)
        second.togglePin(item)
        second.clear()
        #expect(await second.prepareForUpdate())
        #expect(try ClipVault(folder: folder).load().map(\.id) == [item.id])
    }

    @Test func normalQuitRetainsPendingImageAndLastCopyWithoutUpdateHandshake() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "ClipRoll.Quit.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        defer {
            try? FileManager.default.removeItem(at: folder)
            board.releaseGlobally()
            prefs.removePersistentDomain(forName: suite)
        }
        func session() -> Clipboard {
            Clipboard(board: board, defaults: prefs, vault: ClipVault(folder: folder), frontmost: { "test.editor" })
        }
        let first = session()
        let welcome = PanelState(clipboard: first, hasShortcut: false, close: {})
        #expect(welcome.settings.draft.persistent)
        first.start(keepAfterQuit: welcome.settings.draft.persistent)
        await first.finishLoading()
        #expect(prefs.bool(forKey: "historyEnabled"))
        let original = Clip(text: "Generated note")
        #expect(first.restore(original))
        welcome.endSession()
        let reopened = PanelState(clipboard: first, hasShortcut: false, close: {})
        #expect(reopened.results.map(\.id) == [original.id])

        let pixels = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 10,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(pixels.representation(using: .png, properties: [:]))
        let image = Clip(image: try Picture(data: png))
        let last = Clip(text: "Last copy before quit")
        board.clearContents()
        board.setData(png, forType: .png)
        first.poll()
        board.clearContents()
        board.setString(last.title, forType: .string)
        let revision = board.changeCount
        first.shutdown() // No yield, OCR wait, manual flush or installer check.

        let second = session()
        second.start()
        await second.finishLoading()
        #expect(second.storageError == nil && second.history.limits.persistent)
        #expect(second.history.clips.map(\.id) == [last.id, image.id, original.id])
        #expect(board.changeCount == revision)
        second.setIgnored("ignored.app", ignored: true)
        board.clearContents()
        board.setString("Ignored", forType: .string)
        board.setString("ignored.app", forType: .init("org.nspasteboard.source"))
        second.shutdown()
        let third = session()
        third.start()
        await third.finishLoading()
        #expect(third.history.clips.map(\.id) == [last.id, image.id, original.id])
        third.togglePause()
        board.clearContents()
        board.setString("While paused", forType: .string)
        third.shutdown()
        #expect(try ClipVault(folder: folder).load().map(\.id) == [last.id, image.id, original.id])
    }

    @Test func firstRunOptOutAndLegacyPreferencesStayPrivate() async throws {
        let suite = "ClipRoll.Preferences.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            prefs.removePersistentDomain(forName: suite)
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: folder)
        }
        let vault = ClipVault(folder: folder)
        let clipboard = Clipboard(board: board, defaults: prefs, vault: vault)
        clipboard.start(keepAfterQuit: false)
        await clipboard.finishLoading()
        #expect(clipboard.storageError == nil)
        #expect(clipboard.restore(Clip(text: "Memory only")))
        clipboard.shutdown()
        #expect(!HistoryLimits.load(from: prefs).persistent)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        prefs.set(["count": 50], forKey: "historyLimits")
        #expect(!HistoryLimits.load(from: prefs).persistent)
        prefs.set(["persistent": 1, "minutes": "invalid"], forKey: "historyLimits")
        #expect(HistoryLimits.load(from: prefs).persistent)
    }

    @Test func brokenArchivePreventsRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let board = NSPasteboard.withUniqueName()
        let clipboard = Clipboard(board: board, vault: ClipVault(folder: folder))
        defer { clipboard.shutdown(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        clipboard.start()
        await clipboard.finishLoading()
        clipboard.apply(HistoryLimits(persistent: true))
        _ = clipboard.restore(Clip(text: "local fixture"))
        clipboard.flush()
        let file = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == "clip" })
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        #expect(await clipboard.prepareForUpdate() == false)
        #expect(clipboard.storageError != nil)
        #expect(clipboard.history.clips.first?.title == "local fixture")
    }
}
