import AppKit
import Observation
import WatcherCore

private func rgb(_ hex: Int, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

private let failedRed = rgb(0xe5484d)
private let runningYellow = rgb(0xffc53d)
private let okGreen = rgb(0x30a46c)
private let idleGray = rgb(0x8b8d98)
private let featureColor = rgb(0x16171b)

func faceColor(_ s: OverallState) -> NSColor {
    switch s {
    case .prdFailed: return failedRed
    case .devFailed: return rgb(0xf76b15)
    case .running: return runningYellow
    case .ok: return okGreen
    case .paused, .error: return idleGray
    }
}

/// The colour of one workflow's status dot.
func classColor(_ c: RunClass) -> NSColor {
    switch c {
    case .failed: return failedRed
    case .running: return runningYellow
    case .success: return okGreen
    case .none, .cancelled, .skipped, .unknown: return idleGray
    }
}

/// The A1 logo of `docs/design/logo-a1.svg`, drawn on its 24×24 grid.
func logoImage(face: NSColor, outline: NSColor, size: CGFloat = 18) -> NSImage {
    // A flipped image has y growing downward, like the SVG, so its coordinates are used as they are.
    let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        let scale = NSAffineTransform()
        scale.scale(by: size / 24)
        scale.concat()

        let head = facePath()
        face.setFill()
        head.fill()
        stroke(head, outline, width: 1.6)

        featureColor.setFill()
        circle(8.6, 12.3, radius: 1.3).fill()

        let nose = NSBezierPath()
        nose.move(to: NSPoint(x: 11.2, y: 15.7))
        nose.line(to: NSPoint(x: 12, y: 16.4))
        nose.line(to: NSPoint(x: 12.8, y: 15.7))
        stroke(nose, featureColor, width: 1.2)

        let lens = circle(15, 12.3, radius: 3.1)
        NSColor(white: 1, alpha: 0.62).setFill()
        lens.fill()
        stroke(lens, outline, width: 1.6)
        featureColor.setFill()
        circle(15, 12.3, radius: 1.05).fill()

        let handle = NSBezierPath()
        handle.move(to: NSPoint(x: 17.3, y: 14.6))
        handle.line(to: NSPoint(x: 21.6, y: 18.9))
        stroke(handle, outline, width: 2.2)
        return true
    }
    image.isTemplate = false
    return image
}

private func facePath() -> NSBezierPath {
    let path = NSBezierPath()
    var current = NSPoint(x: 4, y: 9.5)

    func line(_ x: CGFloat, _ y: CGFloat) {
        current = NSPoint(x: x, y: y)
        path.line(to: current)
    }
    // SVG's `Q` as the equivalent cubic curve.
    func quad(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        let end = NSPoint(x: x, y: y)
        func control(from p: NSPoint) -> NSPoint {
            NSPoint(x: p.x + (cx - p.x) * 2 / 3, y: p.y + (cy - p.y) * 2 / 3)
        }
        path.curve(to: end, controlPoint1: control(from: current), controlPoint2: control(from: end))
        current = end
    }

    path.move(to: current)
    line(4.6, 3.2)
    line(9, 6.6)
    quad(12, 5.7, 15, 6.6)
    line(19.4, 3.2)
    line(20, 9.5)
    quad(21, 12.5, 19.8, 15.3)
    quad(17.8, 20.4, 12, 20.4)
    quad(6.2, 20.4, 4.2, 15.3)
    quad(3, 12.5, 4, 9.5)
    path.close()
    return path
}

private func circle(_ x: CGFloat, _ y: CGFloat, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
}

private func stroke(_ path: NSBezierPath, _ color: NSColor, width: CGFloat) {
    color.setStroke()
    path.lineWidth = width
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
}

/// Whether the app's appearance is dark, kept current, for the logo's outline.
@MainActor @Observable
final class AppearanceObserver {
    private(set) var isDark = false
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        observation = NSApplication.shared.observe(\.effectiveAppearance, options: [.initial, .new]) {
            [weak self] app, _ in
            MainActor.assumeIsolated {
                self?.isDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            }
        }
    }
}
