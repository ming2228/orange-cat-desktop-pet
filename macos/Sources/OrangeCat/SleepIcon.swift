import AppKit
import QuartzCore

final class SleepIcon {
    let layer = CALayer()
    private let glyphs = [CALayer(), CALayer()]
    private var sleepStarted: TimeInterval?
    private static let interval: TimeInterval = 1.05
    private static let duration = 2 * interval
    private static let finalScale: CGFloat = 0.42

    init() {
        let actions = ["bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
        layer.actions = actions
        for glyph in glyphs {
            glyph.contents = Self.artwork
            glyph.opacity = 0
            glyph.actions = actions
            layer.addSublayer(glyph)
        }
    }

    func clear() {
        sleepStarted = nil
        for glyph in glyphs where glyph.opacity != 0 { glyph.opacity = 0 }
    }

    func update(from anchor: CGPoint?, at time: TimeInterval, in bounds: CGRect) {
        guard let anchor, bounds.width > 2, bounds.height > 2 else { clear(); return }
        if layer.frame != bounds { layer.frame = bounds }
        let start = sleepStarted ?? time
        sleepStarted = start
        let elapsed = max(0, time - start)
        let emission = Int(elapsed / Self.interval)
        let age = elapsed - Double(emission) * Self.interval

        let area = CGRect(origin: .zero, size: bounds.size).insetBy(dx: 1, dy: 1)
        let size = min(area.height / 3.5, area.width / 1.35, 30, max(14, bounds.width * 0.065))
        // The two glyphs are half a flight apart, so their centers stay more than one icon width apart.
        let travel = CGPoint(x: size * 0.62, y: size * 2.65)
        let finalRadius = size * Self.finalScale / 2
        let origin = CGPoint(
            x: min(area.maxX - travel.x - finalRadius, max(area.minX + size / 2, anchor.x)),
            y: min(area.maxY - travel.y - finalRadius, max(area.minY + size / 2, anchor.y))
        )
        place(glyphs[emission % 2], age: age, origin: origin, travel: travel, size: size)
        if emission > 0 {
            place(glyphs[(emission + 1) % 2], age: age + Self.interval,
                origin: origin, travel: travel, size: size)
        }
    }

    private func place(_ glyph: CALayer, age: TimeInterval, origin: CGPoint, travel: CGPoint, size: CGFloat) {
        let progress = CGFloat(age / Self.duration)
        let extent = size * (1 - (1 - Self.finalScale) * progress)
        glyph.bounds = CGRect(x: 0, y: 0, width: extent, height: extent)
        glyph.position = CGPoint(x: origin.x + travel.x * progress, y: origin.y + travel.y * progress)
        glyph.opacity = Float(max(0, min(1, progress / 0.12, (1 - progress) / 0.76)))
    }

    private static let artwork: CGImage? = {
        guard let url = Bundle.main.url(forResource: "sleep-z", withExtension: "png", subdirectory: "ui"),
              let image = NSImage(contentsOf: url) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()
}
