import AppKit
import QuartzCore

final class PressBubbles {
    let layer = CALayer()
    private struct Bubble {
        let layer: CALayer
        let anchor: CGPoint
    }
    private var active: [Bubble] = []
    private static let duration = 0.620
    private static let cream = color(255, 242, 220)
    private static let ink = color(66, 38, 33)
    private static let border = color(193, 150, 116)

    private static func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    func clear() {
        for bubble in active { bubble.layer.removeFromSuperlayer() }
        active.removeAll()
    }

    // A still shows the animation at 15%, which is shared with the comparison screenshot.
    func add(_ label: String, at point: CGPoint, scale: CGFloat, animated: Bool = true) {
        guard layer.bounds.width > 8 else { return }
        if active.count >= 8 { active.removeFirst().layer.removeFromSuperlayer() }

        let font = NSFont.systemFont(ofSize: 12, weight: .init(
            rawValue: (NSFont.Weight.semibold.rawValue + NSFont.Weight.bold.rawValue) / 2
        ))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping
        paragraph.minimumLineHeight = 15
        paragraph.maximumLineHeight = 15
        let text = NSAttributedString(string: label, attributes: [
            .font: font, .paragraphStyle: paragraph, .foregroundColor: Self.ink,
        ])
        let insetX: CGFloat = 9
        let insetY: CGFloat = 4
        let width = ceil(min(layer.bounds.width - 8, text.size().width + insetX * 2))
        let contentWidth = max(1, width - insetX * 2)
        let wrappedBounds = text.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                              options: [.usesLineFragmentOrigin])
        let height = max(15, ceil(wrappedBounds.height)) + insetY * 2
        let margin = min(layer.bounds.width / 2, width / 2 + 4)
        let x = min(layer.bounds.width - margin, max(margin, point.x))
        let ceiling = layer.bounds.height - ceil(height * 1.9)
        var y = min(ceiling, point.y)
        for other in active.reversed() {
            let horizontalGap = (width + other.layer.bounds.width) / 2 + 3
            let verticalGap = max(height, other.layer.bounds.height) + 4
            if abs(x - other.anchor.x) < horizontalGap && abs(y - other.anchor.y) < verticalGap {
                y = min(ceiling, other.anchor.y + verticalGap)
            }
        }

        let bubble = CALayer()
        bubble.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        bubble.position = CGPoint(x: x, y: y + height * (animated ? 1.35 : 0.40))
        bubble.backgroundColor = Self.cream.cgColor
        bubble.borderColor = Self.border.cgColor
        bubble.borderWidth = 1
        bubble.cornerRadius = 10
        bubble.shadowColor = Self.ink.cgColor
        bubble.shadowOpacity = Float(48.0 / 255)
        bubble.shadowRadius = 3
        bubble.shadowOffset = CGSize(width: 0, height: -2)
        bubble.shadowPath = CGPath(roundedRect: bubble.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)

        let title = CATextLayer()
        title.string = text
        title.contentsScale = scale
        title.isWrapped = true
        title.alignmentMode = .center
        title.frame = CGRect(x: insetX, y: insetY, width: contentWidth, height: height - insetY * 2)
        bubble.addSublayer(title)
        layer.addSublayer(bubble)
        active.append(Bubble(layer: bubble, anchor: CGPoint(x: x, y: y)))
        if animated {
            bubble.opacity = 0
            let group = CAAnimationGroup()
            group.duration = Self.duration
            group.animations = [
                keyframes("opacity", values: [0, 1, 1, 0], times: [0, 0.15, 0.64, 1]),
                keyframes("position.y", values: [y, y + height * 0.40, y + height * 1.35], times: [0, 0.15, 1]),
                keyframes("transform.scale", values: [0.8, 1, 1], times: [0, 0.15, 1]),
            ]
            bubble.add(group, forKey: "press")
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration) { [weak self, weak bubble] in
                guard let bubble else { return }
                bubble.removeFromSuperlayer()
                self?.active.removeAll { $0.layer === bubble }
            }
        }
    }

    private func keyframes(_ key: String, values: [CGFloat], times: [NSNumber]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.keyTimes = times
        animation.duration = Self.duration
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeOut), count: times.count - 1)
        return animation
    }
}
