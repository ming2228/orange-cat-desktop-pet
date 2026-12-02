import AppKit
import QuartzCore

final class PetView: NSView {
    private let viewport = NSView()
    private let metal: CAMetalLayer
    private let controls = NSStackView()
    private let bubbles = PressBubbles()
    private let musicNotes = MusicNotes()
    private let sleepIcon = SleepIcon()
    private let handle = DragHandle(labelWithString: "")
    private let finish = NSButton()
    var onFinishDrag: (() -> Void)?

    init(metal: CAMetalLayer, localization: AppLocalization) {
        self.metal = metal
        super.init(frame: .zero)
        wantsLayer = true
        viewport.wantsLayer = true
        viewport.layer = metal
        viewport.autoresizingMask = [.width, .height]
        addSubview(viewport)
        musicNotes.layer.zPosition = 0.5
        layer?.addSublayer(musicNotes.layer)
        sleepIcon.layer.zPosition = 0.5
        layer?.addSublayer(sleepIcon.layer)
        bubbles.layer.zPosition = 1
        layer?.addSublayer(bubbles.layer)
        setAccessibilityRole(.group)
        applyLocalization(localization)
        finish.target = self
        finish.action = #selector(finishDrag)
        finish.bezelStyle = .rounded
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 12
        controls.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 5)
        controls.wantsLayer = true
        controls.layer?.zPosition = 2
        controls.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
        controls.layer?.cornerRadius = 8
        controls.addArrangedSubview(handle)
        controls.addArrangedSubview(finish)
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.isHidden = true
        addSubview(controls)
        NSLayoutConstraint.activate([
            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.topAnchor.constraint(equalTo: topAnchor, constant: 5),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func applyLocalization(_ text: AppLocalization) {
        setAccessibilityLabel(text("正在操作鼠标和键盘的桌宠"))
        handle.stringValue = text("↔ 按住拖动")
        finish.title = text("完成")
    }

    override func layout() {
        super.layout()
        viewport.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubbles.layer.frame = bounds
        musicNotes.layer.frame = bounds
        CATransaction.commit()
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    func updateDrawableSize() {
        let scale = min(2, window?.backingScaleFactor ?? 1)
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
    }

    func setEditing(_ active: Bool) {
        controls.isHidden = !active
    }

    func clearBubbles() { bubbles.clear() }
    func clearMusicNotes() { musicNotes.clear() }
    func clearSleepIcon() { sleepIcon.clear() }
    func musicNotesDue(at time: TimeInterval) -> Bool { musicNotes.isDue(at: time) }

    func updateSleepIcon(from anchor: CGPoint?, at time: TimeInterval) {
        sleepIcon.update(from: anchor, at: time, in: bounds)
    }

    func addMusicNotes(from anchors: [CGPoint], at time: TimeInterval) {
        musicNotes.emit(from: anchors, at: time, scale: window?.backingScaleFactor ?? 2)
    }

    func addBubble(_ label: String, at point: CGPoint) {
        bubbles.add(label, at: point, scale: window?.backingScaleFactor ?? 2)
    }

    @objc private func finishDrag() { onFinishDrag?() }
}

private final class DragHandle: NSTextField {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}
