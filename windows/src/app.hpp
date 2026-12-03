#pragma once
#include "platform.hpp"
#include "renderer.hpp"
#include "effects.hpp"
#include "usage_guide.hpp"
#include <shellapi.h>
namespace cat {
constexpr UINT trayMessage = WM_APP + 1;
class App {
    HINSTANCE instance;
    HWND window = nullptr;
    Settings settings;
    std::unique_ptr<Renderer> renderer;
    DesktopInput input;
    HICON icon = nullptr;
    UINT taskbarCreated = 0;
    bool trayAdded = false, editing = false, locked = false, smoke = false, closing = false, preview = false;
    bool settingsMenuOpen = false;
    bool actualVisible = false, fullscreen = false;
    double lastMaintain = 0, lastAudio = 0, lastFrame = 0, lastActivity = 0, nextFrame = 0, lastMusic = 0,
           mouthPhase = 0;
    float sleepProgress = 0, mouth = 0;
    AudioActivity audio;
    WakeInput wake;
    std::unique_ptr<UsageGuide> usageGuide;
    bool guideKeyboard = false, guideMouse = false;
    Motion motion;
    SleepIcons sleepIcons;
    MusicNotes musicNotes;
    HoverFade hoverFade;
    struct Floating {
        std::wstring label;
        V2 anchor, bounds;
        double born;
    };
    std::vector<Floating> floating;
    std::vector<std::string> externalSkinIDs, externalComponentIDs;
    Input accumulatedInput;
    double renderedAt = 0;
    fs::path modelDirectory() const;
    void rememberModel();
    void activateModel(const std::string &);
    Monitor selectedMonitor();
    RECT dragBar(bool button = false) const;
    void tray();
    void menu();
    HMENU buildMenu();
    void finishDrag();
    void changeSize();
    void command(UINT);
    void place();
    void maintain();
    void tick();
    void applyPointer();
    void guide();
    static LRESULT CALLBACK procedure(HWND, UINT, WPARAM, LPARAM);
    LRESULT message(UINT, WPARAM, LPARAM);

  public:
    App(HINSTANCE, bool isolated = false, bool offscreen = false);
    ~App();
    int run();
    int smokeTest(const fs::path &, const fs::path &example = {});
};
} // namespace cat
