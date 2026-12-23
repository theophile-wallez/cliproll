import SwiftUI

struct ImagePreview: View {
    let picture: Picture
    let seed: CGImage?
    let zoom: ImageZoom
    @Environment(\.displayScale) private var displayScale
    @Environment(\.fadeTabs) private var reduced
    @StateObject private var raster = CellRaster()

    var body: some View {
        GeometryReader { geometry in
            let side = rasterSide(in: geometry.size)
            CanvasBridge(picture: picture, zoom: zoom, image: raster.image ?? seed, reduced: reduced)
                .task(id: side) {
                    if let image = raster.image {
                        let loaded = max(image.width, image.height)
                        // Don't thrash on either side of a pinch threshold.
                        if loaded == side || (zoom.zoomed && loaded > side && loaded <= 2 * side) { return }
                    }
                    await raster.load(picture, maxSide: side)
                }
                .onDisappear { raster.releaseImage() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Preview, \(picture.dimensions) pixels")
                .accessibilityHint(zoom.zoomed ? "Drag to pan. Double-click to fit." : "Double-click to zoom. Drag to export the original PNG.")
            if raster.failed && seed == nil {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.subtle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
            }
        }
    }

    // Decode in powers of two, not once per pinch event. Keep the previous
    // raster on screen until its replacement arrives, including on return to fit.
    private func rasterSide(in size: CGSize) -> Int {
        let source = max(picture.pixelSize.width, picture.pixelSize.height)
        let fit = min(size.width / picture.pixelSize.width, size.height / picture.pixelSize.height)
        let needed = max(1, source * fit * displayScale * zoom.factor)
        return Int(min(source, max(1024, pow(2, ceil(log2(needed))))))
    }
}

struct ZoomControls: View {
    let zoom: ImageZoom
    @Environment(\.fadeTabs) private var reduced

    var body: some View {
        HStack(spacing: 0) {
            Button { zoom.step(inward: false, animated: !reduced) } label: {
                symbol("minus")
            }.disabled(!zoom.zoomed).accessibilityLabel("Zoom out").help("Zoom out (⌘−)")
            Button { zoom.set(1, animated: !reduced) } label: {
                HStack(spacing: 3) {
                    if zoom.zoomed {
                        Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 10, weight: .semibold))
                        Text("\(zoom.factor, format: .number.precision(.fractionLength(0...1)))×")
                    } else { Text("Fit") }
                }
                .font(Theme.font(12, .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 54, height: 30).contentShape(Rectangle())
            }.disabled(!zoom.zoomed).accessibilityLabel("Fit image")
                .accessibilityValue("\(zoom.factor, format: .number.precision(.fractionLength(0...2))) times fit")
                .help("Fit image (⌘0)")
            Button { zoom.step(inward: true, animated: !reduced) } label: {
                symbol("plus")
            }.disabled(zoom.factor >= zoom.maximum).accessibilityLabel("Zoom in").help("Zoom in (⌘+)")
        }
        .buttonStyle(.plain).padding(.horizontal, 3).toolbarGlass().fixedSize()
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .medium))
            .frame(width: 30, height: 30).contentShape(Rectangle())
    }
}

private struct CanvasBridge: NSViewRepresentable {
    let picture: Picture
    let zoom: ImageZoom
    let image: CGImage?
    let reduced: Bool

    func makeNSView(context: Context) -> ImageCanvas { ImageCanvas(picture: picture, zoom: zoom) }

    func updateNSView(_ view: ImageCanvas, context: Context) {
        view.reduced = reduced
        view.image = image
    }
}

@MainActor final class ImageCanvas: NSView, NSDraggingSource {
    private let picture: Picture
    private let zoom: ImageZoom
    private let bitmap = CALayer()
    var reduced = false
    var image: CGImage? {
        didSet {
            guard image !== oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bitmap.contents = image
            CATransaction.commit()
        }
    }

