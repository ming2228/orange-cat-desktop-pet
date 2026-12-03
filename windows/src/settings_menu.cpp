#include "settings_menu.hpp"
#include <commctrl.h>
#include <exception>

namespace cat {
namespace {
struct SettingsMenu {
    struct Column {
        HWND choices = nullptr;
        HMENU menu = nullptr;
        int current = -1;
    };

    HWND window = nullptr;
    RECT workArea;
    POINT cursor;
    UINT dismissCommand;
    const std::function<HMENU()> &build;
    const std::function<void(UINT)> &select;
    const std::function<void()> &drawFrame;
    HMENU root = nullptr;
    HFONT font = nullptr;
    std::array<Column, 3> columns;
    unsigned count = 0;
    int rowHeight = 22, columnWidth = 220;
    UINT result = 0;
    bool done = false;
    std::exception_ptr error;

    ~SettingsMenu() {
        if (window)
            DestroyWindow(window);
        if (root)
            DestroyMenu(root);
        if (font)
            DeleteObject(font);
    }

    static std::wstring title(HMENU menu, int index) {
        int length = GetMenuStringW(menu, index, nullptr, 0, MF_BYPOSITION);
        std::wstring text(size_t(length) + 1, 0);
        GetMenuStringW(menu, index, text.data(), int(text.size()), MF_BYPOSITION);
        text.resize(length);
        return text;
    }

    void layout() {
        const bool expandLeft = cursor.x > workArea.left + (workArea.right - workArea.left) / 2;
        int rows = 0;
        for (unsigned i = 0; i < count; i++)
            rows = std::max(rows, GetMenuItemCount(columns[i].menu));
        RECT outer{0, 0, LONG(count) * columnWidth, std::max(1, rows) * rowHeight};
        AdjustWindowRectEx(&outer, WS_POPUP | WS_BORDER, FALSE, WS_EX_TOOLWINDOW | WS_EX_TOPMOST);
        LONG width = std::min(outer.right - outer.left, workArea.right - workArea.left);
        LONG height = std::min(outer.bottom - outer.top, workArea.bottom - workArea.top);
        LONG x = std::clamp(expandLeft ? cursor.x - width : cursor.x, workArea.left, workArea.right - width);
        LONG y = std::clamp(cursor.y - height, workArea.top, workArea.bottom - height);
        SetWindowPos(window, nullptr, x, y, width, height, SWP_NOACTIVATE | SWP_NOZORDER);
        RECT client{};
        GetClientRect(window, &client);
        int paneWidth = client.right / int(count);
        for (unsigned i = 0; i < count; i++)
            MoveWindow(columns[i].choices, (expandLeft ? count - 1 - i : i) * paneWidth, 0,
                       paneWidth, client.bottom, TRUE);
    }

    void populate(unsigned depth, HMENU menu) {
        auto &column = columns[depth];
        column.menu = menu;
        column.current = -1;
        SendMessageW(column.choices, LB_RESETCONTENT, 0, 0);
        for (int index = 0; index < GetMenuItemCount(menu); index++) {
            auto text = title(menu, index);
            SendMessageW(column.choices, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(text.c_str()));
        }
        ShowWindow(column.choices, SW_SHOWNA);
    }

    void highlight(unsigned depth, int index) {
        auto &column = columns[depth];
        if (index < 0)
            return;
        auto child = GetSubMenu(column.menu, index);
        if (column.current == index && (!child || count > depth + 1))
            return;
        column.current = index;
        SendMessageW(column.choices, LB_SETCURSEL, index, 0);
        unsigned nextCount = depth + 1;
        if (child && nextCount < columns.size()) {
            populate(nextCount, child);
            nextCount++;
        }
        for (unsigned i = nextCount; i < count; i++)
            ShowWindow(columns[i].choices, SW_HIDE);
        if (count != nextCount) {
            count = nextCount;
            layout();
        }
    }

    void refreshChoices() {
        auto updated = build();
        auto menu = updated;
        for (unsigned i = 0; i < count; i++) {
            if (!menu) {
                for (unsigned j = i; j < count; j++)
                    ShowWindow(columns[j].choices, SW_HIDE);
                count = i;
                break;
            }
            auto &column = columns[i];
            int selected = column.current;
            int top = int(SendMessageW(column.choices, LB_GETTOPINDEX, 0, 0));
            populate(i, menu);
            column.current = selected;
            SendMessageW(column.choices, LB_SETCURSEL, selected, 0);
            SendMessageW(column.choices, LB_SETTOPINDEX, top, 0);
            if (i + 1 < count)
                menu = GetSubMenu(menu, selected);
        }
        DestroyMenu(root);
        root = updated;
        layout();
    }

