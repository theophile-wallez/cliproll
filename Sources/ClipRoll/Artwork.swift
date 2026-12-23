import SwiftUI

// A stencil rather than a scaled-down app icon. Draw at menu bar point size,
// letting AppKit supply the correct ink for each wallpaper and selection state.
enum Mark {
    static func menuBarImage(paused: Bool, copied: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let back = NSBezierPath()
            back.lineWidth = 1.5
            back.lineCapStyle = .round
            back.move(to: NSPoint(x: 1.5, y: 6.5))
            back.line(to: NSPoint(x: 1.5, y: 13.5))
            back.curve(to: NSPoint(x: 4, y: 16), controlPoint1: NSPoint(x: 1.5, y: 15), controlPoint2: NSPoint(x: 2.5, y: 16))
            back.line(to: NSPoint(x: 13.5, y: 16))
            back.stroke()
            let front = NSBezierPath(roundedRect: NSRect(x: 4.75, y: 2, width: 13.75, height: 10.75), xRadius: 2.25, yRadius: 2.25)
            front.lineWidth = 1.5
            front.stroke()
            if copied && !paused {
                let check = NSBezierPath()
                check.lineWidth = 1.7
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                check.move(to: NSPoint(x: 8.2, y: 7.3))
                check.line(to: NSPoint(x: 10.6, y: 5.1))
                check.line(to: NSPoint(x: 15, y: 9.7))
                check.stroke()
            } else if paused {
                for x in [9, 12.5] {
                    NSBezierPath(roundedRect: NSRect(x: x, y: 4.75, width: 1.8, height: 5.25), xRadius: 0.8, yRadius: 0.8).fill()
                }
            } else {
                NSBezierPath(ovalIn: NSRect(x: 7.1, y: 8, width: 2.6, height: 2.6)).fill()
                let hill = NSBezierPath()
                hill.move(to: NSPoint(x: 5, y: 3.75))
                hill.curve(to: NSPoint(x: 10.5, y: 5.5), controlPoint1: NSPoint(x: 7, y: 5.75), controlPoint2: NSPoint(x: 8, y: 6.75))
                hill.line(to: NSPoint(x: 13.5, y: 8.5))
                hill.curve(to: NSPoint(x: 18.5, y: 6), controlPoint1: NSPoint(x: 15.25, y: 10.25), controlPoint2: NSPoint(x: 16.5, y: 7.75))
                hill.line(to: NSPoint(x: 18, y: 3.5))
                hill.line(to: NSPoint(x: 16, y: 2))
                hill.line(to: NSPoint(x: 7, y: 2))
                hill.close()
                hill.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// The landscape on the front card echoes the skyline of the status glyph.
struct Artwork: View {
    var icon = false

    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            let frame = RoundedRectangle(cornerRadius: side * 0.093, style: .continuous)
            let rim = LinearGradient(colors: [.white.opacity(0.98), .white.opacity(0.32), .white.opacity(0.72)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
            ZStack {
                if icon {
                    let base = RoundedRectangle(cornerRadius: side * 0.19, style: .continuous)
                    base.fill(LinearGradient(colors: [Color(red: 0.38, green: 0.85, blue: 1), Color(red: 0.19, green: 0.39, blue: 0.95), Color(red: 0.20, green: 0.09, blue: 0.57)], startPoint: .top, endPoint: .bottom))
                        .overlay(base.strokeBorder(rim, lineWidth: side * 0.004))
                        .frame(width: side * 0.82, height: side * 0.82)
                        .shadow(color: .black.opacity(0.24), radius: side * 0.024, y: side * 0.017)
                }
                frame.fill(LinearGradient(colors: [.white, Color(red: 0.66, green: 0.88, blue: 1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(frame.strokeBorder(rim, lineWidth: side * 0.009))
                    .frame(width: side * 0.55, height: side * 0.44)
                    .rotationEffect(.degrees(-13)).offset(x: -side * 0.043, y: -side * 0.06)
                    .shadow(color: .indigo.opacity(0.22), radius: side * 0.035, y: side * 0.028)
                ZStack {
                    frame.fill(LinearGradient(colors: [Color(red: 0.26, green: 0.56, blue: 1), Color(red: 0.60, green: 0.73, blue: 1), Color(red: 1, green: 0.76, blue: 0.62)], startPoint: .top, endPoint: .bottom))
                    Circle().fill(.white.opacity(0.96)).frame(width: side * 0.11)
                        .shadow(color: .white, radius: side * 0.035)
                        .offset(x: -side * 0.13, y: -side * 0.086)
                    Ridge().fill(LinearGradient(colors: [.white.opacity(0.85), .cyan.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                    Ridge().scale(x: -1).offset(y: side * 0.068)
                        .foregroundStyle(LinearGradient(colors: [Color(red: 0.22, green: 0.62, blue: 1), Color(red: 0.22, green: 0.24, blue: 0.77)], startPoint: .topLeading, endPoint: .bottom))
                }
                .clipShape(frame)
                .overlay(frame.strokeBorder(rim, lineWidth: side * 0.013))
                .frame(width: side * 0.56, height: side * 0.45)
                .rotationEffect(.degrees(5)).offset(x: side * 0.038, y: side * 0.06)
                .shadow(color: Color.indigo.opacity(0.32), radius: side * 0.038, y: side * 0.024)
            }
            .frame(width: side, height: side)
        }.aspectRatio(1, contentMode: .fit)
    }
}

private struct Ridge: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        return Path { path in
            path.move(to: CGPoint(x: 0, y: h * 0.79))
            path.addCurve(to: CGPoint(x: w * 0.64, y: h * 0.43), control1: CGPoint(x: w * 0.32, y: h * 0.74), control2: CGPoint(x: w * 0.36, y: h * 0.82))
            path.addCurve(to: CGPoint(x: w, y: h * 0.54), control1: CGPoint(x: w * 0.76, y: h * 0.26), control2: CGPoint(x: w * 0.84, y: h * 0.36))
            path.addLine(to: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: 0, y: h))
            path.closeSubpath()
        }
    }
}
