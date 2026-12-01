import AppKit

@main
enum OrangeCat {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.dropFirst().first == "--smoke-test" {
            do {
                let args = Array(CommandLine.arguments.dropFirst(2))
                try smokeTest(output: args.first.map { URL(fileURLWithPath: $0) },
                    example: args.dropFirst().first.map { URL(fileURLWithPath: $0) })
                print("通过：菜单与三语切换、键盘布局、默认外观、Metal 渲染、音频状态和使用引导。")
                if args.count > 1 { print("通过：外部模型导入、骨骼动作、模型库重读和切回内置橘猫。") }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(1)
            }
        }
        let delegate = DesktopApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func smokeTest(output: URL?, example: URL?) throws {
        guard let resources = Bundle.main.resourceURL else { throw PetError.resource("应用资源") }
        let renderer = try PetRenderer(resources: resources)
        try checkMenu(renderer)
        try checkAudioActivity()
        let idle = try renderer.snapshot(input: InputFrame())
        let input = InputFrame(keys: ["KeyW"], presses: ["KeyW"], dx: 28, dy: -11, buttons: 1, clicks: 1)
        let active = try renderer.snapshot(input: input)
        guard let idlePNG = idle.representation(using: .png, properties: [:]),
              let activePNG = active.representation(using: .png, properties: [:]),
              idlePNG != activePNG
        else { throw PetError.metal("动作帧") }
        if let output {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try idlePNG.write(to: output.appendingPathComponent("idle.png"))
            try activePNG.write(to: output.appendingPathComponent("input.png"))
        }
        try checkTransparency(idle)
        // These points lie under the tabletop and inside the two bubbles in the 440×360 reference.
        let shadow = idle.colorAt(x: 175, y: 320)?.alphaComponent ?? 0
        guard shadow > 0.01, shadow < 0.16,
              hasCreamBubble(active, x: 68, y: 246), hasCreamBubble(active, x: 323, y: 258)
        else { throw PetError.metal("桌面阴影和按键气泡检查") }
        try checkAppearance(renderer, output: output)
        try checkGuide(output: output)
        for type in PetRenderer.keyboardTypes {
            try renderer.selectKeyboard(type)
            let frame = try renderer.snapshot(
                input: InputFrame(keys: [type == "108" ? "F17" : "KeyA"], dx: -12, dy: 4, buttons: 4),
                mouseOnLeft: true
            )
            try checkTransparency(frame)
            if let output, let data = frame.representation(using: .png, properties: [:]) {
                try data.write(to: output.appendingPathComponent("keyboard-" + type + ".png"))
            }
        }
        if let example { try checkExternalModel(renderer, example: example, output: output) }
    }

