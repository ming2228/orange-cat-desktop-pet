#include "common.hpp"
using namespace cat;
static bool fullscreen = false;
static RECT original{};
static int clicks = 0;
LRESULT CALLBACK fixture(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    if (m == WM_KEYDOWN && wp == VK_F11) {
        fullscreen = !fullscreen;
        if (fullscreen) {
            GetWindowRect(w, &original);
            MONITORINFO info{sizeof(info)};
            GetMonitorInfoW(MonitorFromWindow(w, MONITOR_DEFAULTTOPRIMARY), &info);
            SetWindowLongPtrW(w, GWL_STYLE, WS_POPUP | WS_VISIBLE);
            auto r = info.rcMonitor;
            SetWindowPos(w, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top,
                         SWP_FRAMECHANGED | SWP_NOZORDER);
        } else {
            SetWindowLongPtrW(w, GWL_STYLE, WS_OVERLAPPEDWINDOW | WS_VISIBLE);
            SetWindowPos(w, nullptr, original.left, original.top, original.right - original.left,
                         original.bottom - original.top, SWP_FRAMECHANGED | SWP_NOZORDER);
        }
        InvalidateRect(w, nullptr, TRUE);
        return 0;
    }
    if (m == WM_LBUTTONDOWN) {
        clicks++;
        SetWindowTextW(w, (L"Orange Cat Test Surface — clicks: " + std::to_wstring(clicks)).c_str());
        InvalidateRect(w, nullptr, TRUE);
        return 0;
    }
    if (m == WM_KEYDOWN && wp == VK_ESCAPE) {
        PostMessageW(w, WM_CLOSE, 0, 0);
        return 0;
    }
    if (m == WM_PAINT) {
        PAINTSTRUCT p;
        auto dc = BeginPaint(w, &p);
        RECT r;
        GetClientRect(w, &r);
        HBRUSH brush = CreateSolidBrush(RGB(38, 48, 65));
        FillRect(dc, &r, brush);
        DeleteObject(brush);
        SetBkMode(dc, TRANSPARENT);
        SetTextColor(dc, RGB(240, 240, 245));
        std::wstring t = L"Native Windows integration test\n\nF11: toggle fullscreen\nClick anywhere: "
                         L"increment counter\nEsc: close\n\nClicks: " +
                         std::to_wstring(clicks);
        DrawTextW(dc, t.c_str(), -1, &r, DT_CENTER | DT_WORDBREAK);
        EndPaint(w, &p);
        return 0;
    }
    if (m == WM_DESTROY) {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(w, m, wp, lp);
}
int WINAPI wWinMain(HINSTANCE h, HINSTANCE, LPWSTR, int) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    WNDCLASSW c{};
    c.lpfnWndProc = fixture;
    c.hInstance = h;
    c.lpszClassName = L"OrangeCatTestSurface";
    c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&c);
    auto w = CreateWindowW(c.lpszClassName, L"Orange Cat Test Surface — clicks: 0", WS_OVERLAPPEDWINDOW, 100,
                           100, 1000, 700, nullptr, nullptr, h, nullptr);
    ShowWindow(w, SW_HIDE);
    ShowWindow(w, SW_SHOW);
    MSG m;
    while (GetMessageW(&m, nullptr, 0, 0) > 0) {
        TranslateMessage(&m);
        DispatchMessageW(&m);
    }
    return 0;
}
