#include "usage_guide.hpp"
#include "localization.hpp"
namespace cat {
UsageGuide::UsageGuide(HWND owner, const std::string &lang, std::function<void()> onEnable,
                       std::function<void()> onClose)
    : language(lang), enable(onEnable), closed(onClose) {
    window = CreateDialogParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(103), owner, procedure,
                                reinterpret_cast<LPARAM>(this));
    if (!window)
        throw std::runtime_error("Cannot open usage guide");
    render();
    show();
}
UsageGuide::~UsageGuide() {
    if (window)
        DestroyWindow(window);
}
void UsageGuide::show() {
    if (window) {
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
    }
}
void UsageGuide::close() {
    if (window) {
        auto w = window;
        window = nullptr;
        DestroyWindow(w);
        closed();
    }
}
void UsageGuide::render() {
    if (!window)
        return;
    auto t = [&](const wchar_t *key) { return localize(key, language); };
    auto set = [&](int id, const std::wstring &text) { SetDlgItemTextW(window, id, text.c_str()); };
    SetWindowTextW(window, localizedFormat(L"%@使用引导", language, {t(L"猫咪键盘")}).c_str());
    set(1101, localizedFormat(L"设置%@", language, {t(L"猫咪键盘")}));
    set(1102, t(L"让桌宠在你使用其他 App 时，跟着键盘和鼠标一起动。"));
    set(1103, t(L"开启输入监控"));
    set(1104, t(!enabled  ? L"输入监控尚未开启。Windows 无需额外的输入监控授权。"
                : running ? L"输入监控已启动，可以测试键鼠联动。"
                          : L"正在启动输入监控，请稍候。"));
    set(1105, t(L"启用输入监控"));
    ShowWindow(GetDlgItem(window, 1105), enabled ? SW_HIDE : SW_SHOW);
    set(1106, t(L"测试键鼠联动"));
    set(1107, t(L"切到文件资源管理器或其他 App，按一下 W，再移动鼠标。"));
    set(1108, t(L"键盘") + L"  ·  " + t(progress.keyboardSeen ? L"已检测到" : L"等待按键"));
    set(1109, t(L"鼠标") + L"  ·  " + t(progress.mouseSeen ? L"已检测到" : L"等待移动"));
    set(IDCANCEL, t(L"稍后再说"));
    set(IDOK, t(L"完成"));
    EnableWindow(GetDlgItem(window, IDOK), progress.canFinish());
}
void UsageGuide::update(const std::string &lang, bool on, bool listening, bool keyboard, bool mouse,
                        bool background) {
    auto previous = progress;
    bool changed = language != lang || enabled != on || running != listening;
    language = lang;
    enabled = on;
    running = listening;
    progress.update(on, listening);
    progress.record(keyboard, mouse, background);
    if (changed || progress.keyboardSeen != previous.keyboardSeen || progress.mouseSeen != previous.mouseSeen)
        render();
}
INT_PTR CALLBACK UsageGuide::procedure(HWND w, UINT m, WPARAM wp, LPARAM lp) {
    auto state = reinterpret_cast<UsageGuide *>(GetWindowLongPtrW(w, DWLP_USER));
    if (m == WM_INITDIALOG) {
        state = reinterpret_cast<UsageGuide *>(lp);
        SetWindowLongPtrW(w, DWLP_USER, lp);
        state->window = w;
        return TRUE;
    }
    if (!state)
        return FALSE;
    if (m == WM_COMMAND) {
        switch (LOWORD(wp)) {
        case 1105:
            state->enable();
            return TRUE;
        case IDCANCEL:
            state->close();
            return TRUE;
        case IDOK:
            if (state->progress.canFinish())
                state->close();
            return TRUE;
        }
    }
    if (m == WM_CLOSE) {
        state->close();
        return TRUE;
    }
    return FALSE;
}
} // namespace cat
