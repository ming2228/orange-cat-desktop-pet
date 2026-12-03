#include "app.hpp"
#include "model_picker.hpp"
#include "localization.hpp"
#include "size_dialog.hpp"
#include "settings_menu.hpp"
#include <windowsx.h>
#include <wtsapi32.h>
#include <commctrl.h>
namespace cat {

static constexpr UINT trayIconId = 1;
enum Command : UINT {
    Show = 100,
    InputToggle,
    Through,
    Hover,
    FullScreen,
    Password,
    Bubbles,
    Left,
    Right,
    Facing,
    Normal,
    Drag,
    Finish,
    Size,
    InputSettings,
    Guide,
    Login,
    Quit,
    Keyboard = 200,
    Skin = 220,
    Component = 230,
    FPS = 240,
    Position = 250,
    Display = 300,
    Language = 400,
    Models = 500,
    ExternalSkin = 600,
    ExternalComponent = 800
};


App::App(HINSTANCE h, bool isolated, bool offscreen)
    : instance(h), settings(isolated), smoke(offscreen), preview(isolated && !offscreen) {
    if (preview) {
        settings.input = true;
        settings.clickThrough = false;
        settings.passwordPause = false;
        settings.fullScreenHide = true;
        settings.guideCompleted = true;
        settings.position = "center";
    }
    WNDCLASSEXW cls{sizeof(cls)};
    cls.lpfnWndProc = procedure;
    cls.hInstance = instance;
    cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    cls.lpszClassName = L"OrangeCatDesktopPet";
    icon = makeTrayIcon();
    cls.hIcon = cls.hIconSm = icon;
    if (!RegisterClassExW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS)
        throw std::runtime_error("Cannot register window");
    taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    window = CreateWindowExW(WS_EX_TOPMOST | WS_EX_LAYERED | WS_EX_NOREDIRECTIONBITMAP |
                                 (preview ? WS_EX_APPWINDOW : WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE),
                             L"OrangeCatDesktopPet", L"猫咪键盘 · Orange Cat", WS_POPUP, 0, 0, 440, 360,
                             nullptr, nullptr, instance, this);
    if (!window)
        throw std::runtime_error("Cannot create pet window");
    SetLayeredWindowAttributes(window, 0, 255, LWA_ALPHA);
    ShowWindow(window, SW_HIDE);
    renderer = std::make_unique<Renderer>(window, executableDir() / "resources");
    renderer->selectKeyboard(settings.keyboard);
    renderer->selectSkin(settings.skin);
    if (!settings.selectedModel.empty()) {
        try {
            activateModel(settings.selectedModel);
        } catch (const std::exception &) {
            settings.selectedModel.clear();
        }
    }
    if (!smoke) {
        tray();
        input.enable(window, settings.input);
        WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION);
    }
    if (!preview && settings.displayPositions.empty()) {
        auto m = selectedMonitor();
        settings.displayPositions[m.id] = {{"position", settings.position}};
    }
    place();
    applyPointer();
    lastFrame = lastActivity = now();
}
App::~App() {
    closing = true;
    if (trayAdded) {
        NOTIFYICONDATAW n{sizeof(n)};
        n.hWnd = window;
        n.uID = trayIconId;
        Shell_NotifyIconW(NIM_DELETE, &n);
    }
    if (window) {
        input.enable(window, false);
        WTSUnRegisterSessionNotification(window);
        renderer.reset();
        DestroyWindow(window);
    }
    if (icon)
        DestroyIcon(icon);
}
fs::path App::modelDirectory() const {
    return settings.directory.empty() ? executableDir() / "preview-models" : settings.directory / "Models";
}
void App::rememberModel() {
    if (renderer && renderer->external && !settings.selectedModel.empty()) {
        auto &model = *renderer->external;
        settings.modelAppearance[settings.selectedModel] = {{"skin", model.selectedSkin},
                                                            {"components", model.components}};
    }
}
void App::activateModel(const std::string &id) {
    rememberModel();
    if (id.empty())
        renderer->clearModel();
    else {
        renderer->selectModel(modelPackagePath(modelDirectory(), id));
        auto &model = *renderer->external;
        if (settings.modelAppearance.is_object() && settings.modelAppearance.contains(id)) {
            auto state = settings.modelAppearance[id];
            auto appearance = model.manifest.value("appearance", json::object());
            std::string skin = state.value("skin", model.selectedSkin);
            if (skin == "original")
                model.selectedSkin = skin;
            else if (appearance.contains("skins"))
                for (auto &s : appearance["skins"])
                    if (s.at("id") == skin)
                        model.selectedSkin = skin;
            if (state.contains("components") && state["components"].is_array()) {
                model.components.clear();
                if (appearance.contains("components"))
                    for (auto &c : appearance["components"])
                        if (std::find(state["components"].begin(), state["components"].end(), c.at("id")) !=
                            state["components"].end())
                            model.components.insert(c.at("id").get<std::string>());
            }
        }
    }
    settings.selectedModel = id;
    floating.clear();
    musicNotes.clear();
    lastMusic = 0;
}
Monitor App::selectedMonitor() {
    auto list = monitors();
    if (list.empty())
        throw std::runtime_error("No display available");
    for (auto &m : list) {
        if (m.id == settings.monitor)
            return m;
        MONITORINFOEXW info{};
        info.cbSize = sizeof(info);
        if (GetMonitorInfoW(m.handle, &info) && utf8(info.szDevice) == settings.monitor)
            return m;
    }
    return list[0];
}
void App::place() {
    if (editing)
        return;
    auto m = selectedMonitor();
    int margin = MulDiv(8, GetDpiForWindow(window), 96);
    RECT area{m.work.left + margin, m.work.top + margin, m.work.right - margin, m.work.bottom - margin};
    int aw = std::max(1, int(area.right - area.left)), ah = std::max(1, int(area.bottom - area.top));
    int w = std::max(1, std::min({std::clamp(settings.width, 160, 1200), aw, ah * 440 / 360}));
    int h = std::max(1, w * 360 / 440), left = area.left, right = area.right - w, top = area.top,
        bottom = area.bottom - h;
    auto state = settings.displayPositions.is_object() ? settings.displayPositions.value(m.id, json::object())
                                                       : json::object();
    auto position = state.value("position", preview ? std::string("center") : std::string("bottomRight"));
    int x = right, y = bottom;
    if (position == "topLeft") {
        x = left;
        y = top;
    } else if (position == "topRight")
        y = top;
    else if (position == "bottomLeft")
        x = left;
    else if (position == "center") {
        x = (left + right) / 2;
        y = (top + bottom) / 2;
    } else if (position == "free") {
        x = left + int(std::clamp(state.value("x", 1.), 0., 1.) * (right - left));
        y = bottom - int(std::clamp(state.value("y", 0.), 0., 1.) * (bottom - top));
    }
    SetWindowPos(window, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE);
}
void App::finishDrag() {
    if (!editing)
        return;
    RECT r;
    GetWindowRect(window, &r);
    auto actual = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    for (auto &m : monitors())
        if (m.handle == actual) {
            int margin = MulDiv(8, GetDpiForWindow(window), 96);
            int left = m.work.left + margin, top = m.work.top + margin, right = m.work.right - margin,
                bottom = m.work.bottom - margin;
            double x = std::clamp(double(r.left - left) / std::max(1, int(right - left - (r.right - r.left))),
                                  0., 1.);
            double y = std::clamp(
                double(bottom - r.bottom) / std::max(1, int(bottom - top - (r.bottom - r.top))), 0., 1.);
            settings.monitor = m.id;
            settings.position = "free";
            settings.displayPositions[m.id] = {{"position", "free"}, {"x", x}, {"y", y}};
            break;
        }
    editing = false;
    place();
    applyPointer();
    lastMaintain = 0;
}
void App::changeSize() {
    auto width = showSizeDialog(window, settings.width, settings.language, dialogScreen(window));
    if (!width)
        return;
    if (editing)
        finishDrag();
    settings.width = *width;
    place();
    lastFrame = now();
    nextFrame = 0;
}
RECT App::dragBar(bool button) const {
    RECT client;
    GetClientRect(window, &client);
    int dpi = GetDpiForWindow(window), margin = MulDiv(5, dpi, 96), height = MulDiv(30, dpi, 96);
    int width = std::min(int(client.right) - margin * 2, MulDiv(230, dpi, 96)),
        left = (client.right - width) / 2;
    int split = left + width - MulDiv(64, dpi, 96);
    return button ? RECT{split, margin, left + width, margin + height}
                  : RECT{left, margin, split, margin + height};
}
void App::applyPointer() {
    LONG_PTR style = GetWindowLongPtrW(window, GWL_EXSTYLE);
    if (settings.clickThrough && !editing)
        style |= WS_EX_TRANSPARENT;
    else
        style &= ~WS_EX_TRANSPARENT;
    SetWindowLongPtrW(window, GWL_EXSTYLE, style);
    SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}
