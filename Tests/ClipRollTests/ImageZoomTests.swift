import AppKit
import Carbon.HIToolbox
import Testing
@testable import ClipRoll

@MainActor struct ImageZoomTests {
    private let viewport = CGRect(x: 0, y: 0, width: 320, height: 240)

    @Test func zoomKeepsTheInspectedPixelUnderThePointer() {
        let zoom = ImageZoom()
        zoom.layout(pixels: CGSize(width: 1280, height: 960), in: viewport)
        #expect(zoom.actualPixels(displayScale: 1) == 4)
        #expect(zoom.actualPixels(displayScale: 2) == 2)
        let point = CGPoint(x: 80, y: 180)
        for factor: CGFloat in [2, 3.25, 4, 1.5, 1] {
            zoom.set(factor, at: point)
            #expect((point.x - zoom.frame.minX) / zoom.frame.width == 0.25)
            #expect((point.y - zoom.frame.minY) / zoom.frame.height == 0.75)
        }
        #expect(zoom.frame == viewport)
        #expect(!zoom.zoomed)
    }

    @Test func panStopsAtEdgesAndReversesImmediately() {
        let zoom = ImageZoom()
        zoom.layout(pixels: viewport.size, in: viewport)
        zoom.set(2)
        zoom.pan(dx: 10_000, dy: -10_000)
        #expect(zoom.frame.minX == 0 && zoom.frame.maxY == 240)
        zoom.pan(dx: -0.5, dy: 1.5)
        #expect(zoom.frame.minX == -0.5 && zoom.frame.maxY == 241.5)
        zoom.pan(dx: -10_000, dy: 10_000)
        #expect(zoom.frame.maxX == 320 && zoom.frame.minY == 0)
        zoom.set(0.2)
        zoom.pan(dx: 100, dy: -60)
        #expect(zoom.frame == viewport && !zoom.zoomed)
    }

    @Test func letterboxingTinyAndPanoramicImages() {
        let landscape = ImageZoom()
        landscape.layout(pixels: CGSize(width: 32_768, height: 1_024), in: viewport)
        landscape.set(2)
        landscape.pan(dx: -25, dy: 80)
        #expect(landscape.frame == CGRect(x: -185, y: 110, width: 640, height: 20))
        landscape.set(1_000)
        #expect(landscape.frame.width == 32_768)
        #expect(landscape.factor == landscape.maximum)
        let portrait = ImageZoom()
        portrait.layout(pixels: CGSize(width: 16, height: 64), in: viewport)
        portrait.set(2)
        portrait.pan(dx: 40, dy: 50)
        #expect(portrait.frame == CGRect(x: 100, y: -70, width: 120, height: 480))
        portrait.set(100)
        #expect(portrait.factor == 8)
    }

    @Test func resizingAndZoomStepsRetainTheCenterOfInterest() {
        let zoom = ImageZoom()
        zoom.layout(pixels: viewport.size, in: viewport)
        zoom.set(2.5)
        zoom.pan(dx: 100, dy: -75)
        zoom.layout(pixels: viewport.size, in: CGRect(x: 0, y: 0, width: 640, height: 480))
        #expect(zoom.frame.midX == 520 && zoom.frame.midY == 90)
        zoom.step(inward: true)
        #expect(zoom.factor == 4 && zoom.frame.midX == 640)
        zoom.step(inward: false)
        #expect(zoom.factor == 2 && zoom.frame.midX == 480)
        zoom.step(inward: false)
        #expect(zoom.factor == 1 && zoom.frame.midX == 320)
    }

