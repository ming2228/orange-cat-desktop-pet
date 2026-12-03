import AppKit

final class ModelPicker: NSWindowController, NSWindowDelegate {
    private enum Selection: Equatable { case orangeCat, model(UUID), draft }
    private enum Demo: Int { case idle, keyboard, mouse, sleep }
    private enum Status { case dropHint, preview, applied(String?), removed(String), damaged(Error), error(Error) }

    private var localization: AppLocalization
    private let library: ModelLibrary
    private let renderer: PetRenderer
    private let preview: PetView
    private let mouseOnLeft: Bool
    private let keyboardFacesScreen: Bool
    private let models = NSPopUpButton()
    private let modes = NSSegmentedControl(labels: ["", "", "", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let openButton = NSButton()
    private let applyButton = NSButton()
    private let cancelButton = NSButton()
    private let removeButton = NSButton()
    private let status = NSTextField(wrappingLabelWithString: "")
    private var message = Status.dropHint
    private weak var folderPanel: NSOpenPanel?
    private var activeID: UUID?
    private var selection = Selection.orangeCat
    private var options: [Selection] = []
    private var damagedModels: Set<UUID> = []
    private var draft: (package: ExternalModelPackage, prepared: ExternalModelData)?
    private var canPreviewSelection: Bool { selection == .orangeCat || renderer.externalPet != nil }
    private var selectedID: UUID? {
        if case .model(let id) = selection { return id }
        return nil
    }
    private var timer: Timer?
    private var demo = Demo.idle
    private var demoStarted = ProcessInfo.processInfo.systemUptime
    private var previousTick: TimeInterval?
    private var previousKey: String?
    private var previousMouse = CGPoint.zero
    private let restoreAppearance: (UUID, ExternalPet) -> Void

    var onApply: ((UUID?, ExternalModelPackage?, ExternalModelData?) throws -> UUID?)?
    var onRemove: ((UUID) throws -> UUID?)?
    var onClose: (() -> Void)?

    init(library: ModelLibrary, resources: URL, activeID: UUID?, keyboard: String, mouseOnLeft: Bool,
         keyboardFacesScreen: Bool, skin: String, components: Set<String>, localization: AppLocalization,
         restoreAppearance: @escaping (UUID, ExternalPet) -> Void = { _, _ in }) throws {
        self.localization = localization
        self.restoreAppearance = restoreAppearance
        self.library = library
        self.activeID = activeID
        self.mouseOnLeft = mouseOnLeft
        self.keyboardFacesScreen = keyboardFacesScreen
        renderer = try PetRenderer(resources: resources)
        preview = PetView(metal: renderer.layer, localization: localization)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 485),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.minSize = NSSize(width: 410, height: 420)
        window.isReleasedWhenClosed = false
        window.center()
        try renderer.selectKeyboard(keyboard)
        try renderer.selectSkin(skin)
        renderer.selectComponents(components)
        configureWindow(window)
        applyLocalization(localization)
        select(activeID.map(Selection.model) ?? .orangeCat)
    }

    required init?(coder: NSCoder) { nil }

    func applyLocalization(_ text: AppLocalization) {
        localization = text
        window?.title = text("桌宠模型")
        models.setAccessibilityLabel(text("桌宠模型"))
        openButton.title = text("导入模型包…")
        cancelButton.title = text("取消导入")
        removeButton.title = text("移除模型…")
        for (index, label) in ["休息", "按键", "鼠标", "睡觉"].enumerated() {
            modes.setLabel(text(label), forSegment: index)
        }
        preview.applyLocalization(text)
        if let folderPanel { localize(folderPanel) }
        rebuildList()
        updateActions()
        updateStatus()
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(sender)
        if timer == nil {
            let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.render() }
            timer.tolerance = 0.005
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        onClose?()
    }

    private func configureWindow(_ window: NSWindow) {
        let container = ModelDropView()
        container.onDrop = { [weak self] in self?.importFolder($0) ?? false }
        window.contentView = container
        openButton.target = self
        openButton.action = #selector(openFolder)
        models.target = self
        models.action = #selector(selectModel)
        modes.target = self
        modes.action = #selector(changeDemo)
        modes.selectedSegment = Demo.idle.rawValue
        applyButton.target = self
        applyButton.action = #selector(apply)
        applyButton.keyEquivalent = "\r"
        applyButton.isEnabled = false
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        removeButton.target = self
        removeButton.action = #selector(confirmRemoval)
        let row = NSStackView(views: [models, openButton])
        row.spacing = 10
        row.alignment = .centerY
        models.setContentHuggingPriority(.defaultLow, for: .horizontal)
        openButton.setContentHuggingPriority(.required, for: .horizontal)
        let actions = NSStackView(views: [removeButton, cancelButton, applyButton])
        actions.spacing = 10
        let stack = NSStackView(views: [row, preview, modes, status, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor),
            models.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            preview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),
            status.widthAnchor.constraint(equalTo: stack.widthAnchor),
            actions.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
    }

    private func rebuildList() {
        let text = localization
        let builtIn = text("内置橘猫")
        models.removeAllItems()
        models.addItem(withTitle: activeID == nil ? text("%@（使用中）", builtIn) : builtIn)
        options = [.orangeCat]
        func add(_ title: String, selection: Selection, damaged: Bool = false) {
            var unique = title
            var suffix = 2
            while models.item(withTitle: unique) != nil {
                unique = text("%@（%ld）", title, suffix)
                suffix += 1
            }
            models.addItem(withTitle: unique)
            if damaged {
                models.item(withTitle: unique)?.attributedTitle = NSAttributedString(string: unique, attributes: [
                    .foregroundColor: NSColor.disabledControlTextColor,
                ])
            }
            options.append(selection)
        }
        for item in [ModelLibrary.yellowDog] + library.items() {
            let name = displayName(for: item)
            let title = activeID == item.id ? text("%@（使用中）", name) : name
            let damaged = item.name == nil || damagedModels.contains(item.id)
            add(damaged ? text("%@（已损坏）", title) : title, selection: .model(item.id), damaged: damaged)
        }
        if let draft {
            add(text("%@（待导入）", draft.package.name), selection: .draft)
        }
        models.selectItem(at: options.firstIndex(of: selection) ?? 0)
    }

    private func displayName(for item: ModelLibrary.Item) -> String {
        guard let name = item.name else { return localization("未知模型（%@）", String(item.id.uuidString.prefix(8))) }
        return item.isBuiltIn ? localization(name) : name
    }

    private func select(_ next: Selection) {
        do {
            let model: ExternalPet?
            switch next {
            case .orangeCat: model = nil
            case .model(let id):
                model = try library.loadModel(id, convert: renderer.convertExternalModel, prepare: renderer.prepareExternalModel)
            case .draft:
                model = try draft.map { try renderer.prepareExternalModel($0.prepared) }
            }
            if case .model(let id) = next, let model {
                damagedModels.remove(id)
                restoreAppearance(id, model)
            }
            renderer.useExternalModel(model)
            selection = next
            rebuildList()
            updateActions()
            showStatus(.dropHint)
        } catch {
            guard case .model(let id) = next, library.items().contains(where: { $0.id == id }) else {
                models.selectItem(at: options.firstIndex(of: selection) ?? 0)
                showStatus(.error(error))
                return
            }
            damagedModels.insert(id)
            selection = next
            renderer.useExternalModel(nil)
            preview.clearBubbles()
            preview.clearSleepIcon()
            rebuildList()
            updateActions()
            showStatus(.damaged(error))
        }
    }

    private func updateActions() {
        let active = activeID.map(Selection.model) ?? .orangeCat
        applyButton.title = localization(selection == .draft ? "导入并使用" : "使用此模型")
        applyButton.isEnabled = canPreviewSelection && selection != active
        modes.isEnabled = canPreviewSelection
        preview.alphaValue = canPreviewSelection ? 1 : 0
        cancelButton.isHidden = draft == nil
        removeButton.isHidden = selectedID == nil || selectedID == ModelLibrary.yellowDog.id
    }

    private func showStatus(_ message: Status) {
        self.message = message
        updateStatus()
    }

    private func updateStatus() {
        let text = localization
        status.textColor = .secondaryLabelColor
        switch message {
        case .dropHint:
            status.stringValue = text("可将包含 model.json 和 pet.glb 的文件夹拖到此处。")
        case .preview:
            status.stringValue = text("试一下休息、按键、鼠标和睡姿，确认后点「导入并使用」。")
        case .applied(let name):
            status.stringValue = text("已使用「%@」。", name ?? text("内置橘猫"))
        case .removed(let name):
            status.stringValue = text("已移除「%@」。", name)
        case .damaged(let error):
            status.stringValue = text("模型可能已损坏，无法加载。可移除该模型。%@", text.errorMessage(error))
            status.textColor = .systemRed
        case .error(let error):
            status.stringValue = text.errorMessage(error)
            status.textColor = .systemRed
        }
    }

    @objc private func openFolder() {
        guard let window else { return }
        let panel = NSOpenPanel()
        folderPanel = panel
        localize(panel)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let folder = panel.url { _ = self?.importFolder(folder) }
        }
    }

