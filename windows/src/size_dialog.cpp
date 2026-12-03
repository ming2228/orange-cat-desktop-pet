#include "size_dialog.hpp"
#include "localization.hpp"
#include "platform.hpp"
#include <commctrl.h>
namespace cat {
struct SizeDialog {
    int width;
    std::string language;
    DialogScreen screen;
    std::optional<int> result;
    bool invalid = false;
};
static LRESULT CALLBACK editProcedure(HWND w, UINT m, WPARAM wp, LPARAM lp, UINT_PTR, DWORD_PTR) {
    if (m == WM_KEYDOWN && wp == 'A' && (GetKeyState(VK_CONTROL) & 0x8000)) {
        SendMessageW(w, EM_SETSEL, 0, -1);
        return 0;
    }
    return DefSubclassProc(w, m, wp, lp);
}
static INT_PTR CALLBACK sizeDialog(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    auto state = reinterpret_cast<SizeDialog *>(GetWindowLongPtrW(w, DWLP_USER));
    if (m == WM_INITDIALOG) {
        state = reinterpret_cast<SizeDialog *>(lp);
        SetWindowLongPtrW(w, DWLP_USER, lp);
        auto t = [&](const wchar_t *key) { return localize(key, state->language); };
        SetWindowTextW(w, t(L"桌宠大小").c_str());
        auto info = resolvedLanguage(state->language) == "en"
                        ? L"Enter a rendering width (160–1200 pixels). The size is limited to the available "
                          L"screen area."
                    : resolvedLanguage(state->language) == "zh-Hant"
                        ? L"輸入渲染寬度（160–1200 像素）。實際大小會限制在螢幕可用範圍內。"
                        : L"输入渲染宽度（160–1200 像素）。实际大小会限制在屏幕可用范围内。";
        SetDlgItemTextW(w, 1001, info);
        SetDlgItemInt(w, 1002, state->width, FALSE);
        SetWindowSubclass(GetDlgItem(w, 1002), editProcedure, 1, 0);
        SetDlgItemTextW(w, IDOK, t(L"应用").c_str());
        SetDlgItemTextW(w, IDCANCEL, t(L"取消").c_str());
        RECT bounds{};
        if (GetWindowRect(w, &bounds)) {
            const auto initialDpi = GetDpiForWindow(w);
            state->screen.center(w, {bounds.right - bounds.left, bounds.bottom - bounds.top});
            // Windows can resize per-monitor dialogs when moving them to another display.
            if (GetDpiForWindow(w) != initialDpi && GetWindowRect(w, &bounds))
                state->screen.center(w, {bounds.right - bounds.left, bounds.bottom - bounds.top});
        }
        SendDlgItemMessageW(w, 1002, EM_SETSEL, 0, -1);
        SetFocus(GetDlgItem(w, 1002));
        return FALSE;
    }
    if (m == WM_COMMAND && state) {
        if (LOWORD(wp) == IDCANCEL) {
            EndDialog(w, IDCANCEL);
            return TRUE;
        }
        if (LOWORD(wp) == IDOK) {
            wchar_t text[128]{};
            GetDlgItemTextW(w, 1002, text, 128);
            auto width = parsePetWidth(text);
            if (!width) {
                state->invalid = true;
                EndDialog(w, IDOK);
                return TRUE;
            }
            state->result = *width;
            EndDialog(w, IDOK);
            return TRUE;
        }
    }
    if (m == WM_CLOSE) {
        EndDialog(w, IDCANCEL);
        return TRUE;
    }
    return FALSE;
}
std::optional<int> showSizeDialog(HWND owner, int width, const std::string &language, const DialogScreen &screen) {
    SizeDialog state{width, language, screen, {}};
    auto result = DialogBoxParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(102), owner, sizeDialog,
                                  reinterpret_cast<LPARAM>(&state));
    if (result == -1)
        throw std::runtime_error("Cannot open size dialog");
    if (state.invalid)
        MessageBoxW(owner, localize(L"请输入 160 到 1200 之间的整数", language).c_str(),
                    localize(L"桌宠大小", language).c_str(), MB_OK | MB_ICONWARNING);
    return state.result;
}
} // namespace cat
