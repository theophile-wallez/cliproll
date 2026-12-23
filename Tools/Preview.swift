// Offscreen QA: use only a private pasteboard and generated samples, never the system clipboard.
import AppKit
import SwiftUI

@main @MainActor
struct Preview {
    static func main() throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(board: board)
        let state = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let panel = HistoryPanel(state: state)
        try render(panel, "welcome")
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appending(path: "History-v1")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data().write(to: legacy.appending(path: "sample.clip"))
        let vault = ClipVault(folder: root.appending(path: "History-v2"), legacyFolder: legacy) {
            throw ClipVault.Failure.unavailable
        }
        let upgrade = Clipboard(board: board, vault: vault)
        upgrade.start()
        let deadline = Date().addingTimeInterval(5)
        while upgrade.loading && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        guard upgrade.canImportHistory else { throw ClipVault.Failure.unavailable }
        let upgrading = PanelState(clipboard: upgrade, hasShortcut: true, close: {})
        upgrading.openSettings(.history, animated: false)
        for dark in [false, true] { try render(HistoryPanel(state: upgrading), "settings-upgrade", dark: dark) }
        upgrade.shutdown()
        clipboard.start()
        try render(panel, "empty", dark: true)
        let settings = state.settings
        settings.loaded = true
        settings.merge(["Calendar", "Mail", "Notes", "Preview", "Reminders", "TextEdit"].map {
            ApplicationInfo(id: "sample." + $0, name: $0, url: URL(fileURLWithPath: "/System/Applications/\($0).app"))
        })
        clipboard.setIgnored("sample.Mail", ignored: true)
        for layout in PanelLayout.allCases {
            state.layout = layout
            for page in SettingsPage.allCases {
                state.openSettings(page, animated: false)
                for dark in [false, true] {
                    try render(panel, "settings-\(layout.rawValue)-\(page.rawValue)", dark: dark)
                }
                state.closeSettings(animated: false)
            }
        }
        state.layout = .compact
        state.filter = .all
        clipboard.apply(HistoryLimits(persistent: true))
        for index in 1...30 { _ = clipboard.restore(Clip(text: "Generated sample \(index)")) }
        state.openSettings(.history, animated: false)
        settings.draft = HistoryLimits(count: 25, persistent: false)
        try render(panel, "settings-tightened-limits", dark: true)
        state.closeSettings(animated: false)
        try render(panel, "settings-discard")
        state.closeSettings(animated: false, discarding: true)
        clipboard.clear()
        state.layout = .standard
        let colors: [Color] = [.blue, .teal, .orange, .pink, .indigo, .purple]
        for (i, color) in colors.enumerated() {
            let picture = ZStack {
                LinearGradient(colors: [color, .white], startPoint: .bottomLeading, endPoint: .topTrailing)
                Circle().fill(.white.opacity(0.72)).frame(width: 94).offset(x: 60, y: -27)
                Artwork().frame(width: 320).offset(x: -45, y: 18)
            }.frame(width: CGFloat(360 + 42 * i), height: 300)
            let cg = ImageRenderer(content: picture).cgImage!
            let bytes = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
            var image = try Clip(image: Picture(data: bytes, filename: i == 5 ? "Blue hour.png" : nil))
            image.source = ClipSource(bundleID: "com.apple.Preview", name: "Preview")
            image.recognizedText = "Blue hour\nAn evening by the lake"
            _ = clipboard.restore(image)
            if i == 4 {
                var link = Clip(text: "https://www.apple.com/mac/")
                link.source = ClipSource(bundleID: "com.apple.Safari", name: "Safari")
                _ = clipboard.restore(link)
            }
            if i == 5 {
                clipboard.togglePin(image)
                var text = Clip(text: "Pick a landscape for the postcard")
                text.source = ClipSource(bundleID: "com.apple.Notes", name: "Notes")
                _ = clipboard.restore(text)
            }
        }
        for dark in [false, true] {
            state.previewing = false
            state.filter = .all
            try render(panel, "history", dark: dark)
            state.filter = .images
            try render(panel, "images", dark: dark)
            state.preview(state.results[0])
            try render(panel, "preview", dark: dark)
            state.imageZoom.set(2)
            state.imageZoom.pan(dx: 60, dy: -10)
            try render(panel, "preview-panned", dark: dark)
            state.imageTool = .text
            try render(panel, "extract", dark: dark)
            state.imageTool = .convert
            state.format = .webP
            state.longestEdge = "320"
            try render(panel, "convert", dark: dark)
            state.previewing = false
            state.layout = .gallery
            try render(panel, "expanded", dark: dark)
            state.layout = .compact
            state.filter = .all
            clipboard.toggleQueue(state.results[2])
            clipboard.toggleQueue(state.results[1])
            clipboard.nextShortcutAvailable = true
            try render(panel, "compact", dark: dark)
            clipboard.clearQueue()
            state.layout = .standard
            let glyphs = HStack(spacing: 12) {
                Image(nsImage: Mark.menuBarImage(paused: false, copied: true))
                Image(nsImage: Mark.menuBarImage(paused: false))
                Image(nsImage: Mark.menuBarImage(paused: true))
            }.padding(8)
            try render(glyphs, "menu", dark: dark)
        }
    }

    static func render(_ view: some View, _ name: String, dark: Bool = false) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: AnyView(view.background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, dark ? .dark : .light)))
        defer { host.rootView = AnyView(EmptyView()) }
        host.appearance = appearance
        let window = NSPanel(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderFront(nil)
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let output = URL(fileURLWithPath: ".build/\(name)-\(dark ? "dark" : "light").png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: output)
        print(output.lastPathComponent, bitmap.pixelsWide, bitmap.pixelsHigh)
    }
}