    private static func checkAppearance(_ renderer: PetRenderer, output: URL?) throws {
        func renderStill(music: Bool = false, mouthOpening: Float = 0) throws -> Data {
            let frame = try renderer.snapshot(input: InputFrame(), dt: 0, music: music, mouthOpening: mouthOpening)
            guard let png = frame.representation(using: .png, properties: [:])
            else { throw PetError.metal("外观截图") }
            return png
        }
        let original = try renderStill()
        guard renderer.selectedSkin == "orange",
              renderer.appearance.skins.first(where: { $0.id == "orange" })?.name == "橘猫",
              renderer.visibleComponents.isEmpty
        else { throw PetError.resource("首次使用的内置橘猫外观") }
        var rendered = Set([original])
        for skin in ["black", "white", "calico"] {
            try renderer.selectSkin(skin)
            let png = try renderStill()
            guard renderer.selectedSkin == skin, rendered.insert(png).inserted
            else { throw PetError.metal("皮肤切换") }
            if let output { try png.write(to: output.appendingPathComponent("skin-" + skin + ".png")) }
        }
        let withoutComponents = try renderStill()
        guard try renderStill(music: true) == withoutComponents else { throw PetError.metal("未佩戴耳机的音符状态") }
        guard try renderStill(mouthOpening: 0.85) == withoutComponents else { throw PetError.metal("未佩戴耳机的口型状态") }
        renderer.setComponent("headphones", visible: true)
        let withHeadphones = try renderStill()
        guard renderer.visibleComponents == ["headphones"], withHeadphones != withoutComponents
        else { throw PetError.metal("显示无麦耳机") }
        guard try renderStill(mouthOpening: 0.85) == withHeadphones else { throw PetError.metal("无麦耳机的口型状态") }
        if let output { try withHeadphones.write(to: output.appendingPathComponent("skin-calico-headphones.png")) }
        let headphonesMusic = try renderStill(music: true)
        guard headphonesMusic != withHeadphones else { throw PetError.metal("无麦耳机音符") }
        if let output { try headphonesMusic.write(to: output.appendingPathComponent("music-headphones.png")) }
        renderer.setComponent("headset", visible: true)
        let withHeadset = try renderStill()
        guard renderer.visibleComponents == ["headset"],
              Set([withoutComponents, withHeadphones, withHeadset]).count == 3
        else { throw PetError.metal("从无麦切换为有麦耳机") }
        let speaking = try renderStill(mouthOpening: 0.9)
        let speakingSoft = try renderStill(mouthOpening: 0.3)
        guard Set([withHeadset, speaking, speakingSoft]).count == 3, try renderStill() == withHeadset
        else { throw PetError.metal("有麦耳机的开口和闭口") }
        if let output {
            try withHeadset.write(to: output.appendingPathComponent("skin-calico-headset.png"))
            try speaking.write(to: output.appendingPathComponent("microphone-speaking.png"))
        }
        let headsetMusic = try renderStill(music: true)
        guard headsetMusic != withHeadset else { throw PetError.metal("有麦耳机音符") }
        if let output { try headsetMusic.write(to: output.appendingPathComponent("music-headset.png")) }
        renderer.setComponent("headphones", visible: true)
        guard renderer.visibleComponents == ["headphones"], try renderStill() == withHeadphones
        else { throw PetError.metal("从有麦切换为无麦耳机") }
        renderer.selectComponents(["headphones", "headset"])
        guard renderer.visibleComponents == ["headset"], try renderStill() == withHeadset
        else { throw PetError.resource("迁移旧版耳机选择") }
        renderer.setComponent("headset", visible: false)
        guard try renderStill() == withoutComponents else { throw PetError.metal("隐藏耳机") }
        try renderer.selectSkin(renderer.appearance.defaultSkin)
        guard try renderStill() == original else { throw PetError.metal("恢复原版皮肤") }
    }

