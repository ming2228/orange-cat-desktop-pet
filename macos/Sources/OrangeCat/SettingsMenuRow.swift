import AppKit

final class SettingsMenuRow: NSButton {
    private weak var item: NSMenuItem?
    private let select: (NSMenuItem) -> Void
    private let titleFont = NSFont.menuFont(ofSize: 0)
    private var hover = false
    private var hoverArea: NSTrackingArea?

    init(item: NSMenuItem, select: @escaping (NSMenuItem) -> Void) {
        self.item = item
        self.select = select
        let titleWidth = (item.title as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width
        super.init(frame: NSRect(x: 0, y: 0, width: ceil(titleWidth) + 42, height: 22))
        autoresizingMask = [.width]
        isBordered = false
        title = item.title
        target = self
        action = #selector(selectOption)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        isEnabled = item?.isEnabled == true
        setAccessibilityValue(NSNumber(value: item?.state == .on))
        needsDisplay = true
    }

    @objc private func selectOption() {
        if let item, item.isEnabled { select(item) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hover = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hover = false
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hover = false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        let highlighted = isEnabled && (hover || item.isHighlighted)
        if highlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 0), xRadius: 4, yRadius: 4).fill()
        }
        let color = !isEnabled ? NSColor.disabledControlTextColor
            : highlighted ? .selectedMenuItemTextColor : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: color]
        let text = item.title as NSString
        let baseline = floor((bounds.height - text.size(withAttributes: attributes).height) / 2)
        if item.state == .on {
            ("✓" as NSString).draw(at: NSPoint(x: 7, y: baseline), withAttributes: attributes)
        }
        text.draw(at: NSPoint(x: 25, y: baseline), withAttributes: attributes)
    }
}