    private func localize(_ panel: NSOpenPanel) {
        panel.title = localization("导入桌宠模型包")
        panel.message = localization("选择包含 model.json 和 pet.glb 的文件夹。")
    }

    func importFolder(_ folder: URL) -> Bool {
        do {
            let package = try ExternalModelPackage(folder: folder)
            let data = try renderer.convertExternalModel(package)
            let model = try renderer.prepareExternalModel(data)
            draft = (package, data)
            selection = .draft
            renderer.useExternalModel(model)
            rebuildList()
            updateActions()
            showStatus(.preview)
        } catch { showStatus(.error(error)) }
        return true
    }

    @objc private func selectModel() {
        let index = models.indexOfSelectedItem
        if options.indices.contains(index) { select(options[index]) }
    }

    @objc private func cancel() {
        draft = nil
        if selection == .draft { select(activeID.map(Selection.model) ?? .orangeCat) }
        if selection == .draft { select(.orangeCat) }
        rebuildList()
        updateActions()
    }

    @objc private func apply() {
        guard let onApply, applyButton.isEnabled else { return }
        let existing = selectedID
        do {
            let pending = selection == .draft ? draft : nil
            let name = pending?.package.name ?? existing.flatMap { id in
                ([ModelLibrary.yellowDog] + library.items()).first(where: { $0.id == id }).map(displayName(for:))
            }
            let id = try onApply(existing, pending?.package, pending?.prepared)
            if selection == .draft { draft = nil }
            activeID = id
            selection = id.map(Selection.model) ?? .orangeCat
            rebuildList()
            updateActions()
            showStatus(.applied(name))
        } catch { showStatus(.error(error)) }
    }

