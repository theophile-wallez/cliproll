import AppKit
import Carbon.HIToolbox
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClipRoll

@MainActor struct FeatureTests {
    private func picture() throws -> ClipRoll.Picture {
        let pixels = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 240,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: pixels))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 960, height: 240).fill()
        ("SUMMER GARDEN" as NSString).draw(at: NSPoint(x: 56, y: 74), withAttributes: [
            .font: NSFont.systemFont(ofSize: 84, weight: .bold), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
        return try ClipRoll.Picture(data: #require(pixels.representation(using: .png, properties: [:])), filename: "example.png")
    }

    private func keyEvent(_ code: Int, _ flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: UInt16(code)))
    }

    @Test func localPinsRestartOptInAndRetention() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "ClipRoll.Tests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        defer {
            try? FileManager.default.removeItem(at: folder)
            prefs.removePersistentDomain(forName: suite)
            board.releaseGlobally()
        }
        func archive() -> ClipVault { ClipVault(folder: folder) }
        func session() async -> Clipboard {
            let clipboard = Clipboard(board: board, defaults: prefs, vault: archive())
            clipboard.start()
            await clipboard.finishLoading()
            return clipboard
        }
        HistoryLimits(persistent: false).save(to: prefs)
        let first = await session()
        let image = try Clip(image: picture())
        var text = Clip(text: "synthetic specimen 6428")
        text.source = ClipSource(bundleID: "sample.fixture", name: "Synthetic Editor")
        #expect(first.restore(image))
        #expect(first.restore(text))
        first.flush()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        first.togglePin(text)
        first.togglePin(image)
        #expect(first.restore(Clip(text: "session only")))
        first.shutdown()
        #expect(first.storageError == nil)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "clip" }
        #expect(files.count == 2)
        let permissions = try FileManager.default.attributesOfItem(atPath: folder.path)
        #expect(permissions[.posixPermissions] as? Int == 0o700)
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        for file in files {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect(attributes[.posixPermissions] as? Int == 0o600)
            #expect(!file.lastPathComponent.contains(text.title))
        }
        let second = await session()
        #expect(Set(second.history.clips.map(\.id)) == [image.id, text.id])
        #expect(second.history.pins.count == 2)
        #expect(second.history.clips.first(where: { $0.id == text.id })?.source == text.source)
        #expect(second.restore(text))
        #expect(second.history.pins.count == 2)
        second.apply(HistoryLimits(minutes: 15, persistent: true))
        #expect(second.restore(Clip(text: "expired"), now: Date().addingTimeInterval(-901)))
        #expect(second.restore(Clip(text: "temporary")))
        second.shutdown()
        let third = await session()
        #expect(third.history.limits.persistent)
        #expect(third.history.clips.count == 3)
        #expect(third.history.clips.first?.title == "temporary")
        third.apply(HistoryLimits(persistent: false))
        third.flush()
        #expect(try archive().load().count == 2)
        #expect(third.history.clips.count == 3)
        third.clear()
        #expect(third.history.clips.count == 2)
        third.togglePin(text)
        third.shutdown()
        #expect(try archive().load().map(\.id) == [image.id])
    }

    @Test func unreadableArchiveIsNotReplacedAndFailedOptInDoesNotStick() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let board = NSPasteboard.withUniqueName()
        defer { try? FileManager.default.removeItem(at: folder); board.releaseGlobally() }
        let vault = ClipVault(folder: folder)
        try vault.prepare()
        vault.save([Clip(text: "generated sample")]) { Issue.record("Could not write fixture") }
        vault.flush()
        let file = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.pathExtension == "clip" })
        var bytes = try Data(contentsOf: file)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: file)
        let suite = "ClipRoll.Tests.\(UUID())"
        let prefs = try #require(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        HistoryLimits(persistent: false).save(to: prefs)
        let session = Clipboard(board: board, defaults: prefs, vault: ClipVault(folder: folder))
        session.start()
        await session.finishLoading()
        #expect(session.storageError != nil)
        #expect(session.history.clips.isEmpty)
        let item = Clip(text: "new entry")
        #expect(session.restore(item))
        session.togglePin(item)
        session.apply(HistoryLimits(persistent: true))
        #expect(!session.history.limits.persistent && session.history.pins.isEmpty)
        session.clear()
        session.shutdown()
        #expect(try Data(contentsOf: file) == bytes)
        let blocked = Clipboard(board: board, defaults: prefs, vault: ClipVault(folder: file.appending(path: "blocked")))
        blocked.apply(HistoryLimits(persistent: true))
        #expect(!blocked.history.limits.persistent && blocked.storageError != nil)
    }

    @Test func pinsHaveAnIndependentLimitAndSurviveClearing() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        clipboard.apply(HistoryLimits(count: 1, minutes: 15))
        for i in 0...100 {
            let item = Clip(text: "pin \(i)")
            _ = clipboard.restore(item)
            clipboard.togglePin(item)
        }
        #expect(clipboard.notice != nil)
        #expect(clipboard.history.pins.count == 100)
        clipboard.expire(now: .distantFuture)
        clipboard.clear()
        #expect(clipboard.history.clips.count == 100)
        #expect(clipboard.history.clips.last?.title == "pin 0")
    }

    @Test func queueFollowsSelectionNotRecencyAndPrunesMissingItems() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        clipboard.apply(HistoryLimits(minutes: 15))
        let picture = try picture()
        let a = Clip(text: "a"), b = Clip(text: "b"), c = Clip(image: picture)
        let now = Date()
        _ = clipboard.restore(a, now: now.addingTimeInterval(-800))
        _ = clipboard.restore(b, now: now)
        _ = clipboard.restore(c, now: now)
        for item in [b, c, b, a, b] { clipboard.toggleQueue(item) }
        #expect(clipboard.queue == [c.id, a.id, b.id])
        clipboard.expire(now: now.addingTimeInterval(101))
        #expect(clipboard.queue == [c.id, b.id])
        #expect(!clipboard.copyNext(expected: a.id))
        #expect(clipboard.copyNext(expected: c.id))
        #expect(board.data(forType: .png) == picture.png)
        #expect(clipboard.copyNext())
        #expect(board.string(forType: .string) == "b")
        #expect(!clipboard.copyNext())
        clipboard.toggleQueue(c)
        clipboard.remove(c)
        #expect(clipboard.queue.isEmpty)
        clipboard.toggleQueue(b)
        clipboard.clear()
        #expect(!clipboard.copyNext())
    }

    @Test func sourceAndContextActionsStayLocalUntilChosen() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board, frontmost: { "sample.other" })
        var feedback = 0
        clipboard.onCopy = { feedback += 1 }
        board.clearContents()
        board.setString("https://example.org/abc", forType: .string)
        board.setString("com.apple.finder", forType: .init("org.nspasteboard.source"))
        clipboard.poll()
        await clipboard.finishCapture()
        let clip = try #require(clipboard.history.clips.first)
        #expect(clip.source?.bundleID == "com.apple.finder")
        let name = try #require(clip.source?.name)
        #expect(!name.isEmpty && clip.matches(name))
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let action = try #require(clip.kind.actions(for: clip.title).last)
        panel.perform(action, for: clip)
        #expect(board.string(forType: .string) == "example.org")
        clipboard.poll()
        await clipboard.finishCapture()
        #expect(feedback == 2 && clipboard.history.clips.count == 1)
    }

    @Test func onDeviceTextSearchEditAndRemoval() async throws {
        let board = NSPasteboard.withUniqueName()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let clipboard = Clipboard(board: board, vault: ClipVault(folder: folder), recognizesImages: true)
        clipboard.start()
        await clipboard.finishLoading()
        defer { clipboard.shutdown(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        panel.query = "garden"
        let image = try Clip(image: picture())
        _ = clipboard.restore(image)
        clipboard.togglePin(image)
        clipboard.flush()
        #expect(panel.results.isEmpty)
        await clipboard.finishIndexing()
        let result = try #require(panel.results.first)
        #expect(result.id == image.id)
        clipboard.flush()
        let restored = try ClipVault(folder: folder).load()
        #expect(restored.first?.recognizedText == result.recognizedText)
        clipboard.togglePin(image)
        panel.preview(result, tool: .text)
        panel.draftText = "Edited text"
        #expect(try !panel.handle(keyEvent(kVK_Space, [])))
        #expect(try !panel.handle(keyEvent(kVK_Return, [])))
        #expect(try !panel.handle(keyEvent(kVK_Delete)))
        #expect(try panel.handle(keyEvent(kVK_Return)))
        #expect(board.string(forType: .string) == "Edited text")
        _ = clipboard.restore(image)
        #expect(panel.current?.recognizedText == result.recognizedText)
        clipboard.clear()
        #expect(panel.draftText == nil && !panel.previewing)
        _ = clipboard.restore(image)
        clipboard.remove(image)
        await clipboard.finishIndexing()
        #expect(clipboard.history.clips.isEmpty)
    }

    @Test func shortcutsPinFilterAndLayout() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        clipboard.start()
        defer { clipboard.shutdown() }
        var closes = 0
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: { closes += 1 })
        for i in 1...9 { _ = clipboard.restore(Clip(text: "entry \(i)")) }
        _ = clipboard.restore(Clip(text: "other"))
        panel.query = "entry"
        #expect(try panel.handle(keyEvent(kVK_ANSI_9)))
        #expect(board.string(forType: .string) == "entry 1")
        #expect(closes == 1)
        panel.floating = true
        #expect(try panel.handle(keyEvent(kVK_ANSI_1)))
        #expect(closes == 1)
        #expect(try panel.handle(keyEvent(kVK_ANSI_P)))
        panel.pinsOnly = true
        #expect(panel.results.map(\.title) == ["entry 1"])
        #expect(try panel.handle(keyEvent(kVK_Return)))
        #expect(clipboard.queue == [Clip(text: "entry 1").id])
        panel.layout = .gallery
        #expect(panel.filter == .images && panel.columns == 3)
        panel.layout = .compact
        #expect(panel.columns == 1)
        panel.layout = .standard
        #expect(panel.columns == 2)
    }

    @Test func outputRepresentationsCancellationAndDrag() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let picture = try picture()
        let clip = Clip(image: picture)
        _ = clipboard.restore(clip)
        panel.preview(clip, tool: .convert)
        panel.longestEdge = "0"
        #expect(panel.edge(for: picture) == nil)
        panel.longestEdge = "160"
        for format in OutputFormat.allCases {
            panel.format = format
            panel.convert()
            await panel.finishConversion()
            let bytes = try #require(board.data(forType: .init(format.type.identifier)))
            let source = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == format.type.identifier)
            #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 160)
            #expect(clipboard.history.clips.map(\.id) == [clip.id])
        }
        panel.convert()
        board.clearContents()
        board.setString("new copy", forType: .string)
        await panel.finishConversion()
        #expect(board.string(forType: .string) == "new copy")
        #expect(clipboard.notice != nil)
        panel.convert()
        panel.previewing = false
        #expect(!panel.converting)
        let provider = picture.dragProvider()
        let data = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, _ in continuation.resume(returning: data) }
        }
        #expect(data == picture.png)
        #expect(board.string(forType: .string) == "new copy")
    }

    @Test func thumbnailHandoffAndHoverBounds() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let picture = try picture()
        let clip = Clip(image: picture)
        let raster = try picture.render(maxSide: 180)
        _ = clipboard.restore(clip)
        var showing: Clip.ID?
        panel.onHoverImage = { item, _ in showing = item?.id }
        panel.hovered = clip.id
        panel.setThumbnail(raster, for: clip.id)
        #expect(showing == clip.id)
        panel.preview(clip)
        panel.releaseThumbnail(raster, for: clip.id)
        #expect(panel.seed === raster && showing == nil)
        panel.previewing = false
        #expect(panel.seed == nil)
        let screen = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        for x in [-1200, -740, -402] {
            let anchor = CGRect(x: x, y: 0, width: 402, height: 512)
            let frame = try #require(HoverPreview.frame(for: picture.pixelSize, beside: anchor, within: screen, pointerY: 799))
            #expect(screen.contains(frame) && !anchor.intersects(frame))
        }
    }
}
