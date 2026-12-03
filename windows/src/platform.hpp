#pragma once
#include "scene.hpp"
#include <atomic>
#include <memory>
#include <thread>
namespace cat {
struct Settings {
    bool visible = true, input = false, clickThrough = true, hoverHide = false, fullScreenHide = false,
         passwordPause = true, left = false, facing = false, bubbles = true;
    int width = 440, fps = 0, components = 0;
    std::string keyboard = "64", skin = "orange", language = "system", monitor, position = "bottomRight",
                selectedModel;
    int freeX = 0, freeY = 0;
    bool guideCompleted = false;
    json modelAppearance = json::object();
    json displayPositions = json::object();
    fs::path directory;
    Settings(bool isolated = false);
    void save() const;
};
std::string keyCode(USHORT scan, USHORT flags, USHORT vk);
class RawMouseMotion {
    std::optional<POINT> absolute;

  public:
    void clear() { absolute.reset(); }
    V2 update(USHORT flags, LONG x, LONG y, RECT primary = {}, RECT desktop = {}) {
        if (!(flags & MOUSE_MOVE_ABSOLUTE)) {
            if (x || y)
                absolute.reset();
            return {float(x), float(y)};
        }
        auto area = flags & MOUSE_VIRTUAL_DESKTOP ? desktop : primary;
        POINT point{area.left + MulDiv(x, area.right - area.left - 1, 65535),
                    area.top + MulDiv(y, area.bottom - area.top - 1, 65535)};
        V2 delta = absolute ? V2{float(point.x - absolute->x), float(point.y - absolute->y)} : V2{};
        absolute = point;
        return delta;
    }
};
class RawKeyboardState {
    std::map<std::string, std::set<HANDLE>> devicesByKey;

  public:
    bool press(HANDLE device, const std::string &key);
    bool release(HANDLE device, const std::string &key);
    void removeDevice(HANDLE device);
    bool contains(const std::string &key) const { return devicesByKey.contains(key); }
    void clear() { devicesByKey.clear(); }
};
class DesktopInput {
    Input pending;
    RawKeyboardState held;
    RawMouseMotion mouseMotion;
    bool enabled = false;
    struct Protection {
        std::atomic<bool> stop = false, password = false, monitor = false;
        std::atomic<double> sample = 0;
    };
    std::shared_ptr<Protection> protection;

  public:
    DesktopInput();
    ~DesktopInput();
    void enable(HWND, bool);
    uint8_t accept(HRAWINPUT);
    void removeDevice(HANDLE);
    Input read(bool passwordPause, bool locked);
    bool running() const { return enabled; }
};
struct Monitor {
    HMONITOR handle;
    RECT bounds, work;
    std::wstring name;
    std::string id;
};
std::vector<Monitor> monitors();
struct DialogScreen {
    RECT bounds, workArea;
    RECT centeredBounds(SIZE size) const;
    void center(HWND window, SIZE size) const;
};
DialogScreen dialogScreen(HWND owner);
bool fullScreenOn(HMONITOR, HWND own);
bool isFullScreenBounds(RECT window, RECT screen, RECT work);
struct Visibility {
    bool visible = false, autoHidden = false, pointerThrough = false, hoverHidden = false;
    static Visibility decide(bool requested, bool fullScreenHide, bool fullscreen, bool hoverHide,
                             bool hovered, bool clickThrough, bool editing, bool locked) {
        bool hidden = locked || (!editing && fullScreenHide && fullscreen);
        bool hover = requested && !hidden && !editing && hoverHide && clickThrough && hovered;
        // Hover fades the composition while the HWND remains shown; fullscreen hides the HWND.
        return {(requested || editing) && !hidden, hidden, clickThrough && !editing, hover};
    }
};
struct AudioActivity {
    bool output = false, microphone = false;
};
AudioActivity audioActivity();
bool loginEnabled();
void setLoginEnabled(bool);
HICON makeTrayIcon();
} // namespace cat
