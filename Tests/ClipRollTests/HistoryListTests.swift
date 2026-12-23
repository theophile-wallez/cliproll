import AppKit
import SwiftUI
import Testing
@testable import ClipRoll

@MainActor struct HistoryListTests {
    // Swapping entire scroll views creates a second copy of every common row
    // during the transition. Also verify the old scroll offset doesn't leak.
    @Test(arguments: [PanelLayout.standard, .compact])
    func listFiltersReuseOneSurfaceAndReturnToTheFirstResult(layout: PanelLayout) async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        let clipboard = Clipboard(board: board)
        defer { clipboard.shutdown(); board.releaseGlobally() }
        let pixels = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(pixels.representation(using: .png, properties: [:]))
        for i in 1...40 { _ = clipboard.restore(Clip(text: "Note \(i)")) }
        _ = try clipboard.restore(Clip(image: ClipRoll.Picture(data: png)))
        _ = clipboard.restore(Clip(text: "Shared first row"))
        let state = PanelState(clipboard: clipboard, hasShortcut: false, close: {})
        state.layout = layout
        state.filter = .text
        let host = NSHostingView(rootView: HistoryList(state: state))
        let window = NSPanel(contentRect: CGRect(origin: .zero, size: layout.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -5000, y: -5000))
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil }
        func scrollViews(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap { scrollViews($0) }
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let original = try #require(scrollViews(host).first)
        original.contentView.scroll(to: CGPoint(x: 0, y: 1_000))
        original.reflectScrolledClipView(original.contentView)
        try await Task.sleep(for: .milliseconds(100))
        #expect(original.contentView.bounds.minY > 0)
        for tab in [Filter.all, .text, .all] {
            state.chooseTab(tab, fromPointer: true)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
            #expect(scrollViews(host) == [original])
        }
        try await Task.sleep(for: .milliseconds(220))
        #expect(scrollViews(host) == [original])
        #expect(original.contentView.bounds.minY == 0)
        #expect(state.current?.title == "Shared first row")

        state.move(30)
        try await Task.sleep(for: .milliseconds(100))
        #expect(original.contentView.bounds.minY > 0)
        state.chooseTab(.text, fromPointer: true)
        try await Task.sleep(for: .milliseconds(220))
        #expect(original.contentView.bounds.minY == 0)
        #expect(state.current?.title == "Shared first row")
    }
}
