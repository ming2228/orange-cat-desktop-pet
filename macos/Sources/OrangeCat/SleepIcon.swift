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
        let pixels = 96
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }

        context.translateBy(x: 48, y: 48)
        context.scaleBy(x: 4, y: 4)
        context.rotate(by: .pi / 15)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let shape = CGMutablePath()
        shape.move(to: CGPoint(x: -5.4, y: 5))
        shape.addLine(to: CGPoint(x: 5, y: 5))
        shape.addQuadCurve(to: CGPoint(x: 5.25, y: 3.95), control: CGPoint(x: 6.2, y: 5))
        shape.addLine(to: CGPoint(x: -5.6, y: -4.15))
        shape.addQuadCurve(to: CGPoint(x: -5.15, y: -5.2), control: CGPoint(x: -6.8, y: -5.2))
        shape.addLine(to: CGPoint(x: 5.55, y: -5.2))

        context.setStrokeColor(red: 1, green: 0.96, blue: 0.91, alpha: 1)
        context.setLineWidth(7.1)
        context.addPath(shape)
        context.strokePath()
        context.setStrokeColor(red: 0.62, green: 0.46, blue: 0.79, alpha: 1)
        context.setLineWidth(4.8)
        context.addPath(shape)
        context.strokePath()

        context.setStrokeColor(red: 0.88, green: 0.77, blue: 0.97, alpha: 0.86)
        context.setLineWidth(1.05)
        context.move(to: CGPoint(x: -5.5, y: 6.25))
        context.addLine(to: CGPoint(x: 0.75, y: 6.25))
        context.strokePath()
        return context.makeImage()
    }()
}
