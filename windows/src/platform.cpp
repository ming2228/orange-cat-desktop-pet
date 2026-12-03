#include "platform.hpp"
#include <shlobj.h>
#include <uiautomation.h>
#include <mmdeviceapi.h>
#include <audiopolicy.h>
#include <dwmapi.h>
#include <chrono>
namespace cat {
Settings::Settings(bool isolated) {
    if (isolated)
        return;
    PWSTR p = nullptr;
    check(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &p), "Local settings directory");
    directory = fs::path(p) / "OrangeCat";
    CoTaskMemFree(p);
    try {
        auto j = readJson(directory / "settings.json", 64 * 1024);
#define READ(name) name = j.value(#name, name)
        READ(visible);
        READ(input);
        READ(clickThrough);
        READ(hoverHide);
        READ(fullScreenHide);
        READ(passwordPause);
        READ(left);
        READ(facing);
        READ(bubbles);
        READ(width);
        READ(fps);
        READ(components);
        READ(keyboard);
        READ(skin);
        READ(language);
        READ(monitor);
        READ(position);
        READ(freeX);
        READ(freeY);
        READ(guideCompleted);
        READ(selectedModel);
        READ(modelAppearance);
        READ(displayPositions);
#undef READ
    } catch (const std::exception &) {
    }
    width = std::clamp(width, 160, 1200);
    if (fps != 0 && fps != 30 && fps != 60 && fps != 90)
        fps = 0;
    components = std::clamp(components, 0, 2);
    if (!displayPositions.is_object())
        displayPositions = json::object();
    if (!std::set<std::string>{"64", "mac", "84", "87", "100", "104", "108"}.count(keyboard))
        keyboard = "64";
    if (!std::set<std::string>{"orange", "black", "white", "calico"}.count(skin))
        skin = "orange";
}
void Settings::save() const {
    if (directory.empty())
        return;
    json j;
#define WRITE(name) j[#name] = name
    WRITE(visible);
    WRITE(input);
    WRITE(clickThrough);
    WRITE(hoverHide);
    WRITE(fullScreenHide);
    WRITE(passwordPause);
    WRITE(left);
    WRITE(facing);
    WRITE(bubbles);
    WRITE(width);
    WRITE(fps);
    WRITE(components);
    WRITE(keyboard);
    WRITE(skin);
    WRITE(language);
    WRITE(monitor);
    WRITE(position);
    WRITE(freeX);
    WRITE(freeY);
    WRITE(guideCompleted);
    WRITE(selectedModel);
    WRITE(modelAppearance);
    WRITE(displayPositions);
#undef WRITE
    fs::create_directories(directory);
    auto temp = directory / L"settings.tmp";
    {
        std::ofstream f(temp, std::ios::binary | std::ios::trunc);
        if (!f)
            throw std::runtime_error("Cannot save settings");
        f << j.dump(2);
        f.flush();
        if (!f)
            throw std::runtime_error("Cannot write settings");
    }
    if (!MoveFileExW(temp.c_str(), (directory / L"settings.json").c_str(),
                     MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
        throw std::runtime_error("Cannot commit settings");
}
std::string keyCode(USHORT scan, USHORT flags, USHORT vk) {
    if (scan == KEYBOARD_OVERRUN_MAKE_CODE || vk >= 0xff)
        return {};
    if (vk == VK_NUMLOCK)
        return "NumLock";
    if (vk == VK_SNAPSHOT)
        return "PrintScreen";
    if (!scan) {
        auto mapped = MapVirtualKeyW(vk, MAPVK_VK_TO_VSC_EX);
        flags &= ~(RI_KEY_E0 | RI_KEY_E1);
        scan = USHORT(mapped & 0xff);
        if ((mapped >> 8) == 0xe0)
            flags |= RI_KEY_E0;
        // Some keyboard layouts return only the low byte even for navigation keys.
        switch (vk) {
        case VK_INSERT:
        case VK_DELETE:
        case VK_HOME:
        case VK_END:
        case VK_PRIOR:
        case VK_NEXT:
        case VK_LEFT:
        case VK_RIGHT:
        case VK_UP:
        case VK_DOWN:
        case VK_DIVIDE:
        case VK_RCONTROL:
        case VK_RMENU:
        case VK_LWIN:
        case VK_RWIN:
        case VK_APPS:
            flags |= RI_KEY_E0;
            break;
        }
    }
    bool e0 = flags & RI_KEY_E0;
    static const std::map<int, std::string> map = {{1, "Escape"},
                                                   {2, "Digit1"},
                                                   {3, "Digit2"},
                                                   {4, "Digit3"},
                                                   {5, "Digit4"},
                                                   {6, "Digit5"},
                                                   {7, "Digit6"},
                                                   {8, "Digit7"},
                                                   {9, "Digit8"},
                                                   {10, "Digit9"},
                                                   {11, "Digit0"},
                                                   {12, "Minus"},
                                                   {13, "Equal"},
                                                   {14, "Backspace"},
                                                   {15, "Tab"},
                                                   {16, "KeyQ"},
                                                   {17, "KeyW"},
                                                   {18, "KeyE"},
                                                   {19, "KeyR"},
                                                   {20, "KeyT"},
                                                   {21, "KeyY"},
                                                   {22, "KeyU"},
                                                   {23, "KeyI"},
                                                   {24, "KeyO"},
                                                   {25, "KeyP"},
                                                   {26, "BracketLeft"},
                                                   {27, "BracketRight"},
                                                   {28, "Enter"},
                                                   {29, "ControlLeft"},
                                                   {30, "KeyA"},
                                                   {31, "KeyS"},
                                                   {32, "KeyD"},
                                                   {33, "KeyF"},
                                                   {34, "KeyG"},
                                                   {35, "KeyH"},
                                                   {36, "KeyJ"},
                                                   {37, "KeyK"},
                                                   {38, "KeyL"},
                                                   {39, "Semicolon"},
                                                   {40, "Quote"},
                                                   {41, "Backquote"},
                                                   {42, "ShiftLeft"},
                                                   {43, "Backslash"},
                                                   {44, "KeyZ"},
                                                   {45, "KeyX"},
                                                   {46, "KeyC"},
                                                   {47, "KeyV"},
                                                   {48, "KeyB"},
                                                   {49, "KeyN"},
                                                   {50, "KeyM"},
                                                   {51, "Comma"},
                                                   {52, "Period"},
                                                   {53, "Slash"},
                                                   {54, "ShiftRight"},
                                                   {55, "NumpadMultiply"},
                                                   {56, "AltLeft"},
                                                   {57, "Space"},
                                                   {58, "CapsLock"},
                                                   {59, "F1"},
                                                   {60, "F2"},
                                                   {61, "F3"},
                                                   {62, "F4"},
                                                   {63, "F5"},
                                                   {64, "F6"},
                                                   {65, "F7"},
                                                   {66, "F8"},
                                                   {67, "F9"},
                                                   {68, "F10"},
                                                   {69, "NumLock"},
                                                   {70, "ScrollLock"},
                                                   {71, "Numpad7"},
                                                   {72, "Numpad8"},
                                                   {73, "Numpad9"},
                                                   {74, "NumpadSubtract"},
                                                   {75, "Numpad4"},
                                                   {76, "Numpad5"},
                                                   {77, "Numpad6"},
                                                   {78, "NumpadAdd"},
                                                   {79, "Numpad1"},
                                                   {80, "Numpad2"},
                                                   {81, "Numpad3"},
                                                   {82, "Numpad0"},
                                                   {83, "NumpadDecimal"},
                                                   {86, "IntlBackslash"},
                                                   {87, "F11"},
                                                   {88, "F12"}};
    if (vk == VK_PAUSE)
        return "Pause";
    if (e0) {
        static const std::map<int, std::string> extended = {
            {28, "NumpadEnter"}, {29, "ControlRight"}, {53, "NumpadDivide"}, {55, "PrintScreen"},
            {56, "AltRight"},    {71, "Home"},         {72, "ArrowUp"},      {73, "PageUp"},
            {75, "ArrowLeft"},   {77, "ArrowRight"},   {79, "End"},          {80, "ArrowDown"},
            {81, "PageDown"},    {82, "Insert"},       {83, "Delete"},       {91, "MetaLeft"},
            {92, "MetaRight"},   {93, "ContextMenu"}};
        auto i = extended.find(scan);
        return i == extended.end() ? "" : i->second;
    }
    if (vk >= VK_F13 && vk <= VK_F24)
        return "F" + std::to_string(vk - VK_F1 + 1);
    auto i = map.find(scan);
    return i == map.end() ? "" : i->second;
}
DesktopInput::DesktopInput() : protection(std::make_shared<Protection>()) {
    auto shared = protection;
    std::thread([shared] {
        HRESULT initialized = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        Com<IUIAutomation> automation;
        CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&automation));
        while (!shared->stop) {
            if (!shared->monitor) {
                std::this_thread::sleep_for(std::chrono::milliseconds(100));
                continue;
            }
            bool password = false;
            bool known = false;
            if (automation) {
                Com<IUIAutomationElement> element;
                if (SUCCEEDED(automation->GetFocusedElement(&element)) && element) {
                    BOOL value = FALSE;
                    if (SUCCEEDED(element->get_CurrentIsPassword(&value))) {
                        password = value;
                        known = true;
                    }
                }
            }
            shared->password = password || !known;
            shared->sample = now();
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
        automation.Reset();
        if (SUCCEEDED(initialized))
            CoUninitialize();
    }).detach();
}
DesktopInput::~DesktopInput() {
    protection->stop = true;
}
bool RawKeyboardState::press(HANDLE device, const std::string &key) {
    auto &devices = devicesByKey[key];
    return devices.insert(device).second && devices.size() == 1;
}
bool RawKeyboardState::release(HANDLE device, const std::string &key) {
    auto it = devicesByKey.find(key);
    if (it == devicesByKey.end() || !it->second.erase(device) || !it->second.empty())
        return false;
    devicesByKey.erase(it);
    return true;
}
void RawKeyboardState::removeDevice(HANDLE device) {
    for (auto it = devicesByKey.begin(); it != devicesByKey.end();) {
        it->second.erase(device);
        if (it->second.empty())
            it = devicesByKey.erase(it);
        else
            ++it;
    }
}
void DesktopInput::enable(HWND window, bool value) {
    if (enabled == value)
        return;
    RAWINPUTDEVICE devices[] = {
        {1, 2, value ? DWORD(RIDEV_INPUTSINK) : DWORD(RIDEV_REMOVE), value ? window : nullptr},
        {1, 6, value ? DWORD(RIDEV_INPUTSINK | RIDEV_DEVNOTIFY) : DWORD(RIDEV_REMOVE),
         value ? window : nullptr}};
    if (!RegisterRawInputDevices(devices, 2, sizeof(RAWINPUTDEVICE)))
        throw std::runtime_error("Cannot register keyboard and mouse input");
    enabled = value;
    pending = {};
    held.clear();
    mouseMotion.clear();
}
void DesktopInput::removeDevice(HANDLE device) {
    held.removeDevice(device);
    std::erase_if(pending.keys, [&](const auto &key) { return !held.contains(key); });
}
uint8_t DesktopInput::accept(HRAWINPUT handle) {
    uint8_t activity = 0;
    if (!enabled)
        return 0;
    UINT size = 0;
    if (GetRawInputData(handle, RID_INPUT, nullptr, &size, sizeof(RAWINPUTHEADER)) != 0 || size > 65536)
        return 0;
    std::vector<uint8_t> data(size);
    if (GetRawInputData(handle, RID_INPUT, data.data(), &size, sizeof(RAWINPUTHEADER)) != size)
        return 0;
    auto &raw = *reinterpret_cast<RAWINPUT *>(data.data());
    if (raw.header.dwType == RIM_TYPEKEYBOARD) {
        auto &k = raw.data.keyboard;
        auto code = keyCode(k.MakeCode, k.Flags, k.VKey);
        if (code.empty())
            return 0;
        if (k.Flags & RI_KEY_BREAK) {
            if (held.release(raw.header.hDevice, code))
                std::erase(pending.keys, code);
        } else if (held.press(raw.header.hDevice, code)) {
            activity |= 1;
            pending.keys.push_back(code);
            if (pending.presses.size() < 64)
                pending.presses.push_back(code);
        }
    }
    if (raw.header.dwType == RIM_TYPEMOUSE) {
        auto &m = raw.data.mouse;
        RECT primary{0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
        RECT desktop{GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN), 0, 0};
        desktop.right = desktop.left + GetSystemMetrics(SM_CXVIRTUALSCREEN);
        desktop.bottom = desktop.top + GetSystemMetrics(SM_CYVIRTUALSCREEN);
        auto delta = mouseMotion.update(m.usFlags, m.lLastX, m.lLastY, primary, desktop);
        if (delta.x || delta.y)
            activity |= 2;
        pending.dx += delta.x;
        pending.dy += delta.y;
        for (auto pair : {std::pair<USHORT, int>{RI_MOUSE_LEFT_BUTTON_DOWN, 1},
                          {RI_MOUSE_RIGHT_BUTTON_DOWN, 2},
                          {RI_MOUSE_MIDDLE_BUTTON_DOWN, 4}}) {
            if (m.usButtonFlags & pair.first) {
                pending.buttons |= pair.second;
                pending.clicks |= pair.second;
            }
            if (m.usButtonFlags & (pair.first << 1))
                pending.buttons &= ~pair.second;
        }
    }
    return activity;
}
Input DesktopInput::read(bool pause, bool locked) {
    protection->monitor = enabled && pause && !locked;
    bool protect = locked || (enabled && pause && (protection->password || now() - protection->sample > 1));
    if (protect) {
        pending = {};
        held.clear();
        mouseMotion.clear();
        Input out;
        out.protectedInput = true;
        return out;
    }
    auto out = pending;
    pending.presses.clear();
    pending.clicks = 0;
    pending.dx = pending.dy = 0;
    return out;
}
RECT DialogScreen::centeredBounds(SIZE size) const {
    LONG width = std::clamp(size.cx, 1L, workArea.right - workArea.left);
    LONG height = std::clamp(size.cy, 1L, workArea.bottom - workArea.top);
    LONG x = bounds.left + (bounds.right - bounds.left - width) / 2;
    LONG y = bounds.top + (bounds.bottom - bounds.top - height) / 2;
    x = std::clamp(x, workArea.left, workArea.right - width);
    y = std::clamp(y, workArea.top, workArea.bottom - height);
    return {x, y, x + width, y + height};
}
void DialogScreen::center(HWND window, SIZE size) const {
    const auto bounds = centeredBounds(size);
    SetWindowPos(window, nullptr, bounds.left, bounds.top, bounds.right - bounds.left,
                 bounds.bottom - bounds.top, SWP_NOZORDER | SWP_NOACTIVATE);
}
DialogScreen dialogScreen(HWND owner) {
    POINT point{};
    const auto monitor = GetCursorPos(&point) ? MonitorFromPoint(point, MONITOR_DEFAULTTONEAREST)
                                             : MonitorFromWindow(owner, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!GetMonitorInfoW(monitor, &info))
        info.rcMonitor = {0, 0, GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)};
    if (IsRectEmpty(&info.rcWork))
        info.rcWork = info.rcMonitor;
    return {info.rcMonitor, info.rcWork};
}
std::vector<Monitor> monitors() {
    std::vector<Monitor> result;
    EnumDisplayMonitors(
        nullptr, nullptr,
        [](HMONITOR m, HDC, LPRECT, LPARAM p) -> BOOL {
            MONITORINFOEXW info{};
            info.cbSize = sizeof(info);
            if (GetMonitorInfoW(m, &info)) {
                Monitor out{m, info.rcMonitor, info.rcWork, info.szDevice, utf8(info.szDevice)};
                DISPLAY_DEVICEW d{};
                d.cb = sizeof(d);
                if (EnumDisplayDevicesW(info.szDevice, 0, &d, 0))
                    out.name = d.DeviceString;
                reinterpret_cast<std::vector<Monitor> *>(p)->push_back(out);
            }
            return TRUE;
        },
        reinterpret_cast<LPARAM>(&result));
    UINT pathCount = 0, modeCount = 0;
    if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &pathCount, &modeCount) == ERROR_SUCCESS) {
        std::vector<DISPLAYCONFIG_PATH_INFO> paths(pathCount);
        std::vector<DISPLAYCONFIG_MODE_INFO> modes(modeCount);
        if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &pathCount, paths.data(), &modeCount, modes.data(),
                               nullptr) == ERROR_SUCCESS) {
            for (UINT i = 0; i < pathCount; i++) {
                const auto &path = paths[i];
                DISPLAYCONFIG_SOURCE_DEVICE_NAME source{};
                source.header = {DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME, sizeof(source),
                                 path.sourceInfo.adapterId, path.sourceInfo.id};
                DISPLAYCONFIG_TARGET_DEVICE_NAME target{};
                target.header = {DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME, sizeof(target),
                                 path.targetInfo.adapterId, path.targetInfo.id};
                if (DisplayConfigGetDeviceInfo(&source.header) != ERROR_SUCCESS ||
                    DisplayConfigGetDeviceInfo(&target.header) != ERROR_SUCCESS)
                    continue;
                for (auto &m : result)
                    if (m.id == utf8(source.viewGdiDeviceName)) {
                        if (*target.monitorDevicePath)
                            m.id = utf8(target.monitorDevicePath);
                        if (*target.monitorFriendlyDeviceName)
                            m.name = target.monitorFriendlyDeviceName;
                    }
            }
        }
    }
    return result;
}
bool isFullScreenBounds(RECT r, RECT screen, RECT work) {
    constexpr int tolerance = 2;
    auto closeEdge = [](LONG a, LONG b) { return std::abs(a - b) <= tolerance; };
    bool covers = r.left <= screen.left + tolerance && r.top <= screen.top + tolerance &&
                  r.right >= screen.right - tolerance && r.bottom >= screen.bottom - tolerance;
    bool workOnly = closeEdge(r.left, work.left) && closeEdge(r.top, work.top) &&
                    closeEdge(r.right, work.right) && closeEdge(r.bottom, work.bottom) &&
                    !EqualRect(&work, &screen);
    return covers && !workOnly;
}
bool fullScreenOn(HMONITOR monitor, HWND own) {
    HWND f = GetForegroundWindow();
    if (!f || f == own || !IsWindowVisible(f) || IsIconic(f) || GetAncestor(f, GA_ROOT) != f)
        return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(f, &pid);
    if (pid == GetCurrentProcessId())
        return false;
    wchar_t cls[128]{};
    GetClassNameW(f, cls, 128);
    if (wcscmp(cls, L"Progman") == 0 || wcscmp(cls, L"WorkerW") == 0 || wcscmp(cls, L"Shell_TrayWnd") == 0)
        return false;
    if (IsZoomed(f) && (GetWindowLongPtrW(f, GWL_STYLE) & WS_CAPTION))
        return false;
    DWORD cloaked = 0;
    DwmGetWindowAttribute(f, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
    if (cloaked)
        return false;
    MONITORINFO info{sizeof(info)};
    if (!GetMonitorInfoW(monitor, &info))
        return false;
    RECT bounds{};
    if (FAILED(DwmGetWindowAttribute(f, DWMWA_EXTENDED_FRAME_BOUNDS, &bounds, sizeof(bounds))))
        if (!GetWindowRect(f, &bounds))
            return false;
    if (isFullScreenBounds(bounds, info.rcMonitor, info.rcWork))
        return true;
    QUERY_USER_NOTIFICATION_STATE state;
    return MonitorFromWindow(f, MONITOR_DEFAULTTONULL) == monitor &&
           SUCCEEDED(SHQueryUserNotificationState(&state)) && state == QUNS_RUNNING_D3D_FULL_SCREEN;
}
AudioActivity audioActivity() {
    AudioActivity result;
    Com<IMMDeviceEnumerator> enumerator;
    if (FAILED(
            CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator))))
        return result;
    for (auto flow : {eRender, eCapture}) {
        Com<IMMDeviceCollection> devices;
        if (FAILED(enumerator->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &devices)))
            continue;
        UINT n = 0;
        devices->GetCount(&n);
        for (UINT i = 0; i < n; i++) {
            Com<IMMDevice> device;
            if (FAILED(devices->Item(i, &device)))
                continue;
            Com<IAudioSessionManager2> manager;
            if (FAILED(device->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                                        reinterpret_cast<void **>(manager.GetAddressOf()))))
                continue;
            Com<IAudioSessionEnumerator> sessions;
            if (FAILED(manager->GetSessionEnumerator(&sessions)))
                continue;
            int count = 0;
            sessions->GetCount(&count);
            for (int j = 0; j < count; j++) {
                Com<IAudioSessionControl> session;
                if (FAILED(sessions->GetSession(j, &session)))
                    continue;
                AudioSessionState state;
                if (FAILED(session->GetState(&state)) || state != AudioSessionStateActive)
                    continue;
                Com<IAudioSessionControl2> details;
                DWORD pid = 0;
                if (SUCCEEDED(session.As(&details)))
                    details->GetProcessId(&pid);
                if (pid == GetCurrentProcessId())
                    continue;
                if (flow == eRender)
                    result.output = true;
                else
                    result.microphone = true;
            }
        }
    }
    return result;
}
bool loginEnabled() {
    HKEY key;
    bool enabled = false;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0,
                      KEY_QUERY_VALUE, &key) == ERROR_SUCCESS) {
        DWORD size = 0;
        enabled = RegQueryValueExW(key, L"OrangeCat", nullptr, nullptr, nullptr, &size) == ERROR_SUCCESS;
        RegCloseKey(key);
    }
    return enabled;
}
void setLoginEnabled(bool enabled) {
    HKEY key;
    LONG status = RegCreateKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run", 0,
                                  nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr);
    if (status != ERROR_SUCCESS)
        throw std::runtime_error("Cannot update startup entry");
    if (enabled) {
        std::wstring value = L"\"" + (executableDir() / L"OrangeCat.exe").wstring() + L"\"";
        status = RegSetValueExW(key, L"OrangeCat", 0, REG_SZ, reinterpret_cast<const BYTE *>(value.c_str()),
                                DWORD((value.size() + 1) * 2));
    } else {
        status = RegDeleteValueW(key, L"OrangeCat");
        if (status == ERROR_FILE_NOT_FOUND)
            status = ERROR_SUCCESS;
    }
    RegCloseKey(key);
    if (status != ERROR_SUCCESS)
        throw std::runtime_error("Cannot update startup entry");
}
HICON makeTrayIcon() {
    if (auto icon = static_cast<HICON>(LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(101),
                                                  IMAGE_ICON, 32, 32, LR_DEFAULTCOLOR)))
        return icon;
    BITMAPINFO info{};
    info.bmiHeader = {sizeof(BITMAPINFOHEADER), 32, -32, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
    uint32_t *pixels = nullptr;
    HDC dc = GetDC(nullptr);
    HBITMAP color =
        CreateDIBSection(dc, &info, DIB_RGB_COLORS, reinterpret_cast<void **>(&pixels), nullptr, 0);
    ReleaseDC(nullptr, dc);
    if (!color)
        return nullptr;
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 32; x++) {
            float dx = (x - 15.5f) / 13, dy = (y - 18.f) / 11;
            bool face = dx * dx + dy * dy <= 1,
                 ear = (y >= 3 && y <= 14 &&
                        ((x >= 3 && x <= 12 && x <= y + 1) || (x >= 19 && x <= 28 && 31 - x <= y + 1)));
            uint32_t c = face || ear ? 0xffffa044 : 0;
            if ((y >= 15 && y <= 18) && ((x >= 9 && x <= 11) || (x >= 20 && x <= 22)))
                c = 0xff392830;
            if (y >= 21 && y <= 23 && x >= 14 && x <= 17)
                c = 0xff704043;
            pixels[y * 32 + x] = c;
        }
    HBITMAP mask = CreateBitmap(32, 32, 1, 1, nullptr);
    ICONINFO icon{TRUE, 0, 0, mask, color};
    HICON out = CreateIconIndirect(&icon);
    DeleteObject(mask);
    DeleteObject(color);
    return out;
}
} // namespace cat
