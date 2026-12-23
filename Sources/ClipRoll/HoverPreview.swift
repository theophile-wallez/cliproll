import SwiftUI

// A non-interactive sibling, not a second popover: showing it must never take focus.
@MainActor final class HoverPreview {
    private let panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        return panel
    }()

    func show(_ clip: Clip, seed: CGImage, beside window: NSWindow) {
        guard case .image(let picture) = clip.content, let screen = window.screen,
              let frame = Self.frame(for: picture.pixelSize, beside: window.frame,
                                     within: screen.visibleFrame, pointerY: NSEvent.mouseLocation.y) else {
            hide()
            return
        }
        let content = ClipImage(picture: picture, maxSide: 960, seed: seed)
            .id(clip.id).padding(8).frame(width: frame.width, height: frame.height)
            .glassEffect(.regular, in: .rect(cornerRadius: Theme.card))
        panel.contentView = NSHostingView(rootView: content)
        panel.setFrame(frame, display: true)
        if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    static func frame(for image: CGSize, beside anchor: CGRect, within screen: CGRect, pointerY: CGFloat) -> CGRect? {
        let left = anchor.minX - screen.minX
        let right = screen.maxX - anchor.maxX
        let available = max(left, right) - 36
        guard available >= 96, screen.height > 36, min(image.width, image.height) > 0 else { return nil }
        let scale = min(1, min(440, available) / image.width, min(400, screen.height - 36) / image.height)
        let width = ceil(image.width * scale) + 16
        let height = ceil(image.height * scale) + 16
        let x = left >= right ? anchor.minX - 10 - width : anchor.maxX + 10
        let y = min(max(screen.minY + 10, pointerY - height / 2), screen.maxY - height - 10)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    func hide() {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        panel.contentView = nil
    }
}