void App::tray() {
    NOTIFYICONDATAW n{sizeof(n)};
    n.hWnd = window;
    n.uID = trayIconId;
    n.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    n.uCallbackMessage = trayMessage;
    n.hIcon = icon;
    wcscpy_s(n.szTip, L"猫咪键盘 · Orange Cat");
    if (!Shell_NotifyIconW(NIM_ADD, &n))
        return;
    trayAdded = true;
    n.uVersion = NOTIFYICON_VERSION_4;
    Shell_NotifyIconW(NIM_SETVERSION, &n);
}
HMENU App::buildMenu() {
    HMENU root = CreatePopupMenu();
    auto add = [&](HMENU menu, UINT id, const std::wstring &label, bool checked = false,
                   bool enabled = true) {
        AppendMenuW(menu, MF_STRING | (checked ? MF_CHECKED : 0) | (enabled ? 0 : MF_GRAYED), id,
                    label.c_str());
    };
    auto t = [&](const wchar_t *key) { return localize(key, settings.language); };
    auto sub = [&](HMENU parent, const wchar_t *key) {
        auto menu = CreatePopupMenu();
        AppendMenuW(parent, MF_POPUP, reinterpret_cast<UINT_PTR>(menu), t(key).c_str());
        return menu;
    };
    auto sep = [&] { AppendMenuW(root, MF_SEPARATOR, 0, nullptr); };
    add(root, Show, t(settings.visible ? L"隐藏桌宠" : L"显示桌宠"));
    externalSkinIDs.clear();
    externalComponentIDs.clear();
    if (renderer->external) {
        auto &model = *renderer->external;
        auto catalog = model.manifest.value("appearance", json::object());
        auto skins = catalog.value("skins", json::array()),
             components = catalog.value("components", json::array());
        if (skins.empty() && components.empty())
            add(root, 0, t(L"外观"), false, false);
        else {
            auto appearance = sub(root, L"外观");
            if (!skins.empty()) {
                auto menu = sub(appearance, L"皮肤");
                externalSkinIDs = {"original"};
                add(menu, ExternalSkin, t(L"原始外观"), model.selectedSkin == "original");
                for (auto &skin : skins) {
                    externalSkinIDs.push_back(skin.at("id"));
                    add(menu, ExternalSkin + UINT(externalSkinIDs.size() - 1), wide(skin.at("name")),
                        model.selectedSkin == skin.at("id").get<std::string>());
                }
            }
            if (!components.empty()) {
                auto menu = sub(appearance, L"组件");
                for (auto &component : components) {
                    externalComponentIDs.push_back(component.at("id"));
                    add(menu, ExternalComponent + UINT(externalComponentIDs.size() - 1),
                        wide(component.at("name")),
                        model.components.count(component.at("id").get<std::string>()));
                }
            }
        }
    } else {
        auto appearance = sub(root, L"外观"), skins = sub(appearance, L"皮肤"),
             components = sub(appearance, L"组件");
        const char *ids[] = {"orange", "black", "white", "calico"};
        const wchar_t *names[] = {L"橘猫", L"黑猫", L"白猫", L"三花猫"};
        for (int i = 0; i < 4; i++)
            add(skins, Skin + i, t(names[i]), settings.skin == ids[i]);
        add(components, Component + 1, t(L"无麦耳机"), settings.components == 1);
        add(components, Component + 2, t(L"有麦耳机"), settings.components == 2);
    }
    auto hand = sub(root, L"鼠标用手");
    add(hand, Right, t(L"右手操作"), !settings.left);
    add(hand, Left, t(L"左手操作"), settings.left);
    auto keyboard = sub(root, L"键盘类型");
    const char *types[] = {"64", "mac", "84", "87", "100", "104", "108"};
    for (int i = 0; i < 7; i++)
        add(keyboard, Keyboard + i,
            i == 1 ? t(L"Mac 紧凑键盘") : localizedFormat(L"%ld 键", settings.language, {wide(types[i])}),
            settings.keyboard == types[i]);
    auto orientation = sub(root, L"键盘朝向");
    add(orientation, Normal, t(L"正常朝向"), !settings.facing);
    add(orientation, Facing, t(L"朝向屏幕"), settings.facing);
    add(root, Models, t(L"桌宠模型…"));
    sep();
    add(root, Bubbles, t(L"按键气泡"), settings.bubbles);
    add(root, Through, t(L"点击穿透"), settings.clickThrough);
    add(root, Hover, t(L"鼠标移入隐藏"), settings.hoverHide, settings.clickThrough);
    add(root, FullScreen, t(L"全屏时自动隐藏"), settings.fullScreenHide);
    add(root, Password, t(L"密码框暂停监控"), settings.passwordPause);
    add(root, InputToggle, t(L"输入监控"), settings.input);
    add(root, 0,
        L"    " + t(!settings.input   ? L"输入监控已暂停"
                    : input.running() ? L"正在监听鼠标与键盘"
                                      : L"等待输入监听启动"),
        false, false);
    // Windows Raw Input has no macOS TCC authorization panel. Keep the item and mark the boundary.
    add(root, InputSettings, t(L"打开输入监控设置…"), false, false);
    sep();
    auto position = sub(root, L"桌宠位置");
    const char *positions[] = {"topLeft", "topRight", "center", "bottomLeft", "bottomRight", "free"};
    const wchar_t *posNames[] = {L"左上角", L"右上角", L"屏幕中心", L"左下角", L"右下角", L"自由拖动"};
    for (int i = 0; i < 6; i++)
        add(position, i == 5 ? Drag : Position + i, t(posNames[i]),
            settings.displayPositions.value(selectedMonitor().id, json::object())
                    .value("position", preview ? std::string("center") : std::string("bottomRight")) ==
                positions[i]);
    add(root, Size, t(L"桌宠大小…"));
    auto fps = sub(root, L"帧率");
    int rates[] = {30, 60, 90, 0};
    for (int i = 0; i < 4; i++)
        add(fps, FPS + i,
            rates[i] ? localizedFormat(L"%ld 帧", settings.language, {std::to_wstring(rates[i])})
                     : t(L"无限制"),
            settings.fps == rates[i]);
    auto displays = sub(root, L"显示器");
    auto list = monitors();
    auto selected = selectedMonitor();
    for (size_t i = 0; i < list.size(); i++)
        add(displays, Display + UINT(i),
            localizedFormat(L"%@（%ld）", settings.language, {list[i].name, std::to_wstring(i + 1)}),
            selected.handle == list[i].handle);
    sep();
    auto language = sub(root, L"语言");
    const char *langs[] = {"system", "zh-Hans", "zh-Hant", "en"};
    std::wstring titles[] = {t(L"跟随系统"), L"简体中文", L"繁體中文", L"English"};
    for (int i = 0; i < 4; i++)
        add(language, Language + i, titles[i], settings.language == langs[i]);
    add(root, Login, t(L"登录时启动"), loginEnabled());
    add(root, Guide, t(L"使用引导…"));
    add(root, Quit, localizedFormat(L"退出%@", settings.language, {t(L"猫咪键盘")}));
    return root;
}
void App::menu() {
    if (settingsMenuOpen)
        return;
    POINT point{};
    GetCursorPos(&point);
    SetForegroundWindow(window);
    settingsMenuOpen = true;
    UINT id;
    try {
        id = showSettingsMenu(window, point, dialogScreen(window).workArea, Drag,
                              [&] { return buildMenu(); }, [&](UINT option) { command(option); }, [&] { tick(); });
    } catch (...) {
        settingsMenuOpen = false;
        throw;
    }
    settingsMenuOpen = false;
    if (id)
        command(id);
}
void App::command(UINT id) {
    if (id >= Keyboard && id < Keyboard + 7) {
        const char *types[] = {"64", "mac", "84", "87", "100", "104", "108"};
        renderer->selectKeyboard(types[id - Keyboard]);
        settings.keyboard = types[id - Keyboard];
    } else if (id >= Skin && id < Skin + 4) {
        const char *skins[] = {"orange", "black", "white", "calico"};
        renderer->selectSkin(skins[id - Skin]);
        settings.skin = skins[id - Skin];
    } else if (id >= Component && id < Component + 3)
        settings.components = settings.components == int(id - Component) ? 0 : int(id - Component);
    else if (id >= FPS && id < FPS + 4) {
        int rates[] = {30, 60, 90, 0};
        settings.fps = rates[id - FPS];
    } else if (id >= Position && id < Position + 5) {
        const char *positions[] = {"topLeft", "topRight", "center", "bottomLeft", "bottomRight"};
        if (editing)
            finishDrag();
        settings.position = positions[id - Position];
        settings.displayPositions[selectedMonitor().id]["position"] = settings.position;
        place();
    } else if (id >= Display && id < Display + 100) {
        auto list = monitors();
        if (id - Display < list.size()) {
            if (editing)
                finishDrag();
            settings.monitor = list[id - Display].id;
            place();
        }
    } else if (id >= Language && id < Language + 4) {
        const char *langs[] = {"system", "zh-Hans", "zh-Hant", "en"};
        settings.language = langs[id - Language];
    } else if (id >= ExternalSkin && id < ExternalSkin + externalSkinIDs.size() && renderer->external)
        renderer->external->selectedSkin = externalSkinIDs[id - ExternalSkin];
    else if (id >= ExternalComponent && id < ExternalComponent + externalComponentIDs.size() &&
             renderer->external)
        renderer->external->toggleComponent(externalComponentIDs[id - ExternalComponent]);
    else
        switch (id) {
        case Models:
            showModelPicker(
                window, modelDirectory(), settings.selectedModel, settings, dialogScreen(window),
                [&](const std::string &selected) {
                    activateModel(selected);
                    rememberModel();
                    settings.save();
                },
                [&] { tick(); });
            (void)input.read(settings.passwordPause, locked);
            lastFrame = lastActivity = now();
            break;
        case Show:
            if (editing)
                finishDrag();
            settings.visible = !settings.visible;
            break;
        case InputToggle:
            settings.input = !settings.input;
            input.enable(window, settings.input);
            break;
        case Through:
            settings.clickThrough = !settings.clickThrough;
            break;
        case Hover:
            settings.hoverHide = !settings.hoverHide;
            break;
        case FullScreen:
            settings.fullScreenHide = !settings.fullScreenHide;
            break;
        case Password:
            settings.passwordPause = !settings.passwordPause;
            break;
        case Bubbles:
            settings.bubbles = !settings.bubbles;
            break;
        case Left:
            settings.left = true;
            break;
        case Right:
            settings.left = false;
            break;
        case Facing:
            settings.facing = true;
            break;
        case Normal:
            settings.facing = false;
            break;
        case Drag:
            editing = true;
            break;
        case Finish:
            finishDrag();
            break;
        case Size:
            changeSize();
            break;
        case Guide:
            guide();
            break;
        case Login:
            setLoginEnabled(!loginEnabled());
            break;
        case Quit:
            PostMessageW(window, WM_CLOSE, 0, 0);
            return;
        }
    applyPointer();
    rememberModel();
    settings.save();
    lastMaintain = 0;
    nextFrame = 0;
}
void App::guide() {
    if (usageGuide && usageGuide->isOpen()) {
        usageGuide->show();
        return;
    }
    guideKeyboard = guideMouse = false;
    usageGuide = std::make_unique<UsageGuide>(
        window, settings.language,
        [&] {
            settings.input = true;
            input.enable(window, true);
            settings.save();
        },
        [&] {
            settings.guideCompleted = true;
            settings.save();
        });
    usageGuide->update(settings.language, settings.input, input.running(), false, false, false);
}
void App::maintain() {
    double t = now();
    if (t - lastMaintain < .08)
        return;
    lastMaintain = t;
    fullscreen =
        settings.fullScreenHide && fullScreenOn(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), window);
    POINT pointer;
    GetCursorPos(&pointer);
    RECT bounds;
    GetWindowRect(window, &bounds);
    auto state = Visibility::decide(settings.visible, settings.fullScreenHide, fullscreen, settings.hoverHide,
                                    PtInRect(&bounds, pointer), settings.clickThrough, editing, locked);
    bool wasHoverHidden = hoverFade.hidden();
    hoverFade.setHidden(state.hoverHidden, t);
    if (!wasHoverHidden && state.hoverHidden)
        floating.clear();
    if (state.visible != actualVisible) {
        actualVisible = state.visible;
        ShowWindow(window, state.visible ? SW_SHOWNOACTIVATE : SW_HIDE);
        if (!state.visible)
            floating.clear();
        lastFrame = t;
    }
    if (t - lastAudio >= .5) {
        lastAudio = t;
        audio = (renderer->external ? renderer->external->observesMusic() : settings.components) &&
                        actualVisible && !hoverFade.hidden()
                    ? audioActivity()
                    : AudioActivity{};
        if (!actualVisible || hoverFade.hidden())
            lastMusic = 0;
        if (audio.output)
            lastMusic = t;
    }
}
void App::tick() {
    maintain();
    double t = now();
    renderer->setOpacity(hoverFade.opacity(t));
    Input sample = input.read(settings.passwordPause, locked);
    if (usageGuide)
        usageGuide->update(settings.language, settings.input, input.running(),
                           !sample.protectedInput && guideKeyboard, !sample.protectedInput && guideMouse,
                           true);
    guideKeyboard = guideMouse = false;
    bool music = (renderer->external ? renderer->external->observesMusic() : settings.components) &&
                 lastMusic > 0 && t - lastMusic <= .85;
    if (sample.active() || music || (!renderer->external && settings.components == 2 && audio.microphone) ||
        (renderer->external && renderer->external->hasPendingComponentAnimation()))
        lastActivity = t;
    bool sleeping = t - lastActivity >= 10;
    if (sleeping || sample.protectedInput)
        floating.clear();
    float dt = float(std::clamp(t - lastFrame, 0., .1));
    lastFrame = t;
    float oldSleep = sleepProgress;
    sleepProgress = std::clamp(sleepProgress + (sleeping ? dt / .85f : -dt / .55f), 0.f, 1.f);
    bool awake = !sleeping && oldSleep == 0;
    Input renderInput = wake.filter(sample, awake);
    int limit = sleepProgress == 1 ? 15 : settings.fps;
    if (!actualVisible || hoverFade.hidden()) {
        nextFrame = 0;
        accumulatedInput = {};
        renderedAt = 0;
        sleepIcons.clear();
        musicNotes.clear();
        return;
    }
    // Accumulate short presses until the next rendered frame, instead of losing them at lower FPS.
    auto &accumulated = accumulatedInput;
    if (renderInput.protectedInput || !awake)
        accumulated = {};
    for (auto &p : renderInput.presses)
        if (accumulated.presses.size() < 64)
            accumulated.presses.push_back(p);
    accumulated.dx += renderInput.dx;
    accumulated.dy += renderInput.dy;
    accumulated.clicks |= renderInput.clicks;
    accumulated.keys = renderInput.keys;
    accumulated.buttons = renderInput.buttons;
    accumulated.protectedInput = renderInput.protectedInput;
    if (limit && t < nextFrame)
        return;
    float renderDt = renderedAt ? float(std::clamp(t - renderedAt, 0., .1)) : 1.f / 60;
    renderedAt = t;
    if (limit) {
        double step = 1. / limit;
        if (nextFrame == 0 || t - nextFrame > 1)
            nextFrame = t;
        nextFrame += (std::floor((t - nextFrame) / step) + 1) * step;
    } else
        nextFrame = 0;
    Pose pose = motion.update(renderer->scene, renderer->keyboard, accumulated, renderDt, sleepProgress,
                              settings.left, settings.facing, settings.bubbles,
                              renderer->external ? renderer->external->workstationScale : 1);
    renderer->updateModel(pose, renderDt, sleepProgress, music);
    accumulated = {};
    RECT rect;
    GetClientRect(window, &rect);
    M4 cam = camera(float(rect.right) / rect.bottom);
    float scale = float(GetDpiForWindow(window)) / 96, viewWidth = rect.right / scale,
          viewHeight = rect.bottom / scale;
    floating.erase(
        std::remove_if(floating.begin(), floating.end(), [&](auto &f) { return t - f.born >= .620; }),
        floating.end());
    for (auto &b : pose.bubbles) {
        if (viewWidth <= 8)
            break;
        if (floating.size() >= 8)
            floating.erase(floating.begin());
        auto label = wide(b.label);
        auto bounds = renderer->bubbleSize(label, viewWidth);
        auto point = renderer->project(b.point + V3{0, .14f, 0}, cam);
        float margin = std::min(viewWidth / 2, bounds.x / 2 + 4),
              ceiling = viewHeight - std::ceil(bounds.y * 1.9f);
        V2 anchor{std::clamp(point.first / scale, margin, viewWidth - margin),
                  std::min(ceiling, viewHeight - point.second / scale)};
        for (auto i = floating.rbegin(); i != floating.rend(); ++i) {
            float gap = std::max(bounds.y, i->bounds.y) + 4;
            if (std::abs(anchor.x - i->anchor.x) < (bounds.x + i->bounds.x) / 2 + 3 &&
                std::abs(anchor.y - i->anchor.y) < gap)
                anchor.y = std::min(ceiling, i->anchor.y + gap);
        }
        floating.push_back({label, anchor, bounds, t});
    }
    std::vector<Overlay> overlays;
    for (auto &f : floating) {
        auto frame = animateBubble(f.anchor, f.bounds, t - f.born);
        Overlay o{f.label,     frame.anchor.x * scale, rect.bottom - frame.anchor.y * scale,
                  frame.alpha, frame.scale * scale,    true};
        o.boxWidth = f.bounds.x;
        o.boxHeight = f.bounds.y;
        overlays.push_back(o);
    }
    if (sleeping && sleepProgress == 1) {
        auto icons = renderer->sleepOverlays(sleepIcons, pose, t, float(GetDpiForWindow(window)) / 96);
        overlays.insert(overlays.end(), icons.begin(), icons.end());
    } else
        sleepIcons.clear();
    auto notes = renderer->musicNoteOverlays(musicNotes, pose, settings.components, music, t, scale);
    overlays.insert(overlays.end(), notes.begin(), notes.end());
    if (editing) {
        for (bool button : {false, true}) {
            auto r = dragBar(button);
            Overlay o{localize(button ? L"完成" : L"↔ 按住拖动", settings.language),
                      float(r.left + r.right) / 2, float(r.top + r.bottom) / 2};
            o.artwork = button ? OverlayArtwork::DragButton : OverlayArtwork::DragHandle;
            o.boxWidth = float(r.right - r.left);
            o.boxHeight = float(r.bottom - r.top);
            overlays.push_back(o);
        }
    }
    float targetMouth = 0;
    if (!renderer->external && settings.components == 2 && audio.microphone && sleepProgress == 0) {
        mouthPhase = std::fmod(mouthPhase + renderDt, 2.);
        float pulse = .5f + .5f * std::cos(float(mouthPhase) * 7 * pi);
        targetMouth = pulse * pulse * (.8f + .18f * std::sin(float(mouthPhase) * 3 * pi));
    } else
        mouthPhase = 0;
    mouth = damp(mouth, targetMouth, targetMouth > mouth ? 38 : 24, renderDt);
    pose.frame.mouth = mouth < .025f ? 0 : mouth;
    renderer->draw(pose, settings.components, overlays);
}
LRESULT CALLBACK App::procedure(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    App *app = reinterpret_cast<App *>(GetWindowLongPtrW(w, GWLP_USERDATA));
    if (m == WM_NCCREATE) {
        app = static_cast<App *>(reinterpret_cast<CREATESTRUCTW *>(lp)->lpCreateParams);
        app->window = w;
        SetWindowLongPtrW(w, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(app));
    }
    if (app) {
        try {
            return app->message(m, wp, lp);
        } catch (const std::exception &e) {
            MessageBoxW(w, wide(e.what()).c_str(), L"Orange Cat", MB_OK | MB_ICONERROR);
        }
    }
    return DefWindowProcW(w, m, wp, lp);
}
LRESULT App::message(UINT m, WPARAM wp, LPARAM lp) {
    if (m == taskbarCreated && !smoke) {
        trayAdded = false;
        tray();
        return 0;
    }
    switch (m) {
    case WM_COMMAND:
        command(LOWORD(wp));
        return 0;
    case WM_INPUT: {
        auto activity = input.accept(reinterpret_cast<HRAWINPUT>(lp));
        // Preserve the background state at event delivery, before another window can activate.
        if (GET_RAWINPUT_CODE_WPARAM(wp) == RIM_INPUTSINK) {
            guideKeyboard |= bool(activity & 1);
            guideMouse |= bool(activity & 2);
        }
        return DefWindowProcW(window, m, wp, lp);
    }
    case WM_INPUT_DEVICE_CHANGE:
        if (wp == GIDC_REMOVAL)
            input.removeDevice(reinterpret_cast<HANDLE>(lp));
        return 0;
    case trayMessage:
        if (LOWORD(lp) == WM_CONTEXTMENU || LOWORD(lp) == WM_RBUTTONUP || LOWORD(lp) == NIN_SELECT ||
            LOWORD(lp) == NIN_KEYSELECT)
            menu();
        return 0;
    case WM_CONTEXTMENU:
        menu();
        return 0;
    case WM_LBUTTONDOWN:
        if (editing) {
            POINT point{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
            auto button = dragBar(true), handle = dragBar();
            if (PtInRect(&button, point))
                command(Finish);
            else if (PtInRect(&handle, point)) {
                ReleaseCapture();
                SendMessageW(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
            }
        }
        return 0;
    case WM_EXITSIZEMOVE:
        return 0;
    case WM_DPICHANGED:
        if (!editing)
            place();
        return 0;
    case WM_SIZE:
        if (renderer && LOWORD(lp) && HIWORD(lp))
            renderer->resize(LOWORD(lp), HIWORD(lp));
        return 0;
    case WM_DISPLAYCHANGE:
        place();
        return 0;
    case WM_WTSSESSION_CHANGE:
        if (wp == WTS_SESSION_LOCK)
            locked = true;
        if (wp == WTS_SESSION_UNLOCK) {
            locked = false;
            lastActivity = now();
        }
        lastMaintain = 0;
        return 0;
    case WM_MOUSEACTIVATE:
        return preview ? MA_ACTIVATE : MA_NOACTIVATE;
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT paint;
        BeginPaint(window, &paint);
        EndPaint(window, &paint);
        return 0;
    }
    case WM_CLOSE:
        if (!smoke)
            settings.save();
        PostQuitMessage(0);
        return 0;
    case WM_DESTROY:
        return 0;
    }
    return DefWindowProcW(window, m, wp, lp);
}
int App::run() {
    maintain();
    if (!settings.guideCompleted)
        PostMessageW(window, WM_COMMAND, Guide, 0);
    MSG msg{};
    while (!closing) {
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                closing = true;
                break;
            }
            if (msg.message == WM_COMMAND && msg.hwnd == window) {
                try {
                    command(LOWORD(msg.wParam));
                } catch (const std::exception &e) {
                    MessageBoxW(window, wide(e.what()).c_str(), L"Orange Cat", MB_OK | MB_ICONERROR);
                }
                continue;
            }
            if (usageGuide && usageGuide->dispatch(msg))
                continue;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        if (!closing)
            tick();
        DWORD delay = 50;
        if (actualVisible) {
            if (hoverFade.hidden())
                delay = hoverFade.animating(now()) ? 8 : 50;
            else
                delay =
                    nextFrame > now() ? DWORD(std::clamp(std::ceil((nextFrame - now()) * 1000), 1., 16.)) : 0;
        }
        MsgWaitForMultipleObjectsEx(0, nullptr, delay, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    }
    return 0;
}
int App::smokeTest(const fs::path &output, const fs::path &example) {
    fs::create_directories(output);
    fs::create_directories(output / "menus");
    std::function<json(HMENU)> menuJSON = [&](HMENU menu) {
        json rows = json::array();
        for (int i = 0; i < GetMenuItemCount(menu); i++) {
            wchar_t label[512]{};
            MENUITEMINFOW info{sizeof(info)};
            info.fMask = MIIM_STRING | MIIM_FTYPE | MIIM_STATE | MIIM_SUBMENU | MIIM_ID;
            info.dwTypeData = label;
            info.cch = 512;
            GetMenuItemInfoW(menu, i, TRUE, &info);
            json row = {{"label", utf8(label)},
                        {"separator", bool(info.fType & MFT_SEPARATOR)},
                        {"enabled", !(info.fState & MFS_DISABLED)},
                        {"checked", bool(info.fState & MFS_CHECKED)}};
            if (info.hSubMenu)
                row["children"] = menuJSON(info.hSubMenu);
            rows.push_back(row);
        }
        return rows;
    };
    auto previousLanguage = settings.language;
    for (auto language : {"zh-Hans", "zh-Hant", "en"}) {
        settings.language = language;
        auto menu = buildMenu();
        std::ofstream(output / "menus" / (std::string(language) + ".json")) << menuJSON(menu).dump(2);
        DestroyMenu(menu);
    }
    settings.language = previousLanguage;
    fs::create_directories(output / "sizes");
    for (int size : {160, 900, 1200, 440, 1200, 160, 440}) {
        SetWindowPos(window, nullptr, 0, 0, size, size * 360 / 440,
                     SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER);
        Motion motion;
        auto pose = motion.update(renderer->scene, renderer->keyboard, {}, 0, 0, false, false, false);
        renderer->draw(pose, 0, {}, false);
        renderer->snapshot(output / "sizes" / (std::to_string(size) + ".png"));
        renderer->draw(pose, 0, {}, true);
    }
    renderer->resize(440, 360);
    Motion test;
    auto capture = [&](const char *name, Input input, float sleep, int components = 0) {
        Pose pose =
            test.update(renderer->scene, renderer->keyboard, input, 1.f / 30, sleep, false, false, true);
        renderer->draw(pose, components, {}, false);
        renderer->snapshot(output / (std::string(name) + ".png"));
    };
    capture("idle", {}, 0);
    Input active;
    active.keys = {"KeyW"};
    active.presses = {"KeyW"};
    active.dx = 28;
    active.dy = -11;
    active.buttons = active.clicks = 1;
    capture("input", active, 0);
    capture("sleep", {}, 1);
    {
        fs::create_directories(output / "effects");
        Motion sleepingMotion;
        auto pose = sleepingMotion.update(renderer->scene, renderer->keyboard, {}, 0, 1, false, false, false);
        SleepIcons icons;
        renderer->sleepOverlays(icons, pose, 0);
        for (auto frame :
             {std::pair{"sleep-036", .36}, std::pair{"sleep-142", 1.42}, std::pair{"sleep-247", 2.47}}) {
            auto images = renderer->sleepOverlays(icons, pose, frame.second);
            renderer->draw(pose, 0, images, false);
            renderer->snapshot(output / "effects" / (std::string(frame.first) + ".png"));
        }
        icons.clear();
        auto bounds = renderer->bubbleSize(L"W", 440), longBounds = renderer->bubbleSize(L"Backspace", 440);
        for (auto frame : {std::pair{"bubble-W", bounds}, std::pair{"bubble-Backspace", longBounds}}) {
            Overlay bubble{frame.first == std::string("bubble-W") ? L"W" : L"Backspace", 220, 90, 1, 1, true};
            bubble.boxWidth = frame.second.x;
            bubble.boxHeight = frame.second.y;
            renderer->draw(pose, 0, {bubble}, false);
            renderer->snapshot(output / "effects" / (std::string(frame.first) + ".png"));
        }
        Overlay note{L"♪", 220, 90, 1, 1, false};
        note.artwork = OverlayArtwork::MusicNote;
        note.extent = 20;
        renderer->draw(pose, 1, {note}, false);
        renderer->snapshot(output / "effects" / "music-note.png");
        renderer->draw(pose, 0, {}, false);
        renderer->snapshot(output / "effects" / "sleep-cleared.png");
        renderer->setOpacity(.5f);
        renderer->setOpacity(0);
        renderer->setOpacity(1);
    }
    for (auto type : {"64", "mac", "84", "87", "100", "104", "108"}) {
        renderer->selectKeyboard(type);
        capture((std::string("keyboard-") + type).c_str(), active, 0);
    }
    for (auto skin : {"orange", "black", "white", "calico"}) {
        renderer->selectSkin(skin);
        capture((std::string("skin-") + skin).c_str(), {}, 0);
    }
    capture("headphones", {}, 0, 1);
    capture("headset", {}, 0, 2);
    if (!example.empty()) {
        renderer->selectModel(example);
        for (auto name : {"external-idle", "external-input", "external-sleep"}) {
            float sleep = std::string(name) == "external-sleep" ? 1 : 0;
            Input in = std::string(name) == "external-input" ? active : Input{};
            for (int i = 0; i < 30; i++) {
                auto pose = test.update(renderer->scene, renderer->keyboard, in, 1.f / 30, sleep, false,
                                        false, false, renderer->external->workstationScale);
                renderer->updateModel(pose, 1.f / 30, sleep, false);
                renderer->draw(pose, 0, {}, false);
            }
            renderer->snapshot(output / (std::string(name) + ".png"));
        }
        renderer->clearModel();
        capture("restored-cat", {}, 0);
    }
    auto dogOutput = output / "yellow-dog";
    fs::create_directories(dogOutput);
    activateModel(yellowDogModel);
    renderer->selectKeyboard("84");
    Motion dogMotion;
    auto captureDog = [&](const char *name, const Input &in, float sleep, bool accessories) {
        Pose pose;
        for (int i = 0; i < 12; i++) {
            pose = dogMotion.update(renderer->scene, renderer->keyboard, in, 1.f / 30, sleep, false,
                                    false, false, renderer->external->workstationScale);
            renderer->updateModel(pose, 1.f / 30, sleep, accessories);
        }
        MusicNotes notes;
        renderer->musicNoteOverlays(notes, pose, 0, accessories, 1.);
        auto overlays = renderer->musicNoteOverlays(notes, pose, 0, accessories, 1.40);
        if (accessories && overlays.size() != 2)
            throw std::runtime_error("Yellow Dog headphones did not emit music notes");
        renderer->draw(pose, 0, overlays, false);
        renderer->snapshot(dogOutput / (std::string(name) + ".png"));
    };
    captureDog("idle", {}, 0, false);
    captureDog("input", active, 0, false);
    captureDog("sleep", {}, 1, false);
    for (auto id : {"face-mask", "delivery-box", "helmet", "headphones"})
        renderer->external->toggleComponent(id);
    captureDog("accessories", {}, 0, true);
    activateModel("");
    activateModel(yellowDogModel);
    if (renderer->external->components.size() != 4 || !renderer->external->musicNotePositions())
        throw std::runtime_error("Yellow Dog appearance did not restore after switching models");
    activateModel("");
    std::ofstream(output / "result.json") << json({{"ok", true},
                                                   {"renderer", "Direct3D 11 + DirectComposition"},
                                                   {"keyboardLayouts", 7},
                                                   {"skins", 4},
                                                   {"samples", example.empty() ? 16 : 20},
                                                   {"externalModel", !example.empty()},
                                                   {"builtInYellowDog", true}})
                                                 .dump(2);
    return 0;
}
} // namespace cat
