import AppKit
import Testing
@testable import ClipRoll

@MainActor
struct SettingsTests {
    @Test func savingLimitsPreviewsEvictionsAndOnlyPersistsPreferences() throws {
        let suite = "ClipRoll.Tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let board = NSPasteboard.withUniqueName()
        defer { defaults.removePersistentDomain(forName: suite); board.releaseGlobally() }
        let clipboard = Clipboard(board: board, defaults: defaults)
        let start = Date()
        #expect(clipboard.history.limits == HistoryLimits(count: 250, minutes: 1440, mebibytes: 128))
        for i in 1...30 { _ = clipboard.restore(Clip(text: "entry \(i)"), now: start) }
        let draft = HistoryLimits(count: 25, minutes: 60, mebibytes: 64)
        #expect(clipboard.history.removalCount(for: draft, now: start) == 5)
        #expect(clipboard.history.clips.count == 30)
        clipboard.apply(draft, now: start)
        #expect(clipboard.history.clips.last?.title == "entry 6")
        clipboard.setIgnored("sample.editor", ignored: true)
        let reopened = Clipboard(board: board, defaults: defaults)
        #expect(reopened.history.clips.isEmpty)
        #expect(reopened.history.limits == draft)
        #expect(reopened.ignoredApps == ["sample.editor"])
        #expect(Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? []) == ["ignoredApps", "historyLimits"])
        defaults.set(["count": -10, "minutes": -1, "mebibytes": 0], forKey: "historyLimits")
        #expect(HistoryLimits.load(from: defaults) == HistoryLimits())
    }

