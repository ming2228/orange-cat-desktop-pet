import AppKit
import simd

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
                print("通过：唤醒输入只负责唤醒，起身完成后响应新的键鼠输入。")
                print("通过：睡眠图标连续上浮、缩小淡出、互不重叠，唤醒时清除。")
                if args.count > 1 { print("通过：外部模型初次转换、缓存重读、原生骨骼动作和切回内置橘猫。") }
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
        try checkStandby(renderer, output: output)
        try checkShortTap(renderer, resources: resources)
        try checkCapsLockInput()
        try checkAudioActivity()
        try checkAnimationTriggers()
        try checkBuiltInYellowDog(renderer, resources: resources, output: output)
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
        try checkWakeInput(renderer)
    }

    private static func checkCapsLockInput() throws {
        var caps = CapsLockInput()
        let internalKeyboard = NSObject(), externalKeyboard = NSObject()
        let first = ObjectIdentifier(internalKeyboard), second = ObjectIdentifier(externalKeyboard)

        caps.quartzEvent(.flagsChanged, at: 0)
        guard caps.isDown(at: 0.1), !caps.isDown(at: 0.2) else { throw PetError.resource("Caps Lock 修饰状态回退") }
        caps.quartzEvent(.keyDown, at: 1)
        guard caps.isDown(at: 2) else { throw PetError.resource("Quartz Caps Lock 按住状态") }
        caps.quartzEvent(.keyUp, at: 2)
        guard !caps.isDown(at: 2) else { throw PetError.resource("Quartz Caps Lock 松开状态") }

        caps.connect(first)
        caps.connect(second)
        caps.quartzEvent(.flagsChanged, at: 3)
        guard caps.isDown(at: 3), !caps.isDown(at: 3.2) else { throw PetError.resource("未收到物理事件时保留 Caps Lock 回退") }
        caps.report(first, down: true)
        caps.quartzEvent(.keyUp, at: 3.3)
        guard caps.isDown(at: 4) else { throw PetError.resource("Caps Lock 长按应保持到物理松开") }
        caps.report(second, down: true)
        caps.report(first, down: false)
        guard caps.isDown(at: 5) else { throw PetError.resource("同时使用两把键盘时保留按住状态") }
        caps.disconnect(second)
        caps.quartzEvent(.flagsChanged, at: 5)
        guard !caps.isDown(at: 5) else { throw PetError.resource("拔掉键盘和输入法切换不能留下 Caps Lock 状态") }
        caps.report(first, down: true)
        caps.releaseAll()
        guard !caps.isDown(at: 6) else { throw PetError.resource("进入安全输入时清除 Caps Lock 状态") }
        caps.disconnect(first)
        caps.quartzEvent(.flagsChanged, at: 7)
        guard caps.isDown(at: 7), !caps.isDown(at: 8) else { throw PetError.resource("无 HID 键盘时恢复 Quartz 回退") }
    }

    private static func checkWakeInput(_ renderer: PetRenderer) throws {
        func frame(_ input: InputFrame = InputFrame(), dt: Float = 0.1, sleeping: Bool = false) -> PetOverlayFrame {
            renderer.update(input: input, dt: dt, mouseOnLeft: false, keyboardFacesScreen: false,
                bubbles: true, music: false, microphoneActive: false, size: CGSize(width: 440, height: 360),
                sleeping: sleeping)
        }

        guard frame(dt: 0.35, sleeping: true).sleepIconAnchor == nil,
              frame(dt: 0.6, sleeping: true).sleepIconAnchor != nil else {
            throw PetError.resource("睡眠图标只在完全入睡后出现")
        }
        let tap = InputFrame(keys: ["KeyW"], presses: ["KeyW"], dx: 24, buttons: 1, clicks: 1)
        let waking = frame(tap)
        guard waking.presses.isEmpty, waking.sleepIconAnchor == nil else {
            throw PetError.resource("起身时清除睡眠图标并等待键鼠联动")
        }
        for _ in 0..<4 {
            guard frame().presses.isEmpty else { throw PetError.resource("起身期间不应触发键鼠联动") }
        }
        guard frame().presses.isEmpty else { throw PetError.resource("唤醒输入不应在起身后补播") }
        guard frame(tap).presses.count == 2 else { throw PetError.resource("起身结束后应响应新的键鼠输入") }

        _ = frame(dt: 1, sleeping: true)
        guard frame(tap, dt: 1).presses.isEmpty, frame().presses.isEmpty, frame(tap).presses.count == 2 else {
            throw PetError.resource("起身结束前采集的最后一帧输入只用于唤醒")
        }

        _ = frame(dt: 1, sleeping: true)
        _ = frame(tap)
        _ = frame(InputFrame(protected: true))
        guard frame(dt: 1).presses.isEmpty, frame(tap).presses.count == 2 else {
            throw PetError.resource("密码保护期间不触发键鼠联动，解除后正常响应")
        }

        var wakeInput = WakeInput()
        let held = InputFrame(keys: ["KeyW"], buttons: 1)
        guard !wakeInput.forRendering(tap, awake: false).hasActivity,
              !wakeInput.forRendering(held, awake: true).hasActivity else {
            throw PetError.resource("唤醒时按住的键和鼠标按钮在醒后仍不触发联动")
        }
        let fresh = InputFrame(keys: ["KeyW", "KeyA"], presses: ["KeyA"], dx: 5, buttons: 3, clicks: 2)
        let filtered = wakeInput.forRendering(fresh, awake: true)
        guard filtered.keys == ["KeyA"], filtered.presses == ["KeyA"], filtered.dx == 5,
              filtered.buttons == 2, filtered.clicks == 2 else {
            throw PetError.resource("唤醒时按住的键鼠不影响醒后的其他输入")
        }
        let pressedAgain = wakeInput.forRendering(tap, awake: true)
        guard pressedAgain.keys == tap.keys, pressedAgain.buttons == tap.buttons else {
            throw PetError.resource("醒后松开并重新按下的键鼠应正常响应")
        }
    }

    private static func checkShortTap(_ renderer: PetRenderer, resources: URL) throws {
        let directory = resources.appendingPathComponent("orange-cat")
        let scene = try MeshAsset("scene", at: directory, device: renderer.device)
        let keyboard = try MeshAsset("keyboard-64", at: directory, device: renderer.device)
        let key = keyboard.slots["KeyW"]!
        func motion(_ input: InputFrame) -> (Float, SIMD3<Float>?) {
            let motion = PetMotion()
            let (_, _, keys, _) = motion.update(input: input, dt: 1 / 30, mouseOnLeft: false, keyboardFacesScreen: false,
                bubbles: false, scene: scene, keyboard: keyboard, camera: matrix_identity_float4x4, workstationScale: 1)
            return (keys[key].position.y, motion.modelTargets.left)
        }
        let idle = motion(InputFrame())
        let tap = motion(InputFrame(presses: ["KeyW"]))
        guard tap.0 < idle.0, tap.1 != nil else { throw PetError.resource("一帧内的短按驱动键帽和猫爪") }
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
            "按键气泡", "点击穿透", "鼠标移入隐藏", "全屏时自动隐藏", "密码框暂停监控", "输入监控", "监听状态", "打开输入监控设置…", "───",
            "桌宠位置", "桌宠大小…", "帧率", "显示器", "───",
            "语言", "登录时启动", "使用引导…", "退出猫咪键盘",
        ]
        let items = menu.items.enumerated().map { index, item in
            if index == 0, ["显示桌宠", "隐藏桌宠"].contains(item.title) { return "桌宠显隐" }
            if index == 13, !item.isEnabled, item.indentationLevel == 1 { return "监听状态" }
            return item.isSeparatorItem ? "───" : item.title
        }
        guard items == expected, menu.items.last?.keyEquivalent == "q" else { throw PetError.resource("状态栏菜单顺序") }
        guard menu.item(withTitle: "键盘类型")?.submenu?.items.map(\.title)
            == ["64 键", "Mac 紧凑键盘", "84 键", "87 键", "100 键", "104 键", "108 键"]
        else { throw PetError.resource("键盘菜单选项") }
        guard let rates = menu.item(withTitle: "帧率")?.submenu,
              rates.items.map(\.title) == ["30 帧", "60 帧", "90 帧", "无限制"],
              rates.items.last?.state == .on, let action = rates.items[1].action,
              NSApp.sendAction(action, to: rates.items[1].target, from: rates.items[1]),
              settings.string(forKey: DesktopFrameRate.preferenceKey) == "60"
        else { throw PetError.resource("帧率选项和偏好保存") }
        guard let fullScreen = menu.item(withTitle: "全屏时自动隐藏"), fullScreen.state == .off,
              let action = fullScreen.action, NSApp.sendAction(action, to: fullScreen.target, from: fullScreen)
        else { throw PetError.resource("全屏隐藏开关") }
        app.buildStatusMenu(menu, renderer: renderer)
        guard menu.item(withTitle: "全屏时自动隐藏")?.state == .on,
              DesktopApp.collectionBehavior(hideInFullScreen: true).contains(.fullScreenNone),
              !DesktopApp.collectionBehavior(hideInFullScreen: true).contains(.fullScreenAuxiliary),
              DesktopApp.collectionBehavior(hideInFullScreen: false).contains(.fullScreenAuxiliary),
              DesktopApp.ignoresPointer(clickThrough: false, editing: true, hideInFullScreen: true, visible: false),
              !DesktopApp.ignoresPointer(clickThrough: false, editing: false, hideInFullScreen: true, visible: true),
              DesktopApp.ignoresPointer(clickThrough: true, editing: false, hideInFullScreen: true, visible: true)
        else { throw PetError.resource("全屏隐藏时的点击穿透和恢复") }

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

    private static func checkStandby(_ renderer: PetRenderer, output: URL?) throws {
        var standby = StandbyState(at: 0)
        guard !standby.update(active: false, at: 9.99), !standby.sleeping,
              standby.update(active: false, at: 10), standby.sleeping,
              DesktopFrameRate.allCases.allSatisfy({ $0.limit(sleeping: true) == 15 }),
              standby.update(active: InputFrame(keys: ["KeyW"]).hasActivity, at: 12),
              !standby.sleeping, DesktopFrameRate.fps60.limit(sleeping: false) == 60,
              DesktopFrameRate.unlimited.limit(sleeping: false) == nil
        else { throw PetError.resource("待机计时和醒来后恢复帧率") }
        var transition = SleepTransition()
        let halfway = transition.advance(sleeping: true, elapsed: 0.4)
        let interrupted = transition.advance(sleeping: false, elapsed: 0.1)
        guard halfway > 0, halfway < 1, interrupted > 0, interrupted < halfway,
              transition.advance(sleeping: true, elapsed: 1) == 1, transition.finishedSleeping,
              transition.advance(sleeping: false, elapsed: 0.2) < 1, !transition.finishedSleeping,
              transition.advance(sleeping: false, elapsed: 1) == 0
        else { throw PetError.resource("入睡、打断和起身过渡") }
        for rate in [15, 30, 60] {
            var pacer = FramePacer()
            pacer.setLimit(rate)
            let accepted = (0..<150).filter { pacer.shouldDraw(at: Double($0) / 75) }
            guard accepted.count == rate * 2 else { throw PetError.resource("75 Hz 屏幕上的绘制限速") }
        }

        let awake = try renderer.snapshot(input: InputFrame())
        let halfwayDown = try renderer.snapshot(input: InputFrame(), dt: 0.02, sleepProgress: 0.5)
        let first = try renderer.snapshot(input: InputFrame(), sleeping: true)
        let later = try renderer.snapshot(input: InputFrame(), dt: 1.0, sleeping: true)
        let halfwayUp = try renderer.snapshot(input: InputFrame(), dt: 0.02, sleepProgress: 0.5)
        let woken = try renderer.snapshot(input: InputFrame())
        guard let firstPNG = first.representation(using: .png, properties: [:]),
              let downPNG = halfwayDown.representation(using: .png, properties: [:]),
              let upPNG = halfwayUp.representation(using: .png, properties: [:]),
              downPNG != firstPNG, downPNG != awake.representation(using: .png, properties: [:]),
              upPNG != firstPNG, upPNG != woken.representation(using: .png, properties: [:]),
              firstPNG == later.representation(using: .png, properties: [:]),
              firstPNG != awake.representation(using: .png, properties: [:]),
              firstPNG != woken.representation(using: .png, properties: [:])
        else { throw PetError.metal("内置模型静止睡姿") }
        try checkSleepIcon()
        if let output {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try firstPNG.write(to: output.appendingPathComponent("sleeping.png"))
            try downPNG.write(to: output.appendingPathComponent("falling-asleep.png"))
            try upPNG.write(to: output.appendingPathComponent("waking-up.png"))
            let floating = try renderer.snapshot(input: InputFrame(), sleeping: true, sleepIconTime: 1.42)
            guard let png = floating.representation(using: .png, properties: [:]) else {
                throw PetError.metal("睡眠图标截图")
            }
            try png.write(to: output.appendingPathComponent("sleep-icon.png"))
        }
    }

    private static func checkSleepIcon() throws {
        let icon = SleepIcon()
        let bounds = CGRect(x: 0, y: 0, width: 440, height: 360)
        let anchor = CGPoint(x: 310, y: 210)
        let glyphs = icon.layer.sublayers ?? []
        guard glyphs.count == 2, glyphs.allSatisfy({ $0.contents != nil }) else {
            throw PetError.resource("缓存两个独立的睡眠图标")
        }
        icon.update(from: anchor, at: 10, in: bounds)
        icon.update(from: anchor, at: 10.36, in: bounds)
        let first = glyphs[0]
        let originalY = first.position.y
        let originalSize = first.bounds.width
        guard first.opacity == 1, glyphs[1].opacity == 0 else {
            throw PetError.resource("每次只发出一个睡眠图标")
        }
        icon.update(from: anchor, at: 11.42, in: bounds)
        guard first.position.y > originalY, first.bounds.width < originalSize, first.opacity > 0,
              first.opacity < 1, glyphs[1].opacity > 0 else {
            throw PetError.resource("睡眠图标越飘越高、越小、越透明，并持续发出新图标")
        }

        for viewport in [bounds, CGRect(x: 0, y: 0, width: 160, height: 131),
                         CGRect(x: 0, y: 0, width: 400, height: 84)] {
            let highAnchor = CGPoint(x: viewport.maxX - 2, y: viewport.maxY - 2)
            icon.clear()
            icon.update(from: highAnchor, at: 0, in: viewport)
            for frame in 1...90 {
                icon.update(from: highAnchor, at: Double(frame) / 15, in: viewport)
                let visible = glyphs.filter { $0.opacity > 0 }
                guard !visible.isEmpty, visible.allSatisfy({ viewport.contains($0.frame) }),
                      visible.count == 1 || !visible[0].frame.intersects(visible[1].frame) else {
                    throw PetError.resource("连续漂浮的睡眠图标留在窗口内且互不重叠")
                }
            }
        }
        icon.update(from: nil, at: 6.1, in: bounds)
        guard glyphs.allSatisfy({ $0.opacity == 0 }) else { throw PetError.resource("醒来立即清除睡眠图标") }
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
        let suite = "local.orangecat.model-smoke." + UUID().uuidString
        guard let preferences = UserDefaults(suiteName: suite) else { throw PetError.resource("模型测试设置") }
        defer { preferences.removePersistentDomain(forName: suite) }
        let app = DesktopApp(settings: preferences, modelLibrary: library, preferredLanguages: { ["zh-CN"] })
        try renderer.selectKeyboard("84")
        let package = try ExternalModelPackage(folder: example)
        let original = try snapshot()
        guard let resources = Bundle.main.resourceURL else { throw PetError.resource("应用资源") }
        let picker = try ModelPicker(library: library, resources: resources, activeID: nil, keyboard: "84",
            mouseOnLeft: false, keyboardFacesScreen: false, skin: "orange", components: [],
            localization: AppLocalization(.simplifiedChinese))
        var appliedID: UUID?
        var applyCount = 0
        picker.onApply = { id, selected, prepared in
            appliedID = try app.applyModel(id, package: selected, prepared: prepared, renderer: renderer)
            applyCount += 1
            return appliedID
        }
        picker.onRemove = { try app.removeModel($0, renderer: renderer) }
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
        let importedIndex = list.indexOfSelectedItem
        let preview = try snapshot()
        let fallingAsleep = try renderer.snapshot(input: InputFrame(), sleepProgress: 0.5)
        let resting = try renderer.snapshot(input: InputFrame(), sleeping: true)
        let restingLater = try renderer.snapshot(input: InputFrame(), dt: 1, sleeping: true)
        guard let restingPNG = resting.representation(using: .png, properties: [:]),
              restingPNG == restingLater.representation(using: .png, properties: [:])
        else { throw PetError.metal("外部模型静止睡姿") }
        let manifest = try JSONSerialization.jsonObject(with: Data(package.manifest.utf8)) as? [String: Any]
        if let animations = manifest?["animations"] as? [String: Any], animations["sleep"] != nil {
            guard let middle = fallingAsleep.representation(using: .png, properties: [:]),
                  middle != restingPNG, middle != preview, restingPNG != preview
            else { throw PetError.metal("外部模型睡姿动画未应用") }
        }
        _ = try snapshot()
        let pose = model.poseBuffers[0]
        let initialPose = Data(bytes: pose.contents(), count: pose.length)
        let previewKey = model.usesCurveArms ? "KeyA" : "KeyW"
        let key = try snapshot(InputFrame(keys: [previewKey], presses: [previewKey]), dt: 0.08)
        let keyboardPose = Data(bytes: pose.contents(), count: pose.length)
        let mouse = try snapshot(InputFrame(dx: 25, dy: -9, buttons: 1, clicks: 1), dt: 0.08)
        guard preview != original, key != preview, mouse != key, initialPose != keyboardPose,
              keyboardPose != Data(bytes: pose.contents(), count: pose.length)
        else { throw PetError.metal("外部模型预览动作") }
        let reopened = ModelLibrary(root: library.root)
        guard reopened.items().first?.id == id, try reopened.package(id).glb == package.glb
        else { throw PetError.resource("模型库保存") }
        let reloaded = try reopened.loadModel(id, convert: { _ in throw PetError.resource("已导入模型不应重复转换") },
            prepare: renderer.prepareExternalModel)
        renderer.useExternalModel(reloaded)
        guard try snapshot() != original else { throw PetError.metal("重启恢复模型") }
        let modelFolder = reopened.root.appendingPathComponent(id.uuidString)
        let cache = modelFolder.appendingPathComponent(ExternalModelData.filename)
        let stored = try PropertyListSerialization.propertyList(from: Data(contentsOf: cache), format: nil)
        func checkCacheRecovery(_ damagedRecord: [String: Any], preparations: Int, message: String) throws {
            let damaged = try PropertyListSerialization.data(fromPropertyList: damagedRecord, format: .binary, options: 0)
            try damaged.write(to: cache, options: .atomic)
            var repairs = 0
            var attempts = 0
            _ = try reopened.loadModel(id, convert: { source in
                repairs += 1
                return try renderer.convertExternalModel(source)
            }, prepare: { data in
                attempts += 1
                return try renderer.prepareExternalModel(data)
            })
            _ = try reopened.loadModel(id, convert: { _ in throw PetError.resource("修复后的缓存应直接加载") },
                prepare: renderer.prepareExternalModel)
            guard repairs == 1, attempts == preparations else { throw PetError.resource(message) }
        }
        guard let record = stored as? [String: Any], var meshes = record["primitives"] as? [[String: Any]],
              let firstMesh = meshes.first, let vertexCount = firstMesh["vertexCount"] as? Int,
              var indices = firstMesh["indices"] as? Data
        else { throw PetError.resource("模型几何缓存格式") }
        var invalidIndex = UInt32(vertexCount).littleEndian
        let indexSize = MemoryLayout<UInt32>.stride
        withUnsafeBytes(of: &invalidIndex) { indices.replaceSubrange(0..<indexSize, with: $0) }
        meshes[0]["indices"] = indices
        var damagedGeometry = record
        damagedGeometry["primitives"] = meshes
        try checkCacheRecovery(damagedGeometry, preparations: 1, message: "越界索引缓存应在准备渲染前重建一次")
        meshes[0] = firstMesh
        if let meshIndex = meshes.indices.first(where: { (meshes[$0]["jointCount"] as? Int ?? 0) > 1 }),
           let jointCount = meshes[meshIndex]["jointCount"] as? Int,
           var vertices = meshes[meshIndex]["vertices"] as? Data {
            var invalidJoint = Float(jointCount).bitPattern.littleEndian
            let jointOffset = 10 * MemoryLayout<Float>.stride
            withUnsafeBytes(of: &invalidJoint) { vertices.replaceSubrange(jointOffset..<jointOffset + $0.count, with: $0) }
            meshes[meshIndex]["vertices"] = vertices
            damagedGeometry["primitives"] = meshes
            try checkCacheRecovery(damagedGeometry, preparations: 1, message: "越界骨骼索引缓存应在准备渲染前重建一次")
        }
        var oldCache = record
        oldCache["version"] = ExternalModelData.version - 1
        try checkCacheRecovery(oldCache, preparations: 1, message: "旧版模型缓存应迁移一次")
        if var images = record["images"] as? [String: Data], let first = images.keys.first {
            images[first] = Data("invalid image".utf8)
            var damagedTextures = record
            damagedTextures["images"] = images
            try checkCacheRecovery(damagedTextures, preparations: 2, message: "缓存贴图损坏后只重建一次")
        }
        let legacyID = try library.install(package)
        var conversions = 0
        _ = try library.loadModel(legacyID, convert: { source in
            conversions += 1
            return try renderer.convertExternalModel(source)
        }, prepare: renderer.prepareExternalModel)
        _ = try reopened.loadModel(legacyID, convert: { _ in throw PetError.resource("旧模型只需迁移一次") },
            prepare: renderer.prepareExternalModel)
        guard conversions == 1 else { throw PetError.resource("旧模型首次补转") }
        try library.remove(legacyID)
        list.selectItem(at: 0)
        list.sendAction(list.action, to: list.target)
        use.performClick(nil)
        guard applyCount == 2, appliedID == nil, renderer.externalPet == nil else {
            throw PetError.resource("模型窗口的切回内置模型操作")
        }
        guard try snapshot(dt: 0.05) != preview else { throw PetError.metal("切回内置橘猫") }
        list.selectItem(at: importedIndex)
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
        if let model = renderer.externalPet, let alternate = model.appearance.skins.first,
           let component = model.appearance.components.first {
            let menu = NSMenu()
            app.buildStatusMenu(menu, renderer: renderer)
            guard let appearance = menu.item(withTitle: "外观")?.submenu,
                  let skins = appearance.item(withTitle: "皮肤")?.submenu,
                  let originalSkin = skins.item(withTitle: "原始外观"),
                  let alternateSkin = skins.item(withTitle: alternate.name),
                  let componentItem = appearance.item(withTitle: "组件")?.submenu?.item(withTitle: component.name)
            else { throw PetError.resource("外部模型外观菜单") }
            app.selectSkin(originalSkin, renderer: renderer)
            let originalAppearance = try snapshot()
            app.selectSkin(alternateSkin, renderer: renderer)
            let alternateAppearance = try snapshot()
            let prepared = try ExternalModelData.read(from: modelFolder)
            let triggerBindings = prepared.rig.triggerAnimations?.bindings ?? []
            func drawnComponents() -> Set<String> {
                Set(prepared.primitives.filter { $0.componentIDs.isSubset(of: model.visibleComponents) }
                    .flatMap(\.componentIDs))
            }
            let before = drawnComponents()
            app.toggleComponent(componentItem, renderer: renderer)
            let after = drawnComponents()
            let playsOnce = triggerBindings.contains {
                $0.trigger == .componentShown && after.contains($0.component) && !before.contains($0.component)
            }
            let observesMusic = triggerBindings.contains {
                $0.trigger == .musicPlaying && after.contains($0.component)
            }
            guard model.hasPendingComponentAnimation == playsOnce, model.observesMusic == observesMusic
            else { throw PetError.resource("外观菜单触发外部模型动画") }
            let toggledAppearance = try snapshot()
            guard alternateAppearance != originalAppearance,
                  before == after || toggledAppearance != alternateAppearance
            else { throw PetError.metal("外部模型皮肤贴图和部件显隐") }
            if let output {
                try alternateAppearance.write(to: output.appendingPathComponent("external-skin.png"))
            }
            let visibleComponents = model.visibleComponents
            let otherID = try app.applyModel(nil, package: package, renderer: renderer)!
            guard renderer.externalPet?.visibleComponents.contains(component.id) == component.defaultVisible
            else { throw PetError.resource("新导入模型的默认外观") }
            _ = try app.applyModel(id, package: package, renderer: renderer)
            guard renderer.externalPet?.selectedSkin == alternate.id,
                  renderer.externalPet?.visibleComponents == visibleComponents,
                  renderer.externalPet?.hasPendingComponentAnimation == false,
                  try app.removeModel(otherID, renderer: renderer) == id
            else { throw PetError.resource("外部模型分别保存外观") }
        }
        let activeModel = renderer.externalPet
        let prepared = try ExternalModelData.read(from: modelFolder)
        if let activeModel, let anchors = prepared.rig.musicNoteAnchors, anchors.count == 1 {
            try checkExternalMusicNotes(anchors[0].component, model: activeModel, app: app, renderer: renderer, output: output)
        }
        let simplifiedChinese = AppLocalization(.simplifiedChinese)
        picker.applyLocalization(simplifiedChinese)
        for filename in ["pet.glb", "model.json"] {
            let existingTitles = Set(list.itemArray.map(\.title))
            let damagedID = try library.install(package)
            let stored = library.root.appendingPathComponent(damagedID.uuidString).appendingPathComponent(filename)
            try Data("damaged".utf8).write(to: stored, options: .atomic)
            let name = filename == "model.json" ? "未知模型（\(damagedID.uuidString.prefix(8))）" : package.name
            picker.applyLocalization(simplifiedChinese)
            guard let item = list.itemArray.first(where: { !existingTitles.contains($0.title) && $0.title.hasPrefix(name) }) else {
                throw PetError.resource("损坏的已导入模型仍列在模型库中")
            }
            list.select(item)
            list.sendAction(list.action, to: list.target)
            let controls = views(in: content)
            guard list.titleOfSelectedItem == "\(name)（已损坏）", !use.isEnabled,
                  let selected = list.selectedItem, selected.isEnabled, selected.attributedTitle?.length ?? 0 > 0,
                  controls.compactMap({ $0 as? NSButton }).contains(where: {
                      $0.title == "移除模型…" && $0.isEnabled && !$0.isHidden
                  }),
                  controls.compactMap({ $0 as? NSTextField }).contains(where: {
                      $0.stringValue.contains("模型可能已损坏")
                  }) else {
                throw PetError.resource("损坏模型置灰、保留选择、提示原因并允许移除")
            }
            picker.removeModel(damagedID, name: name)
            guard !reopened.items().contains(where: { $0.id == damagedID }), renderer.externalPet === activeModel,
                  list.titleOfSelectedItem?.contains("使用中") == true else {
                throw PetError.resource("损坏模型可移除，并保留正在使用的模型")
            }
        }
        if model.usesCurveArms { try checkCurveArmMotion(prepared, resources: resources, output: output) }
        picker.removeModel(id, name: package.name)
        guard renderer.externalPet == nil, preferences.string(forKey: "activeModel") == nil,
              reopened.items().isEmpty, list.indexOfSelectedItem == 0
        else { throw PetError.resource("移除当前模型后自动切回内置橘猫") }
        if let output {
            try restingPNG.write(to: output.appendingPathComponent("external-sleeping.png"))
            try preview.write(to: output.appendingPathComponent("external-idle.png"))
            try key.write(to: output.appendingPathComponent("external-keyboard.png"))
            try mouse.write(to: output.appendingPathComponent("external-mouse.png"))
        }
    }

    private static func checkBuiltInYellowDog(_ renderer: PetRenderer, resources: URL, output: URL?) throws {
        let temporaryRoot = FileManager.default.temporaryDirectory.appendingPathComponent("yellow-dog-smoke-" + UUID().uuidString)
        let library = ModelLibrary(root: temporaryRoot, resources: resources)
        let suite = "local.orangecat.yellow-dog-smoke." + UUID().uuidString
        guard let preferences = UserDefaults(suiteName: suite) else { throw PetError.resource("内置模型测试设置") }
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: temporaryRoot)
            renderer.useExternalModel(nil)
        }
        let app = DesktopApp(settings: preferences, modelLibrary: library, preferredLanguages: { ["zh-CN"] })
        let dogID = ModelLibrary.yellowDog.id
        guard try library.package(dogID).name == "小黄狗", library.items().isEmpty else {
            throw PetError.resource("内置小黄狗资源未随应用打包")
        }
        let picker = try ModelPicker(library: library, resources: resources, activeID: nil, keyboard: "64",
            mouseOnLeft: false, keyboardFacesScreen: false, skin: "orange", components: [],
            localization: AppLocalization(.simplifiedChinese))
        picker.onApply = { id, package, prepared in
            try app.applyModel(id, package: package, prepared: prepared, renderer: renderer)
        }
        func views(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let controls = picker.window?.contentView.map(views(in:)) ?? []
        guard let list = controls.compactMap({ $0 as? NSPopUpButton }).first,
              let dog = list.item(withTitle: "小黄狗"),
              let use = controls.compactMap({ $0 as? NSButton }).first(where: { $0.title == "使用此模型" }),
              let remove = controls.compactMap({ $0 as? NSButton }).first(where: { $0.title == "移除模型…" }),
              list.numberOfItems == 2, !use.isEnabled else { throw PetError.resource("内置模型选项") }

        list.select(dog)
        list.sendAction(list.action, to: list.target)
        guard use.isEnabled, remove.isHidden else { throw PetError.resource("小黄狗可以预览和选用") }
        use.performClick(nil)
        guard let model = renderer.externalPet, model.visibleComponents.isEmpty,
              !use.isEnabled, remove.isHidden, library.items().isEmpty,
              list.titleOfSelectedItem == "小黄狗（使用中）",
              preferences.string(forKey: "activeModel") == dogID.uuidString else {
            throw PetError.resource("选用小黄狗并保存默认外观")
        }
        let menu = NSMenu()
        app.buildStatusMenu(menu, renderer: renderer)
        guard let components = menu.item(withTitle: "外观")?.submenu?.item(withTitle: "组件")?.submenu,
              let helmet = components.item(withTitle: "头盔") else { throw PetError.resource("小黄狗的组件菜单") }
        app.toggleComponent(helmet, renderer: renderer)
        _ = try library.loadModel(dogID, convert: { _ in throw PetError.resource("小黄狗应重用原生缓存") },
            prepare: renderer.prepareExternalModel)
        renderer.useExternalModel(nil)
        DesktopApp(settings: preferences, modelLibrary: library).restoreModelSelection(renderer)
        guard renderer.externalPet?.visibleComponents == ["helmet"] else { throw PetError.resource("恢复小黄狗及其外观") }
        if let output, let image = try renderer.snapshot(input: InputFrame()).representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try image.write(to: output.appendingPathComponent("built-in-yellow-dog.png"))
        }
    }

    private static func checkExternalMusicNotes(_ component: String, model: ExternalPet, app: DesktopApp,
                                               renderer: PetRenderer, output: URL?) throws {
        let original = model.visibleComponents
        let components = Set(model.appearance.components.map(\.id))
        defer { model.selectAppearance(skin: model.selectedSkin, components: Array(original)) }
        model.selectAppearance(skin: model.selectedSkin, components: Array(components.subtracting([component])))
        let menu = NSMenu()
        app.buildStatusMenu(menu, renderer: renderer)
        guard let item = menu.item(withTitle: "外观")?.submenu?.item(withTitle: "组件")?.submenu?.items.first(where: {
            ($0.representedObject as? String) == component
        }), !renderer.hasMusicNoteAnchors else { throw PetError.resource("耳机隐藏时关闭外部模型音符") }

        func frame(music: Bool, sleeping: Bool = false) throws -> Data {
            guard let png = try renderer.snapshot(input: InputFrame(), dt: 0, music: music, sleeping: sleeping)
                .representation(using: .png, properties: [:]) else { throw PetError.metal("外部模型音符截图") }
            return png
        }
        guard try frame(music: true) == frame(music: false) else { throw PetError.metal("隐藏的耳机不应显示音符") }
        app.toggleComponent(item, renderer: renderer)
        let notes = try frame(music: true)
        guard renderer.hasMusicNoteAnchors, model.musicNotePositions.count == 2,
              try notes != frame(music: false), try frame(music: true, sleeping: true) == frame(music: false, sleeping: true)
        else { throw PetError.metal("可见外部耳机只在清醒并播放音频时显示音符") }
        if let output { try notes.write(to: output.appendingPathComponent("external-music.png")) }
        app.toggleComponent(item, renderer: renderer)
        guard !renderer.hasMusicNoteAnchors else { throw PetError.resource("摘下耳机后停止外部模型音符") }
    }

    private static func checkCurveArmMotion(_ data: ExternalModelData, resources: URL, output: URL?) throws {
        let renderer = try PetRenderer(resources: resources)
        try renderer.selectKeyboard("84")
        let model = try renderer.prepareExternalModel(data)
        renderer.useExternalModel(model)
        let assets = resources.appendingPathComponent("orange-cat")
        let scene = try MeshAsset("scene", at: assets, device: renderer.device)
        let keyboard = try MeshAsset("keyboard-84", at: assets, device: renderer.device)
        let cat = PetMotion()
        let camera = simd_float4x4.camera(aspect: 440.0 / 360.0)
        let steps: [(file: String?, input: InputFrame, mouseOnLeft: Bool, dt: Float)] = [
            (nil, InputFrame(), false, 0.15),
            ("puppy-keyboard.png", InputFrame(keys: ["KeyA"], presses: ["KeyA"]), false, 0.15),
            (nil, InputFrame(), false, 0.2),
            ("puppy-mouse.png", InputFrame(dx: 25, dy: -9, buttons: 1, clicks: 1), false, 0.15),
            (nil, InputFrame(protected: true), true, 0.20),
            (nil, InputFrame(keys: ["KeyD"], presses: ["KeyD"], dx: -16), true, 0.15),
        ]
        func matches(_ curve: simd_float4x4, paw: SIMD3<Float>, outward: Float) -> Bool {
            let start = curve.columns.0
            let reference = PetMotion.armCurve(from: SIMD3(start.x, start.y, start.z), to: paw, outward: outward)
            return (0..<4).allSatisfy { simd_distance(curve[$0], reference[$0]) < 0.00001 }
        }
        for step in steps {
            let (_, catParts, _, _) = cat.update(input: step.input, dt: step.dt, mouseOnLeft: step.mouseOnLeft,
                keyboardFacesScreen: false, bubbles: true, scene: scene, keyboard: keyboard, camera: camera,
                workstationScale: model.workstationScale)
            let image = try renderer.snapshot(input: step.input, mouseOnLeft: step.mouseOnLeft, dt: step.dt)
            guard let curves = model.armCurves,
                  matches(curves.right, paw: catParts[scene.slots["paw0"]!].position, outward: -1),
                  matches(curves.left, paw: catParts[scene.slots["paw1"]!].position, outward: 1)
            else { throw PetError.metal("外部模型应与内置橘猫使用相同的前爪轨迹和前肢曲线") }
            if let output, let file = step.file, let png = image.representation(using: .png, properties: [:]) {
                try png.write(to: output.appendingPathComponent(file))
            }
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

    private static func checkAnimationTriggers() throws {
        func node(_ parent: Int, _ x: Float = 0) -> ExternalModelRigData.Node {
            .init(parent: parent, position: [x, 0, 0], rotation: [0, 0, 0, 1], scale: [1, 1, 1], weights: [])
        }
        func clip(_ start: Float, _ end: Float) -> ExternalModelRigData.Clip {
            .init(duration: 1, tracks: [
                .init(node: 9, property: .position, interpolation: .linear,
                      times: [0, 1], values: [start, 0, 0, end, 0, 0]),
            ])
        }
        let data = ExternalModelRigData(
            nodes: [node(-1), node(0, 1), node(1, 1), node(2, 1), node(3),
                    node(0, -1), node(5, -1), node(6, -1), node(7), node(0)],
            meshes: [.init(node: 9, skin: nil)],
            arms: [.init(nodes: [1, 2, 3, 4], followForearm: false), .init(nodes: [5, 6, 7, 8], followForearm: false)],
            idle: nil, sleep: nil, triggerAnimations: .init(bindings: [
                .init(trigger: .componentShown, component: "headset", clip: 0),
                .init(trigger: .musicPlaying, component: "headset", clip: 1),
            ], clips: [clip(1, 2), clip(3, 4)]), musicNoteAnchors: nil)
        let rig = try ExternalModelRig(data, poseLength: 16)
        let worn: Set<String> = ["headset"]
        func frame(_ components: Set<String> = ["headset"], music: Bool = false, sleep: Float = 0) -> Float {
            var matrix = matrix_identity_float4x4
            withUnsafeMutableBytes(of: &matrix) { bytes in
                rig.update(right: nil, left: nil, dt: 0.5, sleep: sleep, musicPlaying: music,
                    visibleComponents: components, primitives: [.init(matrixOffset: 0, morphOffset: 0)],
                    matrixCount: 1, into: bytes.baseAddress!)
            }
            return matrix.position.x
        }
        rig.updateComponentVisibility(from: [], to: worn, animate: false)
        guard frame() == 0, !rig.hasPendingComponentAnimation,
              rig.observesMusic(visibleComponents: worn), !rig.observesMusic(visibleComponents: []),
              frame(music: true) == 3 else { throw PetError.resource("恢复佩戴状态时只响应音频播放") }
        rig.updateComponentVisibility(from: worn, to: [], animate: true)
        rig.updateComponentVisibility(from: [], to: worn, animate: true)
        guard frame(music: true, sleep: 1) == 0, rig.hasPendingComponentAnimation,
              frame(music: true) == 1, frame(music: true) == 1.5, frame(music: true) == 2,
              !rig.hasPendingComponentAnimation, frame(music: true) == 3,
              frame(music: true) == 3.5, frame(music: true) == 3
        else { throw PetError.resource("戴入动画播一次后进入音乐循环") }
        guard frame() == 0, frame(music: true) == 3 else { throw PetError.resource("音乐停播并恢复循环") }
        rig.updateComponentVisibility(from: worn, to: [], animate: true)
        guard frame([], music: true) == 0 else { throw PetError.resource("摘下耳机停止循环") }
        rig.updateComponentVisibility(from: [], to: worn, animate: true)
        guard frame() == 1 else { throw PetError.resource("重新佩戴播放戴入动作") }
        rig.updateComponentVisibility(from: worn, to: [], animate: true)
        guard frame([], music: true) == 0, !rig.hasPendingComponentAnimation
        else { throw PetError.resource("摘下耳机取消尚未完成的戴入动画") }
        rig.updateComponentVisibility(from: [], to: worn, animate: true)
        guard frame(music: true) == 1, frame() == 1.5, frame() == 2, frame() == 0
        else { throw PetError.resource("戴入完成时音乐已停则不进入循环") }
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