    init(picture: Picture, zoom: ImageZoom) {
        self.picture = picture
        self.zoom = zoom
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.addSublayer(bitmap)
        displayImage(animated: false)
        zoom.onChange = { [weak self] animated in self?.displayImage(animated: animated) }
    }

    required init?(coder: NSCoder) { nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        zoom.layout(pixels: picture.pixelSize, in: bounds)
    }

    private var showsHand = false
    private func displayImage(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || reduced)
        if animated && !reduced {
            CATransaction.setAnimationDuration(0.18)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1))
        } else { bitmap.removeAllAnimations() }
        bitmap.frame = zoom.frame
        CATransaction.commit()
        if showsHand != zoom.zoomed {
            showsHand = zoom.zoomed
            window?.invalidateCursorRects(for: self)
        }
    }

    private func interruptZoom() {
        if bitmap.animationKeys() != nil, let visible = bitmap.presentation()?.frame {
            zoom.catchUp(to: visible)
        }
    }

    // Lock intent on mouse-down: a pan can never turn into an export, even
    // if the user resets zoom before releasing the button.
    private enum Drag { case pan(CGPoint), export(CGPoint) }
    private var drag: Drag?

    override func resetCursorRects() {
        guard zoom.zoomed else { return }
        if case .pan = drag { addCursorRect(visibleRect, cursor: .closedHand) }
        else { addCursorRect(visibleRect, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        drag = nil
        if event.clickCount == 2 {
            toggle(at: point)
            return
        }
        interruptZoom()
        if zoom.zoomed {
            drag = .pan(point)
            window?.invalidateCursorRects(for: self)
            if window?.isKeyWindow == true { NSCursor.closedHand.set() }
        } else if zoom.frame.contains(point) {
            drag = .export(point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let item = drag(to: convert(event.locationInWindow, from: nil)) {
            beginDraggingSession(with: [item], event: event, source: self)
        }
    }

    func drag(to point: CGPoint) -> NSDraggingItem? {
        switch drag {
        case .pan(let last):
            drag = .pan(point)
            zoom.pan(dx: point.x - last.x, dy: point.y - last.y)
        case .export(let start):
            guard !zoom.zoomed, hypot(point.x - start.x, point.y - start.y) >= 4, let image else { return nil }
            drag = nil
            let item = NSPasteboardItem()
            guard item.setData(picture.png, forType: .png) else { return nil }
            let export = NSDraggingItem(pasteboardWriter: item)
            export.setDraggingFrame(zoom.frame, contents: NSImage(cgImage: image, size: zoom.frame.size))
            return export
        case nil: break
        }
        return nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        window?.invalidateCursorRects(for: self)
    }

    private var zoomScroll = false

    override func scrollWheel(with event: NSEvent) {
        // Releasing Command before the trackpad coasts to a stop must not
        // turn the tail of a zoom gesture into an unexpected pan.
        if event.momentumPhase.isEmpty { zoomScroll = event.modifierFlags.contains(.command) }
        else if zoomScroll { return }
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 24
        let dy = unit * event.scrollingDeltaY
        if zoomScroll {
            interruptZoom()
            zoom.set(zoom.factor * exp2(dy / 160), at: convert(event.locationInWindow, from: nil))
        } else if zoom.zoomed {
            interruptZoom()
            zoom.pan(dx: unit * event.scrollingDeltaX, dy: -dy)
        }
    }

    override func magnify(with event: NSEvent) {
        interruptZoom()
        let next = zoom.factor * (1 + event.magnification)
        // A pinch ending within rounding distance of “1×” should really fit.
        let fit = event.phase.contains(.ended) && next < 1.05
        zoom.set(fit ? 1 : next, at: convert(event.locationInWindow, from: nil))
    }

    override func smartMagnify(with event: NSEvent) {
        toggle(at: convert(event.locationInWindow, from: nil))
    }

    private func toggle(at point: CGPoint) {
        zoom.set(zoom.zoomed ? 1 : 2, at: point, animated: !reduced)
    }
}