    void activate(unsigned depth, int index) {
        if (index < 0)
            return;
        highlight(depth, index);
        auto menu = columns[depth].menu;
        if (GetSubMenu(menu, index)) {
            if (depth + 1 < count) {
                SetFocus(columns[depth + 1].choices);
                if (columns[depth + 1].current < 0)
                    SendMessageW(columns[depth + 1].choices, LB_SETCURSEL, 0, 0);
            }
            return;
        }
        auto id = GetMenuItemID(menu, index);
        auto state = GetMenuState(menu, index, MF_BYPOSITION);
        if (!id || id == UINT(-1) || (state & (MF_SEPARATOR | MF_DISABLED | MF_GRAYED)))
            return;
        if (depth == 0 || id == dismissCommand) {
            result = id;
            close();
        } else {
            try {
                select(id);
                drawFrame();
                refreshChoices();
                if (depth < count)
                    SetFocus(columns[depth].choices);
            } catch (...) {
                error = std::current_exception();
                close();
            }
        }
    }

    void close() {
        done = true;
        ShowWindow(window, SW_HIDE);
    }

    void draw(const DRAWITEMSTRUCT &row) {
        if (row.itemID == UINT(-1))
            return;
        const auto &column = columns[row.CtlID - 1];
        UINT flags = GetMenuState(column.menu, row.itemID, MF_BYPOSITION);
        bool enabled = !(flags & (MF_GRAYED | MF_DISABLED));
        bool selected = enabled && (row.itemState & ODS_SELECTED) && !(flags & MF_SEPARATOR);
        RECT text = row.rcItem;
        FillRect(row.hDC, &text, GetSysColorBrush(selected ? COLOR_HIGHLIGHT : COLOR_MENU));
        if (flags & MF_SEPARATOR) {
            text.top = (text.top + text.bottom) / 2;
            text.bottom = text.top + 1;
            InflateRect(&text, -rowHeight / 3, 0);
            FillRect(row.hDC, &text, GetSysColorBrush(COLOR_3DSHADOW));
            return;
        }
        SetBkMode(row.hDC, TRANSPARENT);
        SetTextColor(row.hDC, GetSysColor(!enabled ? COLOR_GRAYTEXT : selected ? COLOR_HIGHLIGHTTEXT : COLOR_MENUTEXT));
        auto oldFont = SelectObject(row.hDC, font);
        RECT marker{text.left + 3, text.top, text.left + rowHeight, text.bottom};
        if (flags & MF_CHECKED)
            DrawTextW(row.hDC, L"✓", -1, &marker, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        if (GetSubMenu(column.menu, row.itemID)) {
            RECT arrow{text.right - rowHeight, text.top, text.right, text.bottom};
            DrawTextW(row.hDC, L"›", -1, &arrow, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        }
        text.left += rowHeight;
        text.right -= rowHeight;
        auto label = title(column.menu, row.itemID);
        DrawTextW(row.hDC, label.c_str(), int(label.size()), &text,
                  DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
        SelectObject(row.hDC, oldFont);
    }

    static LRESULT CALLBACK choiceProc(HWND list, UINT message, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR context) {
        auto &menu = *reinterpret_cast<SettingsMenu *>(context);
        unsigned depth = unsigned(id);
        if (message == WM_MOUSEMOVE || message == WM_LBUTTONUP || message == WM_RBUTTONUP) {
            auto hit = SendMessageW(list, LB_ITEMFROMPOINT, 0, lp);
            if (!HIWORD(hit)) {
                int index = LOWORD(hit);
                if (message == WM_MOUSEMOVE)
                    menu.highlight(depth, index);
                else {
                    DefSubclassProc(list, message, wp, lp);
                    menu.activate(depth, index);
                    return 0;
                }
            }
        }
        if (message == WM_KEYDOWN) {
            int index = int(SendMessageW(list, LB_GETCURSEL, 0, 0));
            switch (wp) {
            case VK_ESCAPE:
                menu.close();
                return 0;
            case VK_LEFT:
                if (depth) {
                    SetFocus(menu.columns[depth - 1].choices);
                    for (unsigned i = depth; i < menu.count; i++)
                        ShowWindow(menu.columns[i].choices, SW_HIDE);
                    menu.count = depth;
                    menu.layout();
                }
                return 0;
            case VK_RIGHT:
                if (index >= 0 && GetSubMenu(menu.columns[depth].menu, index))
                    menu.activate(depth, index);
                return 0;
            case VK_UP:
            case VK_DOWN: {
                auto choices = menu.columns[depth].menu;
                int count = GetMenuItemCount(choices), step = wp == VK_UP ? -1 : 1;
                if (index < 0 && step < 0)
                    index = count;
                for (int next = index + step; next >= 0 && next < count; next += step) {
                    if (!(GetMenuState(choices, next, MF_BYPOSITION) & (MF_SEPARATOR | MF_DISABLED | MF_GRAYED))) {
                        menu.highlight(depth, next);
                        break;
                    }
                }
                return 0;
            }
            case VK_SPACE:
            case VK_RETURN:
                if (!(lp & (1UL << 30)))
                    menu.activate(depth, index);
                return 0;
            }
        }
        return DefSubclassProc(list, message, wp, lp);
    }

    static LRESULT CALLBACK procedure(HWND window, UINT message, WPARAM wp, LPARAM lp) {
        auto menu = reinterpret_cast<SettingsMenu *>(GetWindowLongPtrW(window, GWLP_USERDATA));
        if (message == WM_NCCREATE) {
            menu = static_cast<SettingsMenu *>(reinterpret_cast<CREATESTRUCTW *>(lp)->lpCreateParams);
            menu->window = window;
            SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(menu));
        }
        if (!menu)
            return DefWindowProcW(window, message, wp, lp);
        switch (message) {
        case WM_ACTIVATE:
            if (LOWORD(wp) == WA_INACTIVE)
                menu->close();
            return 0;
        case WM_CLOSE:
            menu->close();
            return 0;
        case WM_TIMER:
            try {
                menu->drawFrame();
            } catch (...) {
                menu->error = std::current_exception();
                menu->close();
            }
            return 0;
        case WM_COMMAND:
            if (HIWORD(wp) == LBN_SELCHANGE) {
                unsigned column = LOWORD(wp) - 1;
                auto choices = reinterpret_cast<HWND>(lp);
                menu->highlight(column, int(SendMessageW(choices, LB_GETCURSEL, 0, 0)));
            }
            return 0;
        case WM_MEASUREITEM:
            reinterpret_cast<MEASUREITEMSTRUCT *>(lp)->itemHeight = menu->rowHeight;
            return TRUE;
        case WM_DRAWITEM:
            menu->draw(*reinterpret_cast<DRAWITEMSTRUCT *>(lp));
            return TRUE;
        }
        return DefWindowProcW(window, message, wp, lp);
    }
};
} // namespace

UINT showSettingsMenu(HWND owner, POINT cursor, RECT workArea, UINT dismissCommand,
                      const std::function<HMENU()> &build, const std::function<void(UINT)> &select,
                      const std::function<void()> &drawFrame) {
    SettingsMenu popup{nullptr, workArea, cursor, dismissCommand, build, select, drawFrame};
    popup.root = build();
    auto instance = GetModuleHandleW(nullptr);
    WNDCLASSW windowClass{};
    windowClass.hInstance = instance;
    windowClass.lpfnWndProc = SettingsMenu::procedure;
    windowClass.lpszClassName = L"OrangeCatSettingsMenu";
    windowClass.hbrBackground = GetSysColorBrush(COLOR_MENU);
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&windowClass);
    auto window = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, windowClass.lpszClassName, L"",
                                  WS_POPUP | WS_BORDER, cursor.x, cursor.y, 1, 1, owner, nullptr, instance, &popup);
    if (!window)
        throw std::runtime_error("Cannot open the settings menu");
    auto dpi = GetDpiForWindow(window);
    popup.rowHeight = MulDiv(23, dpi, 96);
    popup.columnWidth = MulDiv(224, dpi, 96);
    NONCLIENTMETRICSW metrics{};
    metrics.cbSize = sizeof(metrics);
    if (SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(metrics), &metrics, 0, dpi))
        popup.font = CreateFontIndirectW(&metrics.lfMenuFont);
    for (unsigned i = 0; i < popup.columns.size(); i++) {
        auto list = CreateWindowW(L"LISTBOX", L"", WS_CHILD | WS_VSCROLL | LBS_OWNERDRAWFIXED |
                                     LBS_HASSTRINGS | LBS_NOTIFY | LBS_NOINTEGRALHEIGHT, 0, 0, 0, 0, window,
                                  reinterpret_cast<HMENU>(INT_PTR(i + 1)), instance, nullptr);
        if (!list || !SetWindowSubclass(list, SettingsMenu::choiceProc, i, reinterpret_cast<DWORD_PTR>(&popup)))
            throw std::runtime_error("Cannot create settings menu choices");
        popup.columns[i].choices = list;
    }
    popup.count = 1;
    popup.populate(0, popup.root);
    popup.layout();
    ShowWindow(window, SW_SHOW);
    SetForegroundWindow(window);
    SetFocus(popup.columns[0].choices);
    SetTimer(window, 1, 40, nullptr);
    MSG message{};
    while (!popup.done) {
        int got = GetMessageW(&message, nullptr, 0, 0);
        if (got <= 0) {
            if (got == 0)
                PostQuitMessage(int(message.wParam));
            break;
        }
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    if (popup.error)
        std::rethrow_exception(popup.error);
    return popup.result;
}
} // namespace cat
