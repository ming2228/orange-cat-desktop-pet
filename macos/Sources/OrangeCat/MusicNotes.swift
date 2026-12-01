import AppKit
import QuartzCore

final class MusicNotes {
    let layer = CALayer()
    private var nextPairTime: TimeInterval = 0
    private var pair = 0
    private static let symbols: [(String, NSColor)] = [
        ("♪", NSColor(srgbRed: 0.52, green: 0.35, blue: 0.68, alpha: 1)),
        ("♫", NSColor(srgbRed: 0.73, green: 0.39, blue: 0.34, alpha: 1)),
        ("♩", NSColor(srgbRed: 0.27, green: 0.55, blue: 0.50, alpha: 1)),
        ("♫", NSColor(srgbRed: 0.56, green: 0.43, blue: 0.73, alpha: 1)),
    ]

    func isDue(at time: TimeInterval) -> Bool { time >= nextPairTime }

    func clear() {
        if layer.sublayers != nil { layer.sublayers = nil }
        nextPairTime = 0
    }

    // Without animation the layer shows a still from halfway through the rise.
    func emit(from anchors: [CGPoint], at time: TimeInterval, scale: CGFloat, animated: Bool = true) {
        guard anchors.count == 2, layer.bounds.width > 0, layer.bounds.height > 0 else { return }
        nextPairTime = time + 0.95
        for (index, anchor) in anchors.enumerated() {
            let sign: CGFloat = index == 0 ? -1 : 1
            let (glyph, ink) = Self.symbols[(pair * 2 + index) % Self.symbols.count]
            let size = min(24, max(12, layer.bounds.width * (index == 0 ? 0.040 : 0.044)))
            let cream = NSColor(srgbRed: 1, green: 0.95, blue: 0.86, alpha: 1)
            let note = CATextLayer()
            note.string = NSAttributedString(string: glyph, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: ink, .strokeColor: cream, .strokeWidth: -11,
            ])
            note.contentsScale = scale
            note.alignmentMode = .center
            note.bounds = CGRect(x: 0, y: 0, width: size * 1.8, height: size * 1.35)
            note.shadowColor = ink.cgColor
            note.shadowOpacity = 0.24
            note.shadowRadius = 2
            note.shadowOffset = CGSize(width: 0, height: -1)

            func point(_ horizontal: CGFloat, _ vertical: CGFloat) -> CGPoint {
                CGPoint(
                    x: min(layer.bounds.width - size, max(size, anchor.x + sign * size * horizontal)),
                    y: min(layer.bounds.height - size, max(size, anchor.y + size * vertical))
                )
            }
            let start = point(0.38, index == 0 ? 0.24 : 0.34)
            let middle = point(1.10, index == 0 ? 1.82 : 1.39)
            let end = point(1.84, 2.98)
            note.position = animated ? end : middle
            note.opacity = animated ? 0 : 1
            layer.addSublayer(note)
            guard animated else { continue }

            let glide = CAKeyframeAnimation(keyPath: "position")
            glide.values = [NSValue(point: start), NSValue(point: middle), NSValue(point: end)]
            glide.keyTimes = [0, 0.56, 1]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.16, 0.63, 1]
            let grow = CAKeyframeAnimation(keyPath: "transform.scale")
            grow.values = [0.7, 1, 0.92]
            grow.keyTimes = [0, 0.48, 1]
            let duration = 1.36
            for animation in [glide, fade, grow] { animation.duration = duration }
            let delay = index == 0 ? 0.0 : 0.18
            let group = CAAnimationGroup()
            group.animations = [glide, fade, grow]
            group.duration = duration
            group.beginTime = note.convertTime(CACurrentMediaTime(), from: nil) + delay
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            note.add(group, forKey: "float")
            DispatchQueue.main.asyncAfter(deadline: .now() + duration + delay) { [weak note] in
                note?.removeFromSuperlayer()
            }
        }
        pair = (pair + 1) % 2
    }
}