    private static func checkMenu(_ renderer: PetRenderer) throws {
        let menu = NSMenu()
        let suite = "local.orangecat.language-test." + UUID().uuidString
        guard let settings = UserDefaults(suiteName: suite) else { throw PetError.resource("语言偏好测试") }
        defer { settings.removePersistentDomain(forName: suite) }
        var systemLanguages = ["zh-CN"]
        let app = DesktopApp(settings: settings, preferredLanguages: { systemLanguages })
        app.buildStatusMenu(menu, renderer: renderer)
        let expected = [
            "桌宠显隐", "外观", "鼠标用手", "键盘类型", "键盘朝向", "桌宠模型…", "───",
            "按键气泡", "点击穿透", "鼠标移入隐藏", "密码框暂停监控", "输入监控", "监听状态", "打开输入监控设置…", "───",
            "桌宠位置", "桌宠大小…", "显示器", "───",
            "语言", "登录时启动", "使用引导…", "退出猫咪键盘",
        ]
        let items = menu.items.enumerated().map { index, item in
            if index == 0, ["显示桌宠", "隐藏桌宠"].contains(item.title) { return "桌宠显隐" }
            if index == 12, !item.isEnabled, item.indentationLevel == 1 { return "监听状态" }
            return item.isSeparatorItem ? "───" : item.title
        }
        guard items == expected, menu.items.last?.keyEquivalent == "q" else { throw PetError.resource("状态栏菜单顺序") }
        guard menu.item(withTitle: "键盘类型")?.submenu?.items.map(\.title)
            == ["64 键", "Mac 紧凑键盘", "84 键", "87 键", "100 键", "104 键", "108 键"]
        else { throw PetError.resource("键盘菜单选项") }

        func verifyLanguageMenu(_ title: String, follow: String, selected: LanguageChoice, quit: String) throws {
            guard let language = menu.item(withTitle: title), menu.items[menu.items.count - 4] === language,
                  menu.items[menu.items.count - 5].isSeparatorItem,
                  language.submenu?.items.map(\.title) == [follow, "简体中文", "繁體中文", "English"],
                  language.submenu?.items.filter({ $0.state == .on }).compactMap({ $0.representedObject as? String })
                    == [selected.rawValue],
                  menu.items.last?.title == quit, menu.items.last?.keyEquivalent == "q"
            else { throw PetError.resource("语言菜单位置、顺序或选中状态") }
        }
        func selectLanguage(_ choice: LanguageChoice) throws {
            guard let item = menu.items[menu.items.count - 4].submenu?.items.first(where: {
                ($0.representedObject as? String) == choice.rawValue
            }), let action = item.action, NSApp.sendAction(action, to: item.target, from: item)
            else { throw PetError.resource("切换语言动作") }
            app.buildStatusMenu(menu, renderer: renderer)
        }

        try verifyLanguageMenu("语言", follow: "跟随系统", selected: .system, quit: "退出猫咪键盘")
        try selectLanguage(.english)
        try verifyLanguageMenu("Language", follow: "Follow System", selected: .english, quit: "Quit Cat keyboard")
        guard DesktopApp(settings: settings, preferredLanguages: { ["zh-CN"] }).localization.language == .english,
              menu.item(withTitle: "Keyboard Layout")?.submenu?.item(withTitle: "100 Keys") != nil,
              menu.item(withTitle: "Appearance")?.submenu?.item(withTitle: "Skins")?.submenu?.item(withTitle: "Orange Tabby") != nil
        else { throw PetError.resource("英文界面及语言偏好持久化") }
        try selectLanguage(.traditionalChinese)
        try verifyLanguageMenu("語言", follow: "跟隨系統", selected: .traditionalChinese, quit: "結束貓咪鍵盤")
        try selectLanguage(.simplifiedChinese)
        try verifyLanguageMenu("语言", follow: "跟随系统", selected: .simplifiedChinese, quit: "退出猫咪键盘")

        systemLanguages = ["ja", "zh-HK", "en"]
        try selectLanguage(.system)
        try verifyLanguageMenu("語言", follow: "跟隨系統", selected: .system, quit: "結束貓咪鍵盤")
        systemLanguages = ["fr-FR"]
        app.refreshLocalization()
        app.buildStatusMenu(menu, renderer: renderer)
        try verifyLanguageMenu("Language", follow: "Follow System", selected: .system, quit: "Quit Cat keyboard")
        for (choice, name) in [(LanguageChoice.simplifiedChinese, "猫咪键盘"),
                              (.traditionalChinese, "貓咪鍵盤"), (.english, "Cat keyboard")] {
            let url = Bundle.main.resourceURL!.appendingPathComponent(choice.rawValue + ".lproj/InfoPlist.strings")
            let strings = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String]
            guard strings?["CFBundleDisplayName"] == name, strings?["CFBundleName"] == name,
                  AppLocalization(choice).appName == name
            else { throw PetError.resource("程序包名称本地化") }
        }
    }

    private static func checkExternalModel(_ renderer: PetRenderer, example: URL, output: URL?) throws {
        func snapshot(_ input: InputFrame = InputFrame(), dt: Float = 0) throws -> Data {
            guard let png = try renderer.snapshot(input: input, dt: dt).representation(using: .png, properties: [:])
            else { throw PetError.metal("模型预览截图") }
            return png
        }
        let library = ModelLibrary(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("orange-cat-smoke-" + UUID().uuidString, isDirectory: true))
        defer { try? FileManager.default.removeItem(at: library.root) }
        try renderer.selectKeyboard("84")
        let package = try ExternalModelPackage(folder: example)
        let original = try snapshot()
        guard let resources = Bundle.main.resourceURL else { throw PetError.resource("应用资源") }
        let picker = try ModelPicker(library: library, resources: resources, activeID: nil, keyboard: "84",
            mouseOnLeft: false, keyboardFacesScreen: false, skin: "orange", components: [],
            localization: AppLocalization(.simplifiedChinese))
        var appliedID: UUID?
        var applyCount = 0
        picker.onApply = { id, selected in
            let model = try selected.map { try renderer.prepareExternalModel($0) }
            appliedID = try id ?? selected.map(library.install)
            applyCount += 1
            renderer.useExternalModel(model)
            return appliedID
        }
        func views(in view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(views)
        }
        guard let content = picker.window?.contentView else { throw PetError.resource("模型窗口") }
        content.layoutSubtreeIfNeeded()
        let controls = views(in: content)
        guard let list = controls.compactMap({ $0 as? NSPopUpButton }).first,
              let use = controls.compactMap({ $0 as? NSButton }).first(where: { $0.title == "使用此模型" }),
              !use.isEnabled, picker.importFolder(example),
              use.isEnabled, use.title == "导入并使用"
        else { throw PetError.resource("模型窗口的导入与预览操作") }
        picker.applyLocalization(AppLocalization(.english))
        guard picker.window?.title == "Desktop Pet Models", use.title == "Import and Use",
              list.titleOfSelectedItem?.contains("(Ready to Import)") == true
        else { throw PetError.resource("模型窗口的即时语言切换") }
        use.performClick(nil)
        guard let id = appliedID, let model = renderer.externalPet, applyCount == 1,
              !use.isEnabled, list.titleOfSelectedItem?.contains(package.name) == true
        else { throw PetError.resource("模型窗口的导入并使用操作") }
        let preview = try snapshot()
        let pose = model.poseBuffers[0]
        let initialPose = Data(bytes: pose.contents(), count: pose.length)
        let key = try snapshot(InputFrame(keys: ["KeyW"], presses: ["KeyW"]), dt: 0.08)
        let keyboardPose = Data(bytes: pose.contents(), count: pose.length)
        let mouse = try snapshot(InputFrame(dx: 25, dy: -9, buttons: 1, clicks: 1), dt: 0.08)
        guard preview != original, key != preview, mouse != key, initialPose != keyboardPose,
              keyboardPose != Data(bytes: pose.contents(), count: pose.length)
        else { throw PetError.metal("外部模型预览动作") }
        let reopened = ModelLibrary(root: library.root)
        guard reopened.items().first?.id == id, try reopened.package(id).glb == package.glb
        else { throw PetError.resource("模型库保存") }
        renderer.useExternalModel(try renderer.prepareExternalModel(reopened.package(id)))
        guard try snapshot() != original else { throw PetError.metal("重启恢复模型") }
        list.selectItem(at: 0)
        list.sendAction(list.action, to: list.target)
        use.performClick(nil)
        guard applyCount == 2, appliedID == nil, renderer.externalPet == nil else {
            throw PetError.resource("模型窗口的切回内置模型操作")
        }
        guard try snapshot(dt: 0.05) != preview else { throw PetError.metal("切回内置橘猫") }
        list.selectItem(at: 1)
        list.sendAction(list.action, to: list.target)
        use.performClick(nil)
        guard applyCount == 3, appliedID == id, renderer.externalPet != nil else {
            throw PetError.resource("切换回已导入的模型")
        }
        let invalidFolder = library.root.appendingPathComponent("invalid")
        try FileManager.default.createDirectory(at: invalidFolder, withIntermediateDirectories: true)
        var invalidManifest = try JSONSerialization.jsonObject(with: Data(package.manifest.utf8)) as! [String: Any]
        invalidManifest["seat"] = "MissingSeatForLanguageTest"
        try JSONSerialization.data(withJSONObject: invalidManifest).write(to: invalidFolder.appendingPathComponent("model.json"))
        try package.glb.write(to: invalidFolder.appendingPathComponent("pet.glb"))
        _ = picker.importFolder(invalidFolder)
        guard views(in: content).compactMap({ $0 as? NSTextField }).contains(where: {
            $0.stringValue == "pet.glb must contain exactly one node named MissingSeatForLanguageTest."
        }) else { throw PetError.resource("模型校验错误本地化") }
        picker.applyLocalization(AppLocalization(.traditionalChinese))
        guard picker.window?.title == "桌寵模型",
              views(in: content).compactMap({ $0 as? NSTextField }).contains(where: {
                  $0.stringValue == "pet.glb 中必須有一個名為 MissingSeatForLanguageTest 的節點。"
              })
        else { throw PetError.resource("模型校验错误即时切换") }
        if let output {
            try preview.write(to: output.appendingPathComponent("external-idle.png"))
            try key.write(to: output.appendingPathComponent("external-keyboard.png"))
            try mouse.write(to: output.appendingPathComponent("external-mouse.png"))
        }
    }

    private static func checkAudioActivity() throws {
        var sample = AudioActivityMonitor.Sample()
        var checks: [Bool] = []
        var activity = AudioActivityMonitor { observeMicrophone in
            checks.append(observeMicrophone)
            return sample
        }
        activity.update(eligible: false, observeMicrophone: true, at: 0)
        guard checks.isEmpty, !activity.isPlaying, !activity.otherMicrophoneActive else { throw PetError.resource("隐藏时的音频状态") }
        activity.update(eligible: true, observeMicrophone: false, at: 0)
        guard checks == [false], !activity.isPlaying else { throw PetError.resource("空闲音频状态") }
        sample = .init(outputActive: true, otherMicrophoneActive: true)
        activity.update(eligible: true, observeMicrophone: false, at: 0.5)
        guard activity.isPlaying, !activity.otherMicrophoneActive else { throw PetError.resource("无麦款只检查音频输出") }
        activity.update(eligible: true, observeMicrophone: true, at: 0.6)
        guard checks == [false, false, true], activity.isPlaying, activity.otherMicrophoneActive
        else { throw PetError.resource("有麦款检查其他 App 的麦克风状态") }
        sample = .init()
        activity.update(eligible: true, observeMicrophone: true, at: 1.11)
        guard activity.isPlaying, !activity.otherMicrophoneActive else { throw PetError.resource("使用中的麦克风关闭") }
        activity.update(eligible: true, observeMicrophone: true, at: 1.62)
        guard !activity.isPlaying else { throw PetError.resource("停止播放的音频状态") }
        sample.otherMicrophoneActive = true
        activity.update(eligible: true, observeMicrophone: true, at: 2.13)
        activity.update(eligible: true, observeMicrophone: false, at: 2.14)
        guard !activity.otherMicrophoneActive else { throw PetError.resource("摘下有麦款清除麦克风状态") }

        var mouth = MouthMotion()
        guard mouth.update(microphoneActive: false, dt: 1 / 30) == 0 else { throw PetError.resource("默认闭口") }
        var opened = false
        var relaxed = false
        for _ in 0..<24 {
            let amount = mouth.update(microphoneActive: true, dt: 1 / 60)
            if amount > 0.55 { opened = true }
            if opened && amount < 0.3 { relaxed = true }
        }
        guard opened, relaxed else { throw PetError.resource("麦克风使用状态触发说话循环") }
        for _ in 0..<12 { _ = mouth.update(microphoneActive: false, dt: 1 / 30) }
        guard mouth.opening == 0 else { throw PetError.resource("停止使用后闭口") }
    }

    private static func checkGuide(output: URL?) throws {
        var progress = GuideProgress()
        progress.record(.keyboard, inBackground: true)
        guard !progress.keyboardSeen, !progress.canFinish else { throw PetError.resource("引导未开启状态") }
        progress.update(enabled: true, permitted: false, running: false)
        progress.record(.mouse, inBackground: true)
        guard progress.access == .needsPermission, !progress.mouseSeen else { throw PetError.resource("引导未授权状态") }
        progress.update(enabled: true, permitted: true, running: false)
        guard progress.access == .waitingForListener, !progress.canFinish else { throw PetError.resource("引导监听启动状态") }
        progress.update(enabled: true, permitted: true, running: true)
        progress.record(.keyboard, inBackground: false)
        guard !progress.keyboardSeen else { throw PetError.resource("引导前台按键检测") }
        progress.record(.keyboard, inBackground: true)
        guard progress.keyboardSeen, !progress.canFinish else { throw PetError.resource("引导键盘检测") }
        progress.record(.mouse, inBackground: true)
        guard progress.canFinish else { throw PetError.resource("引导完成条件") }
        progress.update(enabled: true, permitted: false, running: false)
        guard !progress.keyboardSeen, !progress.mouseSeen, !progress.canFinish
        else { throw PetError.resource("引导权限撤回状态") }

        let guide = UsageGuide(localization: AppLocalization(.simplifiedChinese))
        for (language, name) in [(LanguageChoice.simplifiedChinese, "猫咪键盘使用引导"),
                                 (.traditionalChinese, "貓咪鍵盤使用指南"), (.english, "Getting Started with Cat keyboard")] {
            guide.applyLocalization(AppLocalization(language))
            guard guide.window?.title == name else { throw PetError.resource("引导窗口语言切换") }
            guard let output else { continue }
            guard let view = guide.window?.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { throw PetError.resource("引导截图") }
            view.layoutSubtreeIfNeeded()
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) {
                let filename = language == .simplifiedChinese ? "usage-guide.png" : "usage-guide-\(language.rawValue).png"
                try data.write(to: output.appendingPathComponent(filename))
            }
        }
    }

    private static func hasCreamBubble(_ image: NSBitmapImageRep, x: Int, y: Int) -> Bool {
        // Snapshot pixels already use sRGB. NSBitmapImageRep labels these samples as calibrated RGB.
        guard let color = image.colorAt(x: x, y: y) else { return false }
        return color.alphaComponent > 0.98 && abs(color.redComponent - 1) < 0.02
            && abs(color.greenComponent - 242.0 / 255) < 0.02 && abs(color.blueComponent - 220.0 / 255) < 0.02
    }

    private static func checkTransparency(_ image: NSBitmapImageRep) throws {
        let outside = image.colorAt(x: 0, y: 0)?.alphaComponent
        var opaque = 0
        for y in stride(from: 10, to: image.pixelsHigh, by: 15) {
            for x in stride(from: 10, to: image.pixelsWide, by: 15) {
                if (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.95 { opaque += 1 }
            }
        }
        guard outside == 0, opaque > 150 else { throw PetError.metal("透明背景和模型像素检查，采到 \(opaque) 个实体像素") }
    }
}
