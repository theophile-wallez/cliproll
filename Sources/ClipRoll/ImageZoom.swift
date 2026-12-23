import Foundation
import Observation

// One viewport per preview. Only the magnification readout and raster budget need
// SwiftUI updates; the canvas handles all translation in local AppKit points.
@MainActor @Observable
final class ImageZoom {
    private(set) var factor: CGFloat = 1
    var zoomed: Bool { factor > 1 }
    @ObservationIgnored private(set) var frame: CGRect = .zero
    @ObservationIgnored private var bounds: CGRect = .zero
    @ObservationIgnored private var fitted: CGSize = .zero
    private var fitScale: CGFloat = 1
    @ObservationIgnored var onChange: ((_ animated: Bool) -> Void)?

    // Allow small icons to be inspected, and even very long screenshots to
    // reach at least one point per source pixel.
    var maximum: CGFloat { max(8, 1 / fitScale) }

    func actualPixels(displayScale: CGFloat) -> CGFloat {
        max(1, 1 / (fitScale * displayScale))
    }

    func layout(pixels: CGSize, in rect: CGRect) {
        guard !rect.isEmpty, rect != bounds else { return }
        let center = CGPoint(x: frame.isEmpty ? 0.5 : (bounds.midX - frame.minX) / frame.width,
                             y: frame.isEmpty ? 0.5 : (bounds.midY - frame.minY) / frame.height)
        bounds = rect
        fitScale = min(rect.width / pixels.width, rect.height / pixels.height)
        if factor > maximum { factor = maximum }
        fitted = CGSize(width: pixels.width * fitScale, height: pixels.height * fitScale)
        place(center, at: CGPoint(x: rect.midX, y: rect.midY), animated: false)
    }

    func step(inward: Bool, animated: Bool = false) {
        let power = log2(factor)
        set(pow(2, inward ? floor(power) + 1 : ceil(power) - 1), animated: animated)
    }

    func set(_ requested: CGFloat, at point: CGPoint? = nil, animated: Bool = false) {
        let next = min(maximum, max(1, requested))
        guard next != factor else { return }
        factor = next
        guard !frame.isEmpty else { return }
        let anchor = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let relative = CGPoint(x: (anchor.x - frame.minX) / frame.width,
                               y: (anchor.y - frame.minY) / frame.height)
        place(relative, at: anchor, animated: animated)
    }

    // Catch an in-flight button zoom at its current presentation, not its target.
    func catchUp(to visible: CGRect) {
        guard !visible.isEmpty, fitted.width > 0 else { return }
        factor = max(1, visible.width / fitted.width)
        frame = visible
        onChange?(false)
    }

    private func place(_ relative: CGPoint, at anchor: CGPoint, animated: Bool) {
        let width = fitted.width * factor, height = fitted.height * factor
        frame = CGRect(x: anchor.x - relative.x * width, y: anchor.y - relative.y * height,
                       width: width, height: height)
        constrain(animated: animated)
    }

    func pan(dx: CGFloat, dy: CGFloat) {
        guard zoomed else { return }
        frame.origin.x += dx
        frame.origin.y += dy
        constrain(animated: false)
    }

    private func constrain(animated: Bool) {
        // Never expose a gutter on a scrollable axis. Letterbox the other one.
        frame.origin.x = frame.width <= bounds.width ? bounds.midX - frame.width / 2
            : min(bounds.minX, max(bounds.maxX - frame.width, frame.minX))
        frame.origin.y = frame.height <= bounds.height ? bounds.midY - frame.height / 2
            : min(bounds.minY, max(bounds.maxY - frame.height, frame.minY))
        onChange?(animated)
    }
}
