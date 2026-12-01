import AppKit

enum GuideActivity { case keyboard, mouse }

struct GuideProgress {
    enum Access { case disabled, needsPermission, waitingForListener, ready }
    private(set) var access: Access = .disabled
    private(set) var keyboardSeen = false
    private(set) var mouseSeen = false

    var canFinish: Bool { access == .ready && keyboardSeen && mouseSeen }

    mutating func update(enabled: Bool, permitted: Bool, running: Bool) {
        access = !enabled ? .disabled : !permitted ? .needsPermission : running ? .ready : .waitingForListener
        if access != .ready {
            keyboardSeen = false
            mouseSeen = false
        }
    }

    mutating func record(_ activity: GuideActivity, inBackground: Bool) {
        guard access == .ready, inBackground else { return }
        switch activity {
        case .keyboard: keyboardSeen = true
        case .mouse: mouseSeen = true
        }
    }
}

final class UsageGuide: NSWindowController, NSWindowDelegate {
    private var localization: AppLocalization
    private var progress = GuideProgress()
    private let heading = UsageGuide.label("", size: 26, weight: .bold, color: 0x442a20)
    private let introText = UsageGuide.label("")
    private let permissionHeading = UsageGuide.label("", size: 16, weight: .semibold, color: 0x442a20)
    private let permission = UsageGuide.label("")
    private let permissionAction = NSButton()
    private let testHeading = UsageGuide.label("", size: 16, weight: .semibold, color: 0x442a20)
    private let testText = UsageGuide.label("")
    private let keyboard = UsageGuide.label("")
    private let mouse = UsageGuide.label("")
    private let skip = NSButton()
    private let finish = NSButton()

    var onEnableMonitoring: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onClose: (() -> Void)?

    init(localization: AppLocalization) {
        self.localization = localization
        let frame = NSRect(x: 0, y: 0, width: 490, height: 412)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = makeContent()
        window.center()
        applyLocalization(localization)
    }

    required init?(coder: NSCoder) { nil }

    func applyLocalization(_ text: AppLocalization) {
        localization = text
        window?.title = text("%@使用引导", text.appName)
        heading.stringValue = text("设置%@", text.appName)
        introText.stringValue = text("让桌宠在你使用其他 App 时，跟着键盘和鼠标一起动。")
        permission.setAccessibilityLabel(text("输入监控状态"))
        permissionHeading.stringValue = text("开启输入监控")
        testHeading.stringValue = text("测试键鼠联动")
        testText.stringValue = text("切到访达或其他 App，按一下 W，再移动鼠标。")
        skip.title = text("稍后再说")
        finish.title = text("完成")
        render()
    }

    func update(enabled: Bool, permitted: Bool, running: Bool) {
        let previous = progress.access
        progress.update(enabled: enabled, permitted: permitted, running: running)
        if previous != progress.access { render() }
    }

    func record(_ activity: GuideActivity, inBackground: Bool) {
        let previous = (progress.keyboardSeen, progress.mouseSeen)
        progress.record(activity, inBackground: inBackground)
        if previous != (progress.keyboardSeen, progress.mouseSeen) { render() }
    }

    func windowWillClose(_ notification: Notification) { onClose?() }

    private func makeContent() -> NSView {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Self.color(0xf7f1e9).cgColor

        let intro = Self.stack([heading, introText], spacing: 6)
        permissionAction.bezelStyle = .rounded
        permissionAction.target = self
        permissionAction.action = #selector(changePermission)
        let access = Self.card([permissionHeading, permission, permissionAction])

        let indicators = NSStackView(views: [Self.indicator(keyboard), Self.indicator(mouse)])
        indicators.orientation = .horizontal
        indicators.spacing = 8
        indicators.distribution = .fillEqually
        let test = Self.card([testHeading, testText, indicators])

        let sections = Self.stack([intro, access, test], spacing: 12)
        for view in [intro, access, test] {
            view.widthAnchor.constraint(equalTo: sections.widthAnchor).isActive = true
        }
        sections.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sections)

        skip.target = self
        skip.action = #selector(skipGuide)
        skip.bezelStyle = .rounded
        finish.bezelStyle = .rounded
        finish.bezelColor = Self.color(0x963f23)
        finish.target = self
        finish.action = #selector(finishGuide)
        finish.keyEquivalent = "\r"
        for button in [skip, finish] {
            button.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(button)
        }
        NSLayoutConstraint.activate([
            sections.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            sections.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            sections.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            sections.bottomAnchor.constraint(lessThanOrEqualTo: finish.topAnchor, constant: -14),
            skip.leadingAnchor.constraint(equalTo: sections.leadingAnchor),
            skip.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -19),
            finish.trailingAnchor.constraint(equalTo: sections.trailingAnchor),
            finish.centerYAnchor.constraint(equalTo: skip.centerYAnchor),
        ])
        return root
    }

    private func render() {
        let text = localization
        permissionAction.isEnabled = true
        permissionAction.isHidden = false
        switch progress.access {
        case .disabled:
            permission.stringValue = text("输入监控尚未开启。开启后，请在 macOS 系统设置中允许%@。", text.appName)
            permissionAction.title = text("启用输入监控")
        case .needsPermission:
            permission.stringValue = text("请在「隐私与安全性 → 输入监控」允许%@。若系统要求，请退出并重新打开。", text.appName)
            permissionAction.title = text("打开系统设置")
        case .waitingForListener:
            permission.stringValue = text("输入监控已授权，正在启动监听。若系统要求，请退出并重新打开。")
            permissionAction.isHidden = true
        case .ready:
            permission.stringValue = text("输入监控已授权，可以测试键鼠联动。")
            permissionAction.isHidden = true
        }
        updateIndicator(keyboard, name: "键盘", detected: progress.keyboardSeen, waiting: "等待按键")
        updateIndicator(mouse, name: "鼠标", detected: progress.mouseSeen, waiting: "等待移动")
        finish.isEnabled = progress.canFinish
    }

    @objc private func changePermission() {
        if progress.access == .disabled { onEnableMonitoring?() }
        if progress.access == .needsPermission { onOpenSettings?() }
    }

    @objc private func skipGuide() { close() }

    @objc private func finishGuide() {
        if progress.canFinish { close() }
    }

    private static func label(_ title: String, size: CGFloat = 14, weight: NSFont.Weight = .regular,
                              color tone: UInt32 = 0x644d42) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: title)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color(tone)
        label.maximumNumberOfLines = 0
        return label
    }

    private static func stack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        return stack
    }

    private static func card(_ views: [NSView]) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = color(0xfffaf4).cgColor
        card.layer?.borderColor = color(0xeddcca).cgColor
        card.layer?.borderWidth = 1
        card.layer?.cornerRadius = 13
        let body = stack(views, spacing: 8)
        body.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(body)
        for view in views where !(view is NSButton) {
            view.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            body.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            body.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        return card
    }

    private static func indicator(_ label: NSTextField) -> NSView {
        let pill = NSView()
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 7
        pill.layer?.borderWidth = 1
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 9),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -9),
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 7),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -7),
        ])
        return pill
    }

    private func updateIndicator(_ label: NSTextField, name: String, detected: Bool, waiting: String) {
        label.stringValue = localization(name) + "  ·  " + localization(detected ? "已检测到" : waiting)
        label.textColor = Self.color(detected ? 0x2d563d : 0x635145)
        label.superview?.layer?.backgroundColor = Self.color(detected ? 0xeaf0e5 : 0xf6f0e8).cgColor
        label.superview?.layer?.borderColor = Self.color(detected ? 0xccd9c7 : 0xeee1d3).cgColor
    }

    private static func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
