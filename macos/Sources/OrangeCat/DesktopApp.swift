import AppKit
import QuartzCore
import ServiceManagement

final class DesktopApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings: UserDefaults
    private let preferredLanguages: () -> [String]
    private(set) var localization: AppLocalization
    private let monitor = DesktopInput()
    private var audioActivity = AudioActivityMonitor()
    private var renderer: PetRenderer?
    private var content: PetView?
    private var panel: NSPanel?
    private var guide: UsageGuide?
    private let modelLibrary: ModelLibrary
    private var modelPicker: ModelPicker?
    private var activeModelID: UUID?
    private var statusItem: NSStatusItem?
    private var displayLink: CADisplayLink?
    private var maintenanceTimer: Timer?
    private var editing = false
    private var faded = false
    private var previousFrame: TimeInterval?
    private var standby = StandbyState(at: ProcessInfo.processInfo.systemUptime)
    private var framePacer = FramePacer()
    private static let guideCompleted = "guideCompleted"
    private static let activeModel = "activeModel"

    init(settings: UserDefaults = .standard, modelLibrary: ModelLibrary = ModelLibrary(),
         preferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages }) {
        self.settings = settings
        self.modelLibrary = modelLibrary
        self.preferredLanguages = preferredLanguages
        let choice = settings.string(forKey: LanguageChoice.preferenceKey).flatMap(LanguageChoice.init(rawValue:)) ?? .system
        localization = AppLocalization(choice, preferredLanguages: preferredLanguages())
        super.init()
    }

    private var languageChoice: LanguageChoice {
        settings.string(forKey: LanguageChoice.preferenceKey).flatMap(LanguageChoice.init(rawValue:)) ?? .system
    }

    private enum Option: String {
        case visible, input, pauseForPassword, bubbles, clickThrough, hideOnHover, hideInFullScreen, leftHand, keyboardFacesScreen
    }

    private enum Position: String, CaseIterable {
        case topLeft, topRight, center, bottomLeft, bottomRight, free

        var title: String {
            switch self {
            case .topLeft: return "左上角"
            case .topRight: return "右上角"
            case .center: return "屏幕中心"
            case .bottomLeft: return "左下角"
            case .bottomRight: return "右下角"
            case .free: return "自由拖动"
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.register(defaults: [
            Option.visible.rawValue: true, Option.pauseForPassword.rawValue: true,
            Option.bubbles.rawValue: true, Option.clickThrough.rawValue: true, "width": 440, "keyboard": "64",
        ])
        do {
            guard let resources = Bundle.main.resourceURL else { throw PetError.resource("应用资源") }
            let renderer = try PetRenderer(resources: resources)
            try renderer.selectKeyboard(settings.string(forKey: "keyboard") ?? "64")
            try restoreAppearance(renderer)
            self.renderer = renderer
            restoreModelSelection(renderer)
            configureWindow(metal: renderer.layer)
            configureMenu()
            updatePlacement()
            applyPreferences()
            NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
                name: NSApplication.didChangeScreenParametersNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(systemLocaleChanged),
                name: NSLocale.currentLocaleDidChangeNotification, object: nil)
            if let content {
                let link = content.displayLink(target: self, selector: #selector(renderFrame(_:)))
                link.add(to: .main, forMode: .common)
                displayLink = link
                updateFrameRate()
            }
            monitor.onInputActivity = { [weak self] in
                guard let self, self.standby.sleeping else { return }
                self.updateStandby(active: true, at: ProcessInfo.processInfo.systemUptime)
            }
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.maintainDesktop() }
            timer.tolerance = 0.008
            RunLoop.main.add(timer, forMode: .common)
            maintenanceTimer = timer
            if !settings.bool(forKey: Self.guideCompleted) { showGuide() }
        } catch {
            presentError(error)
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        displayLink?.invalidate()
        maintenanceTimer?.invalidate()
        monitor.stop()
    }

    private func configureWindow(metal: CAMetalLayer) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 360),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = localization.appName
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        let view = PetView(metal: metal, localization: localization)
        view.onFinishDrag = { [weak self] in self?.finishDrag() }
        panel.contentView = view
        self.panel = panel
        content = view
        NotificationCenter.default.addObserver(self, selector: #selector(windowOcclusionChanged),
            name: NSWindow.didChangeOcclusionStateNotification, object: panel)
    }

    private func configureMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "cat.fill", accessibilityDescription: nil)
        item.button?.image?.isTemplate = true
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        updateStatusButton()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshLocalization()
        monitor.refresh()
        buildStatusMenu(menu, renderer: renderer)
        keepSettingChoicesOpen(in: menu, root: menu)
    }

    private func keepSettingChoicesOpen(in menu: NSMenu, root: NSMenu) {
        for item in menu.items {
            if let child = item.submenu {
                keepSettingChoicesOpen(in: child, root: root)
            } else if menu !== root, item.action != nil,
                      !(item.action == #selector(setPosition(_:)) &&
                        (item.representedObject as? String) == Position.free.rawValue) {
                item.view = SettingsMenuRow(item: item) { [weak self, weak root] item in
                    guard let self, let root, let action = item.action else { return }
                    NSApp.sendAction(action, to: item.target, from: item)
                    let updated = NSMenu()
                    self.buildStatusMenu(updated, renderer: self.renderer)
                    self.refreshMenuChecks(root, from: updated)
                }
            }
        }
    }

    private func refreshMenuChecks(_ live: NSMenu, from updated: NSMenu) {
        for (item, next) in zip(live.items, updated.items) {
            if let child = item.submenu, let nextChild = next.submenu {
                refreshMenuChecks(child, from: nextChild)
            } else if item.action == next.action,
                      (item.representedObject as? String) == (next.representedObject as? String) {
                item.state = next.state
                (item.view as? SettingsMenuRow)?.refresh()
            }
        }
    }

    private func updateStatusButton() {
        if let button = statusItem?.button {
            if button.image == nil { button.title = localization("猫") }
            button.setAccessibilityLabel(localization.appName)
            button.toolTip = localization.appName
        }
    }

    @objc private func systemLocaleChanged() {
        DispatchQueue.main.async { [weak self] in self?.refreshLocalization() }
    }

    func refreshLocalization() {
        let next = AppLocalization(languageChoice, preferredLanguages: preferredLanguages())
        guard next.language != localization.language else { return }
        localization = next
        panel?.title = next.appName
        updateStatusButton()
        content?.applyLocalization(next)
        guide?.applyLocalization(next)
        modelPicker?.applyLocalization(next)
    }

    @objc private func selectLanguage(_ item: NSMenuItem) {
        guard let code = item.representedObject as? String, let choice = LanguageChoice(rawValue: code) else { return }
        settings.set(choice.rawValue, forKey: LanguageChoice.preferenceKey)
        refreshLocalization()
    }

    func buildStatusMenu(_ menu: NSMenu, renderer: PetRenderer?) {
        menu.removeAllItems()
        let text = localization
        add(menu, text(enabled(.visible) ? "隐藏桌宠" : "显示桌宠"), #selector(toggle(_:)), Option.visible.rawValue)
        if let renderer {
            if let model = renderer.externalPet {
                addExternalAppearanceMenu(to: menu, model: model)
            } else {
                addAppearanceMenu(to: menu, renderer: renderer)
            }
        }
        let hand = submenu(menu, text("鼠标用手"))
        add(hand, text("右手操作"), #selector(setMouseHand(_:)), "right", state: !enabled(.leftHand))
        add(hand, text("左手操作"), #selector(setMouseHand(_:)), "left", state: enabled(.leftHand))
        let type = submenu(menu, text("键盘类型"))
        for layout in PetRenderer.keyboardTypes {
            let title = Int(layout).map { text("%ld 键", $0) } ?? text("Mac 紧凑键盘")
            add(type, title, #selector(setKeyboard(_:)), layout, state: (settings.string(forKey: "keyboard") ?? "64") == layout)
        }
        let orientation = submenu(menu, text("键盘朝向"))
        add(orientation, text("正常朝向"), #selector(setKeyboardOrientation(_:)), "normal", state: !enabled(.keyboardFacesScreen))
        add(orientation, text("朝向屏幕"), #selector(setKeyboardOrientation(_:)), "screen", state: enabled(.keyboardFacesScreen))
        add(menu, text("桌宠模型…"), #selector(showModelPicker))

        menu.addItem(.separator())
        add(menu, text("按键气泡"), #selector(toggle(_:)), Option.bubbles.rawValue, state: enabled(.bubbles))
        add(menu, text("点击穿透"), #selector(toggle(_:)), Option.clickThrough.rawValue, state: enabled(.clickThrough))
        add(menu, text("鼠标移入隐藏"), #selector(toggle(_:)), Option.hideOnHover.rawValue, state: enabled(.hideOnHover))
            .isEnabled = enabled(.clickThrough)
        add(menu, text("全屏时自动隐藏"), #selector(toggle(_:)), Option.hideInFullScreen.rawValue, state: enabled(.hideInFullScreen))
        add(menu, text("密码框暂停监控"), #selector(toggle(_:)), Option.pauseForPassword.rawValue,
            state: enabled(.pauseForPassword))
        add(menu, text("输入监控"), #selector(toggle(_:)), Option.input.rawValue, state: enabled(.input))
        let description = !enabled(.input) ? "输入监控已暂停"
            : monitor.running ? "正在监听鼠标与键盘"
            : monitor.permitted ? "等待输入监听启动" : "等待 macOS 输入监控授权"
        let inputStatus = add(menu, text(description), nil)
        inputStatus.isEnabled = false
        inputStatus.indentationLevel = 1
        add(menu, text("打开输入监控设置…"), #selector(openInputSettings))

        menu.addItem(.separator())
        let placements = submenu(menu, text("桌宠位置"))
        for position in Position.allCases {
            add(placements, text(position.title), #selector(setPosition(_:)), position.rawValue,
                state: currentScreen.map { savedPosition(for: $0) } == position)
        }
        add(menu, text("桌宠大小…"), #selector(changeSize))
        let rates = submenu(menu, text("帧率"))
        for option in DesktopFrameRate.allCases {
            let title = option.limit(sleeping: false).map { text("%ld 帧", $0) } ?? text("无限制")
            add(rates, title, #selector(selectFrameRate(_:)), option.rawValue, state: frameRate == option)
        }
        let displays = submenu(menu, text("显示器"))
        for (index, screen) in NSScreen.screens.enumerated() {
            let name = text("%@（%ld）", screen.localizedName, index + 1)
            let id = displayID(screen)
            add(displays, name, #selector(setDisplay(_:)), id, state: currentScreen.map(displayID) == id)
        }

        menu.addItem(.separator())
        let language = submenu(menu, text("语言"))
        let choice = languageChoice
        for option in LanguageChoice.allCases {
            add(language, option.title(text), #selector(selectLanguage(_:)), option.rawValue, state: choice == option)
        }
        add(menu, text("登录时启动"), #selector(toggleLogin), state: SMAppService.mainApp.status == .enabled)
        add(menu, text("使用引导…"), #selector(showGuide))
        add(menu, text("退出%@", text.appName), #selector(quit)).keyEquivalent = "q"
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ value: String? = nil,
                     state: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.representedObject = value
        item.target = self
        item.state = state ? .on : .off
        menu.addItem(item)
        return item
    }

    private func submenu(_ menu: NSMenu, _ title: String) -> NSMenu {
        let child = NSMenu(title: title)
        child.autoenablesItems = false
        add(menu, title, nil).submenu = child
        return child
    }

    private func addAppearanceMenu(to menu: NSMenu, renderer: PetRenderer) {
        let appearance = submenu(menu, localization("外观"))
        let skins = submenu(appearance, localization("皮肤"))
        for skin in renderer.appearance.skins {
            add(skins, localization(skin.name), #selector(selectSkin(_:)), skin.id, state: renderer.selectedSkin == skin.id)
        }
        let components = submenu(appearance, localization("组件"))
        for component in renderer.appearance.components {
            add(components, localization(component.name), #selector(toggleComponent(_:)), component.id,
                state: renderer.visibleComponents.contains(component.id))
        }
    }

    private func appearanceKey(_ renderer: PetRenderer, _ setting: String) -> String {
        "appearance." + renderer.appearance.model + "." + setting
    }

    private func addExternalAppearanceMenu(to menu: NSMenu, model: ExternalPet) {
        let catalog = model.appearance
        guard !catalog.skins.isEmpty || !catalog.components.isEmpty else {
            add(menu, localization("外观"), nil).isEnabled = false
            return
        }
        let appearance = submenu(menu, localization("外观"))
        if !catalog.skins.isEmpty {
            let skins = submenu(appearance, localization("皮肤"))
            add(skins, localization("原始外观"), #selector(selectSkin(_:)), "original", state: model.selectedSkin == "original")
            for skin in catalog.skins {
                add(skins, skin.name, #selector(selectSkin(_:)), skin.id, state: model.selectedSkin == skin.id)
            }
        }
        if !catalog.components.isEmpty {
            let components = submenu(appearance, localization("组件"))
            for component in catalog.components {
                add(components, component.name, #selector(toggleComponent(_:)), component.id,
                    state: model.visibleComponents.contains(component.id))
            }
        }
    }

    private func externalAppearanceKey(_ id: UUID, _ setting: String) -> String {
        "external-appearance." + id.uuidString + "." + setting
    }

    private func restoreExternalAppearance(_ id: UUID, _ model: ExternalPet) {
        model.selectAppearance(skin: settings.string(forKey: externalAppearanceKey(id, "skin")),
            components: settings.stringArray(forKey: externalAppearanceKey(id, "visible-components")))
    }

    private func saveExternalAppearance(_ id: UUID, _ model: ExternalPet) {
        settings.set(model.selectedSkin, forKey: externalAppearanceKey(id, "skin"))
        settings.set(model.visibleComponents.sorted(), forKey: externalAppearanceKey(id, "visible-components"))
        modelPicker?.refreshAppearance(for: id)
    }

    private func restoreAppearance(_ renderer: PetRenderer) throws {
        if let skin = settings.string(forKey: appearanceKey(renderer, "skin")) {
            try renderer.selectSkin(skin)
        }
        let savedComponents = settings.stringArray(forKey: appearanceKey(renderer, "visible-components"))
        let components = savedComponents ?? renderer.appearance.components.compactMap { component -> String? in
            let key = appearanceKey(renderer, "component." + component.id)
            let visible = settings.object(forKey: key) == nil ? component.defaultVisible : settings.bool(forKey: key)
            return visible ? component.id : nil
        }
        renderer.selectComponents(Set(components))
    }

    func restoreModelSelection(_ renderer: PetRenderer) {
        guard let saved = settings.string(forKey: Self.activeModel),
              let id = UUID(uuidString: saved) else { return }
        do {
            let model = try modelLibrary.loadModel(id, convert: renderer.convertExternalModel,
                prepare: renderer.prepareExternalModel)
            activateModel(model, id: id, renderer: renderer)
        } catch {
            NSLog("无法恢复桌宠模型：%@", error.localizedDescription)
        }
    }

    private func activateModel(_ model: ExternalPet?, id: UUID?, renderer: PetRenderer) {
        if let id, let model { restoreExternalAppearance(id, model) }
        activeModelID = id
        settings.set(id?.uuidString, forKey: Self.activeModel)
        renderer.useExternalModel(model)
        content?.clearBubbles()
        content?.clearMusicNotes()
        content?.clearSleepIcon()
    }

    func applyModel(_ id: UUID?, package: ExternalModelPackage?, prepared: ExternalModelData? = nil,
                    renderer: PetRenderer) throws -> UUID? {
        if let id {
            let model = try modelLibrary.loadModel(id, convert: renderer.convertExternalModel,
                prepare: renderer.prepareExternalModel)
            activateModel(model, id: id, renderer: renderer)
            return id
        }
        if let package {
            let data = try prepared ?? renderer.convertExternalModel(package)
            let model = try renderer.prepareExternalModel(data)
            let installed = try modelLibrary.install(package, prepared: data)
            activateModel(model, id: installed, renderer: renderer)
            return installed
        }
        activateModel(nil, id: nil, renderer: renderer)
        return nil
    }

    func removeModel(_ id: UUID, renderer: PetRenderer) throws -> UUID? {
        try modelLibrary.remove(id)
        if activeModelID == id { activateModel(nil, id: nil, renderer: renderer) }
        else if settings.string(forKey: Self.activeModel) == id.uuidString { settings.removeObject(forKey: Self.activeModel) }
        for setting in ["skin", "visible-components"] {
            settings.removeObject(forKey: externalAppearanceKey(id, setting))
        }
        return activeModelID
    }

    @objc private func showModelPicker() {
        if let modelPicker {
            if let window = modelPicker.window { centerDialog(window) }
            modelPicker.showWindow(nil)
            return
        }
        guard let renderer, let resources = Bundle.main.resourceURL else { return }
        do {
            let picker = try ModelPicker(library: modelLibrary, resources: resources, activeID: activeModelID,
                keyboard: settings.string(forKey: "keyboard") ?? "64", mouseOnLeft: enabled(.leftHand),
                keyboardFacesScreen: enabled(.keyboardFacesScreen), skin: renderer.selectedSkin,
                components: renderer.visibleComponents, localization: localization,
                restoreAppearance: { [weak self] id, model in self?.restoreExternalAppearance(id, model) })
            picker.onApply = { [weak self] id, package, prepared in
                guard let self, let renderer = self.renderer else { throw ModelImportError("桌宠已关闭。") }
                return try self.applyModel(id, package: package, prepared: prepared, renderer: renderer)
            }
            picker.onRemove = { [weak self] id in
                guard let self, let renderer = self.renderer else { throw ModelImportError("桌宠已关闭。") }
                return try self.removeModel(id, renderer: renderer)
            }
            picker.onClose = { [weak self] in self?.modelPicker = nil }
            modelPicker = picker
            if let window = picker.window { centerDialog(window) }
            picker.showWindow(nil)
        } catch { presentError(error) }
    }

    @objc private func selectSkin(_ item: NSMenuItem) {
        if let renderer { selectSkin(item, renderer: renderer) }
    }

    func selectSkin(_ item: NSMenuItem, renderer: PetRenderer) {
        guard let id = item.representedObject as? String else { return }
        if let model = renderer.externalPet, let activeModelID {
            model.selectAppearance(skin: id, components: Array(model.visibleComponents))
            saveExternalAppearance(activeModelID, model)
            return
        }
        do {
            try renderer.selectSkin(id)
            settings.set(renderer.selectedSkin, forKey: appearanceKey(renderer, "skin"))
        } catch { presentError(error) }
    }

    @objc private func toggleComponent(_ item: NSMenuItem) {
        if let renderer { toggleComponent(item, renderer: renderer) }
    }

    func toggleComponent(_ item: NSMenuItem, renderer: PetRenderer) {
        guard let id = item.representedObject as? String else { return }
        defer { if !renderer.hasMusicNoteAnchors { content?.clearMusicNotes() } }
        if let model = renderer.externalPet, let activeModelID {
            var components = model.visibleComponents
            if components.remove(id) == nil { components.insert(id) }
            model.selectAppearance(skin: model.selectedSkin, components: Array(components), animateComponentChanges: true)
            if model.hasPendingComponentAnimation {
                updateStandby(active: true, at: ProcessInfo.processInfo.systemUptime)
            }
            saveExternalAppearance(activeModelID, model)
            return
        }
        renderer.setComponent(id, visible: !renderer.visibleComponents.contains(id))
        settings.set(renderer.visibleComponents.sorted(), forKey: appearanceKey(renderer, "visible-components"))
    }

    private func enabled(_ option: Option) -> Bool { settings.bool(forKey: option.rawValue) }

    @objc private func toggle(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let option = Option(rawValue: name) else { return }
        if option == .visible && editing { finishDrag() }
        let value = !enabled(option)
        if option == .input {
            setInputMonitoring(value)
            return
        }
        settings.set(value, forKey: name)
        applyPreferences()
    }

    private func setInputMonitoring(_ enabled: Bool) {
        settings.set(enabled, forKey: Option.input.rawValue)
        monitor.enabled = enabled
        monitor.refresh()
        if enabled && !monitor.permitted { monitor.request() }
        updateGuide()
    }

    @objc private func showGuide() {
        if let guide {
            NSApp.activate(ignoringOtherApps: true)
            guide.showWindow(nil)
            return
        }
        let next = UsageGuide(localization: localization)
        next.onEnableMonitoring = { [weak self] in self?.setInputMonitoring(true) }
        next.onOpenSettings = { [weak self] in self?.openInputSettings() }
        next.onClose = { [weak self] in
            guard let self else { return }
            settings.set(true, forKey: Self.guideCompleted)
            monitor.onGuideActivity = nil
            guide = nil
        }
        guide = next
        monitor.onGuideActivity = { [weak next] activity in
            next?.record(activity, inBackground: !NSApp.isActive)
        }
        updateGuide()
        NSApp.activate(ignoringOtherApps: true)
        next.showWindow(nil)
    }

    private func updateGuide() {
        guard let guide else { return }
        guide.update(enabled: monitor.enabled, permitted: monitor.permitted, running: monitor.running)
    }

    private func applyPreferences() {
        monitor.enabled = enabled(.input)
        monitor.pauseForPassword = enabled(.pauseForPassword)
        monitor.refresh()
        if let panel {
            panel.collectionBehavior = Self.collectionBehavior(hideInFullScreen: enabled(.hideInFullScreen))
            updatePointerBehavior(panel)
        }
        if !enabled(.bubbles) { content?.clearBubbles() }
        if editing || enabled(.visible) {
            panel?.orderFrontRegardless()
            updateHover()
        } else {
            panel?.orderOut(nil)
            content?.clearBubbles()
            previousFrame = nil
        }
    }

    static func collectionBehavior(hideInFullScreen: Bool) -> NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, hideInFullScreen ? .fullScreenNone : .fullScreenAuxiliary, .ignoresCycle]
    }

    static func ignoresPointer(clickThrough: Bool, editing: Bool, hideInFullScreen: Bool, visible: Bool) -> Bool {
        (hideInFullScreen && !visible) || (clickThrough && !editing)
    }

    private func updatePointerBehavior(_ panel: NSPanel) {
        panel.ignoresMouseEvents = Self.ignoresPointer(clickThrough: enabled(.clickThrough), editing: editing,
            hideInFullScreen: enabled(.hideInFullScreen), visible: panel.occlusionState.contains(.visible))
    }

    @objc private func windowOcclusionChanged() {
        if let panel { updatePointerBehavior(panel) }
    }

    private func updateHover() {
        guard let panel, panel.isVisible else { return }
        let hidden = !editing && enabled(.clickThrough) && enabled(.hideOnHover) && panel.frame.contains(NSEvent.mouseLocation)
        guard hidden != faded else { return }
        faded = hidden
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = hidden ? 0 : 1
        }
        if hidden { content?.clearBubbles() }
    }

    private var canRender: Bool {
        guard let panel else { return false }
        return panel.isVisible && panel.occlusionState.contains(.visible) && !faded
    }

    private var frameRate: DesktopFrameRate {
        settings.string(forKey: DesktopFrameRate.preferenceKey).flatMap(DesktopFrameRate.init(rawValue:)) ?? .unlimited
    }

    @objc private func selectFrameRate(_ item: NSMenuItem) {
        guard let code = item.representedObject as? String, let selected = DesktopFrameRate(rawValue: code) else { return }
        settings.set(selected.rawValue, forKey: DesktopFrameRate.preferenceKey)
        updateFrameRate()
    }

    private func updateFrameRate() {
        guard let displayLink else { return }
        guard let limit = frameRate.limit(sleeping: standby.sleeping && renderer?.isFullyAsleep == true) else {
            framePacer.setLimit(nil)
            displayLink.preferredFrameRateRange = .default
            return
        }
        let maximum = panel?.screen?.maximumFramesPerSecond ?? limit
        let cappedRate = min(limit, maximum > 0 ? maximum : limit)
        framePacer.setLimit(cappedRate)
        let fps = Float(cappedRate)
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
    }

    private func updateStandby(active: Bool, at time: TimeInterval) {
        guard standby.update(active: active, at: time) else { return }
        if standby.sleeping {
            content?.clearBubbles()
            content?.clearMusicNotes()
        } else {
            content?.clearSleepIcon()
        }
        updateFrameRate()
    }

    private func maintainDesktop() {
        updateHover()
        let visible = canRender
        let now = ProcessInfo.processInfo.systemUptime
        displayLink?.isPaused = !visible
        if !visible {
            _ = monitor.read(at: now)
            content?.clearSleepIcon()
            previousFrame = nil
            framePacer.reset()
        }
        let canShowMusicNotes = visible && renderer?.hasMusicNoteAnchors == true
        let observesMusic = canShowMusicNotes || (visible && renderer?.externalPet?.observesMusic == true)
        audioActivity.update(eligible: observesMusic, observeMicrophone: renderer?.microphoneHeadphonesVisible == true, at: now)
        if !canShowMusicNotes { content?.clearMusicNotes() }
        if audioActivity.isPlaying || audioActivity.otherMicrophoneActive {
            updateStandby(active: true, at: now)
        }
        updateGuide()
    }

    @objc private func renderFrame(_ link: CADisplayLink) {
        let now = ProcessInfo.processInfo.systemUptime
        guard canRender, let content, let renderer else { return }
        let frameTime = link.targetTimestamp
        guard framePacer.shouldDraw(at: frameTime) else { return }
        let input = monitor.read(at: now)
        let animatingComponent = renderer.externalPet?.hasPendingComponentAnimation == true
        updateStandby(active: input.hasActivity || audioActivity.isPlaying || audioActivity.otherMicrophoneActive ||
            animatingComponent, at: now)
        let elapsed = Float(min(0.10, max(0, frameTime - (previousFrame ?? link.timestamp))))
        previousFrame = frameTime
        if input.protected { content.clearBubbles() }
        let shouldEmitMusic = audioActivity.isPlaying && content.musicNotesDue(at: frameTime)
        let wasFullyAsleep = renderer.isFullyAsleep
        let overlays = renderer.update(input: input, dt: elapsed, mouseOnLeft: enabled(.leftHand),
            keyboardFacesScreen: enabled(.keyboardFacesScreen), bubbles: enabled(.bubbles),
            music: shouldEmitMusic, microphoneActive: audioActivity.otherMicrophoneActive, size: content.bounds.size,
            sleeping: standby.sleeping, musicPlaying: audioActivity.isPlaying)
        if renderer.isFullyAsleep != wasFullyAsleep { updateFrameRate() }
        content.updateSleepIcon(from: overlays.sleepIconAnchor, at: frameTime)
        for (label, point) in overlays.presses { content.addBubble(label, at: point) }
        if !overlays.musicAnchors.isEmpty { content.addMusicNotes(from: overlays.musicAnchors, at: frameTime) }
    }

    private var currentScreen: NSScreen? {
        let preferred = settings.string(forKey: "display")
        return NSScreen.screens.first { displayID($0) == preferred } ?? NSScreen.screens.first
    }

    private func displayID(_ screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return screen.localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private func savedPosition(for screen: NSScreen) -> Position {
        let key = "position." + displayID(screen)
        return settings.string(forKey: key).flatMap(Position.init(rawValue:)) ?? .bottomRight
    }

    private func updatePlacement() {
        guard !editing, let screen = currentScreen, let panel else { return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(max(CGFloat(settings.integer(forKey: "width")), 160), 1200,
                        max(1, area.width), max(1, area.height * 440 / 360))
        let height = width * 360 / 440
        let left = area.minX, right = area.maxX - width
        let bottom = area.minY, top = area.maxY - height
        let origin: CGPoint
        switch savedPosition(for: screen) {
        case .topLeft: origin = CGPoint(x: left, y: top)
        case .topRight: origin = CGPoint(x: right, y: top)
        case .center: origin = CGPoint(x: area.midX - width / 2, y: area.midY - height / 2)
        case .bottomLeft: origin = CGPoint(x: left, y: bottom)
        case .bottomRight: origin = CGPoint(x: right, y: bottom)
        case .free:
            let key = "free." + displayID(screen)
            let x = settings.array(forKey: key)?.first as? Double ?? 1
            let y = settings.array(forKey: key)?.last as? Double ?? 0
            origin = CGPoint(x: left + min(1, max(0, x)) * (right - left),
                             y: bottom + min(1, max(0, y)) * (top - bottom))
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        content?.updateDrawableSize()
        updateHover()
        updateFrameRate()
    }

    @objc private func screenChanged() {
        updatePlacement()
    }

    @objc private func setDisplay(_ item: NSMenuItem) {
        if editing { finishDrag() }
        settings.set(item.representedObject as? String, forKey: "display")
        updatePlacement()
    }

    @objc private func setPosition(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String, let position = Position(rawValue: value) else { return }
        if position == .free {
            editing = true
            content?.setEditing(true)
            applyPreferences()
        } else {
            if editing { finishDrag() }
            guard let screen = currentScreen else { return }
            settings.set(position.rawValue, forKey: "position." + displayID(screen))
            updatePlacement()
        }
    }

    private func finishDrag() {
        guard let panel, editing else { return }
        if let screen = panel.screen ?? currentScreen {
            let id = displayID(screen)
            let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let frame = panel.frame
            let x = max(0, min(1, (frame.minX - area.minX) / max(1, area.width - frame.width)))
            let y = max(0, min(1, (frame.minY - area.minY) / max(1, area.height - frame.height)))
            settings.set([Double(x), Double(y)], forKey: "free." + id)
            settings.set(Position.free.rawValue, forKey: "position." + id)
            settings.set(id, forKey: "display")
        }
        editing = false
        content?.setEditing(false)
        updatePlacement()
        applyPreferences()
    }

    private func centerDialog(_ window: NSWindow) {
        let cursor = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main else {
            window.center()
            return
        }
        let frame = window.frame
        let area = screen.visibleFrame
        window.setFrameOrigin(NSPoint(
            x: max(area.minX, min(screen.frame.midX - frame.width / 2, area.maxX - frame.width)),
            y: max(area.minY, min(screen.frame.midY - frame.height / 2, area.maxY - frame.height))
        ))
    }

    private func runCenteredAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        alert.layout()
        centerDialog(alert.window)
        alert.window.makeKeyAndOrderFront(nil)
        return alert.runModal()
    }

    @objc private func changeSize() {
        let dialog = NSAlert()
        dialog.messageText = localization("桌宠大小")
        dialog.informativeText = localization("输入渲染宽度（160–1200 点）。实际大小会限制在屏幕可用范围内。")
        dialog.addButton(withTitle: localization("应用"))
        dialog.addButton(withTitle: localization("取消"))
        let field = NSTextField(string: String(settings.integer(forKey: "width")))
        field.frame = NSRect(x: 0, y: 0, width: 130, height: 24)
        dialog.accessoryView = field
        NSApp.activate(ignoringOtherApps: true)
        guard runCenteredAlert(dialog) == .alertFirstButtonReturn else { return }
        guard let width = Int(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              (160...1200).contains(width) else {
            let invalid = NSAlert()
            invalid.messageText = localization("请输入 160 到 1200 之间的整数")
            invalid.addButton(withTitle: localization("确定"))
            _ = runCenteredAlert(invalid)
            return
        }
        settings.set(width, forKey: "width")
        if editing { finishDrag() }
        updatePlacement()
    }

    @objc private func setMouseHand(_ item: NSMenuItem) {
        settings.set((item.representedObject as? String) == "left", forKey: Option.leftHand.rawValue)
    }

    @objc private func setKeyboardOrientation(_ item: NSMenuItem) {
        settings.set((item.representedObject as? String) == "screen", forKey: Option.keyboardFacesScreen.rawValue)
    }

    @objc private func setKeyboard(_ item: NSMenuItem) {
        guard let type = item.representedObject as? String else { return }
        do {
            try renderer?.selectKeyboard(type)
            settings.set(type, forKey: "keyboard")
        } catch { presentError(error) }
    }

    @objc private func openInputSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { presentError(error) }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func presentError(_ error: Error) {
        statusItem?.menu?.cancelTracking()
        let alert: NSAlert
        if error is PetError || error is ModelImportError {
            alert = NSAlert()
            alert.messageText = localization.errorMessage(error)
            alert.addButton(withTitle: localization("确定"))
        } else {
            alert = NSAlert(error: error)
        }
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