    @objc private func confirmRemoval() {
        guard let id = selectedID, let window,
              let item = library.items().first(where: { $0.id == id }) else { return }
        let name = displayName(for: item)
        let alert = NSAlert()
        alert.messageText = localization("移除「%@」？", name)
        alert.informativeText = localization("将从模型库移除已导入的副本。")
        alert.addButton(withTitle: localization("取消"))
        alert.addButton(withTitle: localization("移除"))
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.removeModel(id, name: name) }
        }
    }

    func removeModel(_ id: UUID, name: String) {
        guard let onRemove else { return }
        do {
            activeID = try onRemove(id)
            damagedModels.remove(id)
            select(activeID.map(Selection.model) ?? .orangeCat)
            if selection == .model(id) { select(.orangeCat) }
            showStatus(.removed(name))
        } catch { showStatus(.error(error)) }
    }

    func refreshAppearance(for id: UUID) {
        guard selectedID == id, let model = renderer.externalPet else { return }
        restoreAppearance(id, model)
    }

    @objc private func changeDemo() {
        demo = Demo(rawValue: modes.selectedSegment) ?? .idle
        if demo == .sleep { preview.clearBubbles() }
        demoStarted = ProcessInfo.processInfo.systemUptime
        previousKey = nil
        previousMouse = .zero
    }

    private func render() {
        guard canPreviewSelection, window?.isVisible == true, window?.isMiniaturized == false else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - demoStarted
        let dt = Float(min(0.05, now - (previousTick ?? now)))
        previousTick = now
        var input = InputFrame()
        if demo == .keyboard {
            let beat = elapsed / 0.6
            let keys = ["KeyW", "KeyA", "KeyS", "KeyD"]
            let key = beat.truncatingRemainder(dividingBy: 1) < 0.52 ? keys[Int(beat) % keys.count] : nil
            if let key {
                input.keys = [key]
                if key != previousKey { input.presses = [key] }
            }
            previousKey = key
        } else if demo == .mouse {
            let position = CGPoint(x: sin(elapsed * 2.4) * 36, y: sin(elapsed * 3.1) * 25)
            input.dx = Float(previousMouse.x - position.x)
            input.dy = Float(previousMouse.y - position.y)
            previousMouse = position
        }
        let overlay = renderer.update(input: input, dt: dt, mouseOnLeft: mouseOnLeft,
            keyboardFacesScreen: keyboardFacesScreen, bubbles: true, music: false,
            microphoneActive: false, size: preview.bounds.size, sleeping: demo == .sleep)
        preview.updateSleepIcon(from: overlay.sleepIconAnchor, at: now)
        for (label, position) in overlay.presses { preview.addBubble(label, at: position) }
    }
}

private final class ModelDropView: NSView {
    var onDrop: ((URL) -> Bool)?

    init() {
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        folder(in: sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = folder(in: sender) else { return false }
        return onDrop?(url) ?? false
    }

    private func folder(in sender: NSDraggingInfo) -> URL? {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL], urls.count == 1
        else { return nil }
        return urls[0]
    }
}