    @Test func expiryWhilePausedDoesNotReplacePreviewOrClipboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let start = Date()
        clipboard.apply(HistoryLimits(minutes: 15), now: start)
        _ = clipboard.restore(Clip(text: "older"), now: start)
        let older = try #require(panel.current)
        _ = clipboard.restore(Clip(text: "newer"), now: start.addingTimeInterval(60))
        panel.preview(older)
        panel.imageZoom.set(2)
        clipboard.togglePause()
        clipboard.poll(now: start.addingTimeInterval(899))
        #expect(panel.current?.title == "older" && panel.previewing)
        clipboard.poll(now: start.addingTimeInterval(900))
        #expect(panel.results.map(\.title) == ["newer"])
        #expect(!panel.previewing && !panel.imageZoom.zoomed)
        panel.select(older)
        #expect(board.string(forType: .string) == "newer")
        clipboard.poll(now: start.addingTimeInterval(960))
        #expect(clipboard.history.clips.isEmpty && clipboard.history.bytes == 0)
        #expect(board.string(forType: .string) == "newer")
    }

    @Test func recopyRefreshesLifetimeAndUntilQuitDisablesExpiry() {
        let start = Date()
        var history = History(limits: HistoryLimits(minutes: 15))
        var clip = Clip(text: "copied twice")
        clip.date = start
        history.insert(clip, now: start)
        clip.date = start.addingTimeInterval(600)
        history.insert(clip, now: clip.date)
        history.prune(now: start.addingTimeInterval(900))
        #expect(history.clips.count == 1)
        #expect(history.nextExpiry == start.addingTimeInterval(1500))
        history.apply(HistoryLimits(minutes: 0), now: start.addingTimeInterval(900))
        #expect(history.nextExpiry == nil)
        history.prune(now: start.addingTimeInterval(86400))
        #expect(history.clips.count == 1)
        history.apply(HistoryLimits(minutes: 60), now: start.addingTimeInterval(86400))
        #expect(history.clips.isEmpty)
    }

    @Test func ignoredSourcesAreSkippedAcrossQuickSwitchesAndUnchecking() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var app = "sample.notes"
        let clipboard = Clipboard(board: board, frontmost: { app })
        let ignored = "sample.ignored"
        clipboard.setIgnored(ignored, ignored: true)
        func activate(_ id: String) { app = id; clipboard.foregroundChanged(to: id) }
        func put(_ value: String) {
            board.clearContents()
            board.setString(value, forType: .string)
        }
        activate(ignored)
        put("before a quick switch")
        activate("sample.notes")
        clipboard.poll()
        await clipboard.finishCapture()
        put("background producer")
        board.setString(ignored, forType: .init("org.nspasteboard.source"))
        clipboard.poll()
        await clipboard.finishCapture()
        activate(ignored)
        put("excluded")
        clipboard.poll()
        await clipboard.finishCapture()
        put("unchecked before the next sample")
        clipboard.setIgnored(ignored, ignored: false)
        clipboard.poll()
        await clipboard.finishCapture()
        #expect(clipboard.history.clips.isEmpty)
        put("new copy")
        clipboard.poll()
        await clipboard.finishCapture()
        #expect(clipboard.history.clips.map(\.title) == ["new copy"])
        put("outstanding")
        clipboard.poll()
        clipboard.setIgnored(ignored, ignored: true)
        await Task.yield()
        #expect(clipboard.history.clips.map(\.title) == ["new copy"])
    }

    @Test(arguments: [
        ("", "MediaHelper"), (" \t\n", "MediaHelper"), ("\u{200e}", "MediaHelper"),
        ("\u{200b}\u{feff}", "MediaHelper"), ("\u{200f}موسيقى", "\u{200f}موسيقى"), ("👩‍💻", "👩‍💻"),
    ])
    func appPickerRejectsInvisibleNamesWithoutStrippingRealText(display: String, expected: String) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("MediaHelper.app")
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = "test.cliproll.\(UUID().uuidString)"
        let metadata = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleDisplayName": display]
        let plist = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        let app = try #require(ApplicationInfo.application(at: url))
        #expect(app.id == id)
        #expect(app.name == expected)
    }

    @Test func previouslySavedInvisibleSourceIsReadableAndSearchable() {
        var clip = Clip(text: "sample")
        clip.source = ClipSource(bundleID: "sample.player", name: "\u{200e}")
        #expect(clip.source?.displayName == "sample.player")
        #expect(clip.matches("player"))
    }

    @Test func appPickerSearchAndUnavailableEntries() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        clipboard.setIgnored("sample.removed", ignored: true)
        let settings = SettingsModel(clipboard: clipboard, page: .ignored, hasShortcut: true)
        let item = ApplicationInfo(id: "sample.editor", name: "Drafts", url: nil)
        settings.merge([item, item])
        #expect(settings.matches.count == 2)
        settings.query = "DRAFT"
        #expect(settings.matches.map(\.id) == ["sample.editor"])
        settings.query = "removed"
        #expect(settings.matches.map(\.id) == ["sample.removed"])
    }

    @Test func spacePreviewSurvivesAnUnchangedSearchBinding() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        clipboard.start()
        let state = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        _ = clipboard.restore(Clip(text: "older"))
        _ = clipboard.restore(Clip(text: "newer"))
        state.move(1)
        let space = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        #expect(state.handle(space))
        state.query = "" // A resigning TextField can commit its value a second time.
        #expect(state.previewing && state.current?.title == "older")
        #expect(state.handle(space))
        #expect(!state.previewing && state.current?.title == "older")
    }

    private func event(_ code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
    }

    @Test(arguments: PanelLayout.allCases) func settingsRoundTrip(layout: PanelLayout) throws {
        let board = NSPasteboard.withUniqueName()
        let clipboard = Clipboard(board: board)
        clipboard.start()
        defer { clipboard.shutdown(); board.releaseGlobally() }
        let older = Clip(text: "note one")
        _ = clipboard.restore(older)
        _ = clipboard.restore(Clip(text: "note two"))
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: { Issue.record("Closed the panel") })
        panel.layout = layout
        panel.floating = true
        panel.query = "note"
        if layout != .gallery { panel.filter = .text; panel.move(1) }
        let selection = panel.selection, filter = panel.filter
        panel.hovered = older.id
        panel.openSettings(.about)
        #expect(panel.settingsVisible && panel.settings.page == .about && panel.animateSettings)
        #expect(panel.hovered == nil)
        let revision = board.changeCount
        for code: UInt16 in [36, 49, 123, 124, 125, 126] { #expect(try !panel.handle(event(code))) }
        for code: UInt16 in [18, 35, 36, 51, 16] { #expect(try !panel.handle(event(code, modifiers: .command))) }
        #expect(board.changeCount == revision && clipboard.history.clips.count == 2)
        #expect(clipboard.history.pins.isEmpty && clipboard.queue.isEmpty)
        #expect(try panel.handle(event(3, modifiers: .command)))
        #expect(panel.settings.page == .ignored)
        panel.settings.query = "fixture"
        #expect(try panel.handle(event(53)))
        #expect(panel.settings.query.isEmpty && panel.settingsVisible)
        #expect(try panel.handle(event(53)))
        #expect(!panel.settingsVisible && !panel.previewing && panel.floating)
        #expect(panel.layout == layout && panel.selection == selection && panel.filter == filter && panel.query == "note")
    }

    @Test func draftProtectionAndInlineSave() throws {
        let board = NSPasteboard.withUniqueName()
        let clipboard = Clipboard(board: board)
        clipboard.start()
        defer { clipboard.shutdown(); board.releaseGlobally() }
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: { Issue.record("Closed the panel") })
        for i in 1...30 { _ = clipboard.restore(Clip(text: "item \(i)")) }
        panel.openSettings(.history)
        let settings = panel.settings
        settings.draft.count = 25
        settings.choosePage(.ignored, fromPointer: true)
        #expect(settings.direction == 1 && settings.removals == 5)
        panel.closeSettings()
        #expect(panel.settingsVisible && settings.confirmDiscard && panel.results.count == 30)
        #expect(panel.unsavedLimits?.count == 25)
        #expect(try panel.handle(event(53)))
        #expect(!settings.confirmDiscard && settings.hasChanges)
        settings.choosePage(.history, fromPointer: true)
        #expect(settings.direction == -1 && settings.draft.count == 25)
        #expect(try panel.handle(event(1, modifiers: .command)))
        #expect(panel.results.count == 25 && !settings.hasChanges)
        settings.draft.minutes = 60
        panel.closeSettings(discarding: true)
        #expect(!panel.settingsVisible && clipboard.history.limits.minutes == 1440)
        panel.openSettings(.history)
        #expect(!settings.hasChanges && settings.draft.count == 25)
    }

    @Test func settingsCanReturnToAnOpenPreview() throws {
        let board = NSPasteboard.withUniqueName()
        let clipboard = Clipboard(board: board)
        clipboard.start()
        defer { clipboard.shutdown(); board.releaseGlobally() }
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let item = Clip(text: "sample")
        _ = clipboard.restore(item)
        panel.preview(item)
        #expect(try panel.handle(event(43, modifiers: .command)))
        #expect(panel.settingsVisible)
        panel.closeSettings()
        #expect(panel.previewing && panel.current?.id == item.id)
        panel.openSettings(.history)
        clipboard.remove(item)
        panel.closeSettings()
        #expect(!panel.previewing && panel.current == nil)
    }

    @Test func tabOrderAndSettingsShortcut() throws {
        #expect(Filter.allCases == [.all, .text, .images])
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        clipboard.start()
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43))
        #expect(panel.handle(event))
        #expect(panel.settingsVisible && panel.settings.page == .history)
        #expect(!panel.animateSettings)
        #expect(panel.handle(event))
        #expect(!panel.settingsVisible)
    }
}
