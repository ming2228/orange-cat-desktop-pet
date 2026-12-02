#pragma once
#include "platform.hpp"
#include <functional>
namespace cat {
struct GuideProgress {
    bool ready = false, keyboardSeen = false, mouseSeen = false;
    void update(bool enabled, bool running) {
        ready = enabled && running;
        if (!ready)
            keyboardSeen = mouseSeen = false;
    }
    void record(bool keyboard, bool mouse, bool background) {
        if (ready && background) {
            keyboardSeen |= keyboard;
            mouseSeen |= mouse;
        }
    }
    bool canFinish() const { return ready && keyboardSeen && mouseSeen; }
};
class UsageGuide {
    HWND window = nullptr;
    std::string language;
    bool enabled = false, running = false;
    GuideProgress progress;
    std::function<void()> enable, closed;
    void render();
    void close();
    static INT_PTR CALLBACK procedure(HWND, UINT, WPARAM, LPARAM);

  public:
    UsageGuide(HWND, const std::string &, std::function<void()>, std::function<void()>);
    ~UsageGuide();
    void show();
    bool isOpen() const { return window != nullptr; }
    void update(const std::string &, bool, bool, bool keyboard, bool mouse, bool inBackground);
    bool dispatch(MSG &message) {
        return window && (message.hwnd == window || IsChild(window, message.hwnd)) &&
               IsDialogMessageW(window, &message);
    }
};
} // namespace cat
