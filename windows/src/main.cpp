#include "app.hpp"
#include <commctrl.h>
int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, LPWSTR, int) {
    using namespace cat;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HRESULT initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    INITCOMMONCONTROLSEX controls{sizeof(controls), ICC_STANDARD_CLASSES};
    InitCommonControlsEx(&controls);
    int argc = 0;
    auto argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    bool smoke = argc >= 3 && wcscmp(argv[1], L"--smoke-test") == 0;
    bool preview = argc >= 2 && wcscmp(argv[1], L"--preview") == 0;
    int result = 1;
    HANDLE mutex = nullptr;
    try {
        if (!smoke) {
            mutex = CreateMutexW(nullptr, TRUE, L"Local\\OrangeCat.DesktopPet.Windows");
            if (GetLastError() == ERROR_ALREADY_EXISTS) {
                if (mutex)
                    CloseHandle(mutex);
                LocalFree(argv);
                if (SUCCEEDED(initialized))
                    CoUninitialize();
                return 0;
            }
        }
        App app(instance, smoke || preview, smoke);
        result =
            smoke ? app.smokeTest(fs::path(argv[2]), argc > 3 ? fs::path(argv[3]) : fs::path{}) : app.run();
    } catch (const std::exception &e) {
        if (smoke) {
            fs::create_directories(fs::path(argv[2]));
            std::ofstream(fs::path(argv[2]) / "error.txt") << e.what();
        } else
            MessageBoxW(nullptr, wide(e.what()).c_str(), L"猫咪键盘 · 启动失败", MB_OK | MB_ICONERROR);
    }
    if (mutex) {
        ReleaseMutex(mutex);
        CloseHandle(mutex);
    }
    LocalFree(argv);
    if (SUCCEEDED(initialized))
        CoUninitialize();
    return result;
}