    private func sample() throws -> ClipRoll.Picture {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 480,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        return try ClipRoll.Picture(data: #require(bitmap.representation(using: .png, properties: [:])))
    }

    @Test func canvasPansInsteadOfExportingAndOnlyDragsTheOriginalAtFit() throws {
        _ = NSApplication.shared
        let picture = try sample(), zoom = ImageZoom()
        let view = ImageCanvas(picture: picture, zoom: zoom)
        let panel = NSPanel(contentRect: viewport, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        defer { panel.contentView = nil }
        view.reduced = true
        view.image = try picture.render(maxSide: 80)
        view.layoutSubtreeIfNeeded()
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        }
        view.mouseDown(with: try mouse(.leftMouseDown, 120, 100, clicks: 2))
        #expect(zoom.frame == CGRect(x: -120, y: -100, width: 640, height: 480))
        view.mouseDown(with: try mouse(.leftMouseDown, 120, 100))
        view.mouseDragged(with: try mouse(.leftMouseDragged, 180, 135))
        #expect(zoom.frame == CGRect(x: -60, y: -65, width: 640, height: 480))
        zoom.set(1)
        #expect(view.drag(to: CGPoint(x: 200, y: 150)) == nil)
        view.mouseUp(with: try mouse(.leftMouseUp, 200, 150))
        view.mouseDown(with: try mouse(.leftMouseDown, 120, 100))
        #expect(view.drag(to: CGPoint(x: 121, y: 102)) == nil)
        let item = try #require(view.drag(to: CGPoint(x: 130, y: 110)))
        let writer = try #require(item.item as? NSPasteboardItem)
        #expect(writer.data(forType: .png) == picture.png)
        #expect(view.drag(to: CGPoint(x: 180, y: 130)) == nil)
    }

    // Exercise AppKit event handlers without sending input to other windows.
    private final class GestureEvent: NSEvent, @unchecked Sendable {
        var delta: CGFloat = 0
        var isScroll = false
        var command = false
        var ended = false
        override var type: NSEvent.EventType { isScroll ? .scrollWheel : .magnify }
        override var locationInWindow: NSPoint { CGPoint(x: 80, y: 120) }
        override var magnification: CGFloat { delta }
        override var phase: NSEvent.Phase { ended ? .ended : .changed }
        override var scrollingDeltaX: CGFloat { 0 }
        override var scrollingDeltaY: CGFloat { delta }
        override var hasPreciseScrollingDeltas: Bool { true }
        override var modifierFlags: NSEvent.ModifierFlags { command ? .command : [] }
        var coasting = false
        override var momentumPhase: NSEvent.Phase { coasting ? .changed : [] }
    }

    @Test func pinchAndCommandScrollShareAnAnchorAndNormalScrollPans() throws {
        _ = NSApplication.shared
        let zoom = ImageZoom()
        let view = try ImageCanvas(picture: sample(), zoom: zoom)
        let panel = NSPanel(contentRect: viewport, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = view
        defer { panel.contentView = nil }
        view.layoutSubtreeIfNeeded()
        let event = GestureEvent()
        event.delta = 0.5
        view.magnify(with: event)
        #expect(zoom.factor == 1.5 && zoom.frame.minX == -40)
        event.isScroll = true
        event.command = true
        event.delta = 160
        view.scrollWheel(with: event)
        #expect(zoom.factor == 3 && zoom.frame.minX == -160)
        event.command = false
        event.delta = 35
        event.coasting = true
        view.scrollWheel(with: event)
        #expect(zoom.frame.minY == -240 && zoom.factor == 3)
        event.coasting = false
        view.scrollWheel(with: event)
        #expect(zoom.frame.minY == -275 && zoom.factor == 3)
        event.isScroll = false
        event.ended = true
        event.delta = -0.66
        view.magnify(with: event)
        #expect(!zoom.zoomed && zoom.frame == viewport)
    }

    @Test func keyboardPanEscapeAndSessionBoundaries() throws {
        let board = NSPasteboard.withUniqueName()
        let clipboard = Clipboard(board: board)
        clipboard.start()
        defer { clipboard.shutdown(); board.releaseGlobally() }
        let panel = PanelState(clipboard: clipboard, hasShortcut: true, close: {})
        let clip = Clip(image: try sample())
        _ = clipboard.restore(Clip(text: "Another clip"))
        _ = clipboard.restore(clip)
        func key(_ keyCode: Int, _ flags: NSEvent.ModifierFlags = [], _ text: String = "") throws -> Bool {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: UInt16(keyCode)))
            return panel.handle(event)
        }
        #expect(try !key(kVK_ANSI_Equal, .command, "="))
        panel.preview(clip)
        panel.imageZoom.layout(pixels: CGSize(width: 1280, height: 960), in: viewport)
        #expect(try key(kVK_ANSI_1, .command, "1"))
        #expect(panel.imageZoom.factor == 4)
        #expect(try key(kVK_ANSI_0, .command, "0"))
        #expect(try key(kVK_ANSI_Equal, [.command, .shift], "+"))
        #expect(try key(kVK_RightArrow, .option))
        let panned = panel.imageZoom.frame
        #expect(panned.minX == -208 && panel.selection == clip.id)
        panel.openSettings(.about)
        #expect(try !key(kVK_ANSI_0, .command, "0"))
        #expect(try key(kVK_Escape))
        #expect(panel.previewing && panel.imageZoom.frame == panned)
        #expect(try key(kVK_ANSI_0, .command, "0"))
        #expect(!panel.imageZoom.zoomed)
        panel.imageZoom.set(4)
        #expect(try key(kVK_ANSI_Minus, .command, "-"))
        #expect(panel.imageZoom.factor == 2)
        #expect(try key(kVK_Escape))
        #expect(panel.previewing && !panel.imageZoom.zoomed)
        #expect(try key(kVK_Escape))
        #expect(!panel.previewing)
        panel.preview(clip)
        panel.imageZoom.set(2)
        panel.imageTool = .text
        #expect(!panel.imageZoom.zoomed)
        #expect(try !key(kVK_ANSI_Equal, .command, "="))
        panel.imageTool = .original
        panel.imageZoom.set(2)
        #expect(try key(kVK_RightArrow))
        #expect(panel.previewing && panel.selection != clip.id && !panel.imageZoom.zoomed)
        #expect(try !key(kVK_ANSI_Equal, .command, "="))
    }
}
