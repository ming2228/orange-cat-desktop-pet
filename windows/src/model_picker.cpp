#include "model_picker.hpp"
#include "localization.hpp"
#include <shobjidl.h>
#include <shellapi.h>
#include <commctrl.h>
namespace cat {
fs::path modelPackagePath(const fs::path &library, const std::string &id) {
    if (id == yellowDogModel)
        return executableDir() / "resources" / yellowDogModel;
    GUID guid;
    check(CLSIDFromString(wide(id).c_str(), &guid), "Model identifier");
    return library / wide(id);
}
namespace {
HWND activePicker = nullptr;
struct Picker {
    HWND window = nullptr, models = nullptr, viewport = nullptr, status = nullptr, use = nullptr,
         remove = nullptr, cancel = nullptr;
    fs::path library, pending;
    std::string current, selected, language, keyboard, skin;
    const Settings *settings = nullptr;
    bool closed = false, damaged = false;
    int mode = 0;
    std::vector<std::string> ids;
    std::map<std::string, std::wstring> names;
    std::set<std::string> damagedIDs;
    std::unique_ptr<Renderer> renderer;
    Motion motion;
    SleepIcons sleepIcons;
    double last = 0, started = 0, nextDraw = 0;
    V2 previousMouse{};
    std::string previousKey;
    float sleep = 0;
    struct Floating {
        std::wstring label;
        V2 anchor, bounds;
        double born;
    };
    std::vector<Floating> floating;
    std::function<void(const std::string &)> apply;
    std::function<void()> pump;
    std::wstring t(const wchar_t *key) { return localize(key, settings->language); }
    void statusText(const std::wstring &value) { SetWindowTextW(status, value.c_str()); }
    void actions() {
        SetWindowTextW(use, t(selected == "draft" ? L"导入并使用" : L"使用此模型").c_str());
        EnableWindow(use, !damaged && selected != current);
        ShowWindow(remove, !selected.empty() && selected != "draft" && selected != yellowDogModel
                               ? SW_SHOW : SW_HIDE);
        ShowWindow(cancel, pending.empty() ? SW_HIDE : SW_SHOW);
        for (int i = 0; i < 4; i++)
            EnableWindow(GetDlgItem(window, 20 + i), !damaged);
    }
    void refresh() {
        SendMessageW(models, CB_RESETCONTENT, 0, 0);
        ids = {"", yellowDogModel};
        names.clear();
        names[""] = t(L"内置橘猫");
        names[yellowDogModel] = t(L"小黄狗");
        fs::create_directories(library);
        for (auto &entry : fs::directory_iterator(library)) {
            if (!entry.is_directory() || entry.path().filename().wstring().starts_with(L"."))
                continue;
            std::string id = utf8(entry.path().filename().wstring());
            GUID guid;
            if (FAILED(CLSIDFromString(wide(id).c_str(), &guid)))
                continue;
            ids.push_back(id);
            try {
                auto j = readJson(entry.path() / "model.json", 64 * 1024);
                names[id] = wide(j.at("name").get<std::string>());
            } catch (const std::exception &) {
                names[id] = localizedFormat(L"未知模型（%@）", settings->language,
                                            {wide(id.substr(id.starts_with("{") ? 1 : 0, 8))});
                damagedIDs.insert(id);
            }
        }
        std::sort(ids.begin() + 2, ids.end(), [&](auto &a, auto &b) {
            return CompareStringEx(LOCALE_NAME_USER_DEFAULT, SORT_DIGITSASNUMBERS | NORM_IGNORECASE,
                                   names[a].c_str(), -1, names[b].c_str(), -1, nullptr, nullptr,
                                   0) == CSTR_LESS_THAN;
        });
        if (!pending.empty()) {
            ids.push_back("draft");
            names["draft"] = wide(readJson(pending / "model.json", 64 * 1024).at("name").get<std::string>());
        }
        size_t index = 0;
        std::set<std::wstring> titles;
        for (size_t i = 0; i < ids.size(); i++) {
            auto id = ids[i];
            auto title = names[id];
            if (id == current)
                title = localizedFormat(L"%@（使用中）", settings->language, {title});
            if (damagedIDs.count(id))
                title = localizedFormat(L"%@（已损坏）", settings->language, {title});
            if (id == "draft")
                title = localizedFormat(L"%@（待导入）", settings->language, {title});
            auto unique = title;
            int suffix = 2;
            while (titles.count(unique))
                unique =
                    localizedFormat(L"%@（%ld）", settings->language, {title, std::to_wstring(suffix++)});
            titles.insert(unique);
            SendMessageW(models, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(unique.c_str()));
            if (id == selected)
                index = i;
        }
        SendMessageW(models, CB_SETCURSEL, index, 0);
        actions();
    }
    void restoreAppearance() {
        if (!renderer->external)
            return;
        std::string id = selected == "draft" ? "" : selected;
        if (id.empty() || !settings->modelAppearance.contains(id))
            return;
        auto state = settings->modelAppearance[id];
        auto appearance = renderer->external->manifest.value("appearance", json::object());
        auto selectedSkin = state.value("skin", renderer->external->selectedSkin);
        if (selectedSkin == "original")
            renderer->external->selectedSkin = selectedSkin;
        else
            for (auto &s : appearance.value("skins", json::array()))
                if (s.at("id") == selectedSkin)
                    renderer->external->selectedSkin = selectedSkin;
        if (state.contains("components") && state["components"].is_array()) {
            renderer->external->components.clear();
            for (auto &c : appearance.value("components", json::array()))
                if (std::find(state["components"].begin(), state["components"].end(), c.at("id")) !=
                    state["components"].end())
                    renderer->external->components.insert(c.at("id").get<std::string>());
        }
    }
    void select() {
        int index = int(SendMessageW(models, CB_GETCURSEL, 0, 0));
        if (index < 0 || size_t(index) >= ids.size())
            return;
        selected = ids[index];
        damaged = false;
        try {
            if (selected.empty())
                renderer->clearModel();
            else
                renderer->selectModel(selected == "draft" ? pending : modelPackagePath(library, selected));
            restoreAppearance();
            damagedIDs.erase(selected);
            statusText(t(L"可将包含 model.json 和 pet.glb 的文件夹拖到此处。"));
        } catch (const std::exception &e) {
            damaged = true;
            damagedIDs.insert(selected);
            renderer->clearModel();
            if (selected == yellowDogModel)
                statusText(wide(e.what()));
            else
                statusText(localizedFormat(L"模型可能已损坏，无法加载。可移除该模型。%@", settings->language,
                                           {wide(e.what())}));
        }
        renderer->setOpacity(damaged ? 0 : 1);
        motion = Motion{};
        floating.clear();
        sleep = 0;
        sleepIcons.clear();
        started = now();
        previousKey.clear();
        previousMouse = {};
        refresh();
    }
    void preview(const fs::path &folder) {
        if (!fs::is_directory(folder) || (GetFileAttributesW(folder.c_str()) & FILE_ATTRIBUTE_REPARSE_POINT))
            throw std::runtime_error("Select a regular model folder");
        for (auto name : {L"model.json", L"pet.glb"})
            if (GetFileAttributesW((folder / name).c_str()) & FILE_ATTRIBUTE_REPARSE_POINT)
                throw std::runtime_error("Model files cannot be symbolic links");
        renderer->selectModel(folder);
        pending = folder;
        selected = "draft";
        damaged = false;
        renderer->setOpacity(1);
        motion = Motion{};
        floating.clear();
        sleepIcons.clear();
        started = now();
        refresh();
        statusText(t(L"试一下休息、按键、鼠标和睡姿，确认后点「导入并使用」。"));
    }
    void import() {
        Com<IFileOpenDialog> dialog;
        check(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)),
              "Folder picker");
        DWORD options;
        dialog->GetOptions(&options);
        dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
        dialog->SetTitle(t(L"导入桌宠模型包").c_str());
        HRESULT hr = dialog->Show(window);
        if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED))
            return;
        check(hr, "Choose model folder");
        Com<IShellItem> item;
        check(dialog->GetResult(&item), "Selected folder");
        PWSTR path;
        check(item->GetDisplayName(SIGDN_FILESYSPATH, &path), "Folder path");
        fs::path folder(path);
        CoTaskMemFree(path);
        preview(folder);
    }
    void cancelImport() {
        pending.clear();
        if (selected == "draft")
            selected = current;
        refresh();
        select();
    }
    void activate() {
        if (damaged || selected == current)
            return;
        auto name = names[selected];
        if (selected == "draft") {
            GUID guid;
            check(CoCreateGuid(&guid), "Model identifier");
            wchar_t id[40];
            StringFromGUID2(guid, id, 40);
            auto destination = library / id, staging = library / (std::wstring(L".import-") + id);
            fs::create_directories(staging);
            try {
                for (auto name : {L"model.json", L"pet.glb"})
                    fs::copy_file(pending / name, staging / name, fs::copy_options::overwrite_existing);
                ExternalPet verified(staging);
                fs::rename(staging, destination);
            } catch (...) {
                for (auto name : {L"model.json", L"pet.glb"}) {
                    std::error_code e;
                    fs::remove(staging / name, e);
                }
                std::error_code e;
                fs::remove(staging, e);
                throw;
            }
            selected = utf8(id);
            pending.clear();
        }
        apply(selected);
        current = selected;
        refresh();
        statusText(localizedFormat(L"已使用「%@」。", settings->language, {name}));
    }
    void erase() {
        if (selected.empty() || selected == "draft" || selected == yellowDogModel)
            return;
        auto name = names[selected], title = localizedFormat(L"移除「%@」？", settings->language, {name});
        auto cancelTitle = t(L"取消"), removeTitle = t(L"移除"), content = t(L"将从模型库移除已导入的副本。");
        TASKDIALOG_BUTTON buttons[] = {{IDCANCEL, cancelTitle.c_str()}, {IDYES, removeTitle.c_str()}};
        TASKDIALOGCONFIG config{sizeof(config)};
        config.hwndParent = window;
        auto windowTitle = t(L"桌宠模型");
        config.pszWindowTitle = windowTitle.c_str();
        config.pszMainInstruction = title.c_str();
        config.pszContent = content.c_str();
        config.cButtons = 2;
        config.pButtons = buttons;
        config.nDefaultButton = IDCANCEL;
        config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION;
        int result = 0;
        check(TaskDialogIndirect(&config, &result, nullptr, nullptr), "Remove model confirmation");
        if (result != IDYES)
            return;
        auto folder = modelPackagePath(library, selected);
        if (fs::weakly_canonical(folder).parent_path() != fs::weakly_canonical(library))
            throw std::runtime_error("Invalid model directory");
        if (current == selected) {
            apply("");
            current.clear();
        }
        renderer->clearModel();
        for (auto file : {L"model.json", L"pet.glb"})
            fs::remove(folder / file);
        fs::remove(folder);
        damagedIDs.erase(selected);
        selected = current;
        refresh();
        select();
        statusText(localizedFormat(L"已移除「%@」。", settings->language, {name}));
    }
    void localizeControls() {
        language = settings->language;
        SetWindowTextW(window, t(L"桌宠模型").c_str());
        SetWindowTextW(GetDlgItem(window, 101), t(L"导入模型包…").c_str());
        SetWindowTextW(remove, t(L"移除模型…").c_str());
        SetWindowTextW(cancel, t(L"取消导入").c_str());
        const wchar_t *labels[] = {L"休息", L"按键", L"鼠标", L"睡觉"};
        for (int i = 0; i < 4; i++)
            SetWindowTextW(GetDlgItem(window, 20 + i), t(labels[i]).c_str());
        refresh();
    }
    void layout() {
        RECT r;
        GetClientRect(window, &r);
        int dpi = GetDpiForWindow(window);
        auto s = [&](int x) { return MulDiv(x, dpi, 96); };
        int margin = s(18), h = s(28), gap = s(10), width = r.right - margin * 2;
        MoveWindow(models, margin, margin, width - s(132), s(240), TRUE);
        MoveWindow(GetDlgItem(window, 101), r.right - margin - s(122), margin, s(122), h, TRUE);
        int bottom = r.bottom - margin, actionTop = bottom - h, statusTop = actionTop - gap - s(44),
            modeTop = statusTop - gap - h, previewTop = margin + h + gap;
        MoveWindow(viewport, margin, previewTop, width, std::max(s(100), modeTop - previewTop - gap), TRUE);
        for (int i = 0; i < 4; i++)
            MoveWindow(GetDlgItem(window, 20 + i), margin + i * width / 4, modeTop, width / 4, h, TRUE);
        MoveWindow(status, margin, statusTop, width, s(44), TRUE);
        MoveWindow(use, r.right - margin - s(118), actionTop, s(118), h, TRUE);
        MoveWindow(cancel, r.right - margin - s(218), actionTop, s(90), h, TRUE);
        MoveWindow(remove, margin, actionTop, s(112), h, TRUE);
        if (renderer) {
            RECT v;
            GetClientRect(viewport, &v);
            renderer->resize(v.right, v.bottom);
        }
    }
    void tick() {
        pump();
        if (language != settings->language)
            localizeControls();
        if (keyboard != settings->keyboard) {
            renderer->selectKeyboard(settings->keyboard);
            keyboard = settings->keyboard;
        }
        if (skin != settings->skin) {
            renderer->selectSkin(settings->skin);
            skin = settings->skin;
        }
        if (selected == current && renderer->external)
            restoreAppearance();
        if (damaged || IsIconic(window))
            return;
        double time = now();
        if (time < nextDraw - .0005)
            return;
        if (!nextDraw || time - nextDraw > 1)
            nextDraw = time;
        nextDraw += (std::floor((time - nextDraw + .0005) * 30) + 1) / 30.;
        double elapsed = time - started;
        float dt = last ? float(std::clamp(time - last, 0., .05)) : 0;
        last = time;
        sleep = std::clamp(sleep + (mode == 3 ? dt / .85f : -dt / .55f), 0.f, 1.f);
        Input in;
        if (mode == 1 && sleep == 0) {
            const char *keys[] = {"KeyW", "KeyA", "KeyS", "KeyD"};
            double beat = elapsed / .6;
            std::string key = std::fmod(beat, 1.) < .52 ? keys[int(beat) % 4] : "";
            if (!key.empty()) {
                in.keys = {key};
                if (key != previousKey)
                    in.presses = {key};
            }
            previousKey = key;
        }
        if (mode == 2 && sleep == 0) {
            V2 point{float(std::sin(elapsed * 2.4) * 36), float(std::sin(elapsed * 3.1) * 25)};
            in.dx = previousMouse.x - point.x;
            in.dy = previousMouse.y - point.y;
            previousMouse = point;
        }
        auto pose = motion.update(renderer->scene, renderer->keyboard, in, dt, sleep, settings->left,
                                  settings->facing, true,
                                  renderer->external ? renderer->external->workstationScale : 1);
        renderer->updateModel(pose, dt, sleep, false);
        auto overlays = renderer->sleepOverlays(sleepIcons, pose, time, float(GetDpiForWindow(window)) / 96);
        RECT rect;
        GetClientRect(viewport, &rect);
        float scale = float(GetDpiForWindow(window)) / 96, width = rect.right / scale,
              height = rect.bottom / scale;
        if (mode == 3)
            floating.clear();
        floating.erase(
            std::remove_if(floating.begin(), floating.end(), [&](auto &f) { return time - f.born >= .620; }),
            floating.end());
        auto cam = camera(float(rect.right) / rect.bottom);
        for (auto &b : pose.bubbles) {
            if (width <= 8)
                break;
            if (floating.size() >= 8)
                floating.erase(floating.begin());
            auto label = wide(b.label);
            auto bounds = renderer->bubbleSize(label, width);
            auto point = renderer->project(b.point + V3{0, .14f, 0}, cam);
            float margin = std::min(width / 2, bounds.x / 2 + 4),
                  ceiling = height - std::ceil(bounds.y * 1.9f);
            V2 anchor{std::clamp(point.first / scale, margin, width - margin),
                      std::min(ceiling, height - point.second / scale)};
            for (auto i = floating.rbegin(); i != floating.rend(); ++i) {
                float gap = std::max(bounds.y, i->bounds.y) + 4;
                if (std::abs(anchor.x - i->anchor.x) < (bounds.x + i->bounds.x) / 2 + 3 &&
                    std::abs(anchor.y - i->anchor.y) < gap)
                    anchor.y = std::min(ceiling, i->anchor.y + gap);
            }
            floating.push_back({label, anchor, bounds, time});
        }
        for (auto &f : floating) {
            auto frame = animateBubble(f.anchor, f.bounds, time - f.born);
            Overlay o{f.label,     frame.anchor.x * scale, rect.bottom - frame.anchor.y * scale,
                      frame.alpha, frame.scale * scale,    true};
            o.boxWidth = f.bounds.x;
            o.boxHeight = f.bounds.y;
            overlays.push_back(o);
        }
        renderer->draw(pose, settings->components, overlays);
    }
    LRESULT message(UINT m, WPARAM wp, LPARAM lp) {
        switch (m) {
        case WM_GETMINMAXINFO: {
            auto p = reinterpret_cast<MINMAXINFO *>(lp);
            int dpi = GetDpiForWindow(window);
            p->ptMinTrackSize = {MulDiv(450, dpi, 96), MulDiv(470, dpi, 96)};
            return 0;
        }
        case WM_SIZE:
            if (models)
                layout();
            return 0;
        case WM_DPICHANGED: {
            auto r = reinterpret_cast<RECT *>(lp);
            SetWindowPos(window, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top,
                         SWP_NOZORDER);
            if (models)
                layout();
            return 0;
        }
        case WM_TIMER:
            if (renderer)
                tick();
            return 0;
        case WM_MEASUREITEM: {
            auto item = reinterpret_cast<MEASUREITEMSTRUCT *>(lp);
            if (item->CtlID == 10) {
                item->itemHeight = MulDiv(20, GetDpiForWindow(window), 96);
                return TRUE;
            }
            break;
        }
        case WM_DRAWITEM: {
            auto item = reinterpret_cast<DRAWITEMSTRUCT *>(lp);
            if (item->CtlID != 10)
                break;
            if (item->itemID == UINT(-1))
                return TRUE;
            bool highlighted = item->itemState & ODS_SELECTED;
            FillRect(item->hDC, &item->rcItem,
                     GetSysColorBrush(highlighted ? COLOR_HIGHLIGHT : COLOR_WINDOW));
            bool broken = item->itemID < ids.size() && damagedIDs.count(ids[item->itemID]);
            SetTextColor(item->hDC, GetSysColor(broken        ? COLOR_GRAYTEXT
                                                : highlighted ? COLOR_HIGHLIGHTTEXT
                                                              : COLOR_WINDOWTEXT));
            SetBkMode(item->hDC, TRANSPARENT);
            LRESULT count = SendMessageW(item->hwndItem, CB_GETLBTEXTLEN, item->itemID, 0);
            if (count >= 0) {
                std::wstring label(size_t(count) + 1, 0);
                SendMessageW(item->hwndItem, CB_GETLBTEXT, item->itemID,
                             reinterpret_cast<LPARAM>(label.data()));
                auto rect = item->rcItem;
                rect.left += 4;
                DrawTextW(item->hDC, label.c_str(), int(count), &rect,
                          DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX);
            }
            if (item->itemState & ODS_FOCUS)
                DrawFocusRect(item->hDC, &item->rcItem);
            return TRUE;
        }
        case WM_COMMAND:
            if (LOWORD(wp) == 10 && HIWORD(wp) == CBN_SELCHANGE)
                select();
            else if (LOWORD(wp) == 101)
                import();
            else if (LOWORD(wp) == 102 || LOWORD(wp) == IDOK)
                activate();
            else if (LOWORD(wp) == 103)
                erase();
            else if (LOWORD(wp) == 104)
                cancelImport();
            else if (LOWORD(wp) == IDCANCEL)
                closed = true;
            else if (LOWORD(wp) >= 20 && LOWORD(wp) < 24) {
                mode = LOWORD(wp) - 20;
                started = now();
                previousKey.clear();
                previousMouse = {};
                for (int i = 0; i < 4; i++)
                    SendDlgItemMessageW(window, 20 + i, BM_SETCHECK, mode == i ? BST_CHECKED : BST_UNCHECKED,
                                        0);
            }
            return 0;
        case WM_DROPFILES: {
            auto drop = reinterpret_cast<HDROP>(wp);
            UINT n = DragQueryFileW(drop, 0, nullptr, 0);
            std::wstring p(n + 1, 0);
            DragQueryFileW(drop, 0, p.data(), n + 1);
            DragFinish(drop);
            p.resize(n);
            preview(fs::path(p));
            return 0;
        }
        case WM_CLOSE:
            closed = true;
            ShowWindow(window, SW_HIDE);
            return 0;
        }
        return DefWindowProcW(window, m, wp, lp);
    }
    static LRESULT CALLBACK proc(HWND w, UINT m, WPARAM wp, LPARAM lp) {
        auto p = reinterpret_cast<Picker *>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (m == WM_NCCREATE) {
            p = static_cast<Picker *>(reinterpret_cast<CREATESTRUCTW *>(lp)->lpCreateParams);
            p->window = w;
            SetWindowLongPtrW(w, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(p));
        }
        if (p)
            try {
                return p->message(m, wp, lp);
            } catch (const std::exception &e) {
                if (p->status)
                    p->statusText(wide(e.what()));
                return 0;
            }
        return DefWindowProcW(w, m, wp, lp);
    }
};
} // namespace
void showModelPicker(HWND owner, const fs::path &library, const std::string &current,
                     const Settings &settings, const DialogScreen &screen,
                     std::function<void(const std::string &)> apply,
                     std::function<void()> pump) {
    if (activePicker) {
        ShowWindow(activePicker, SW_RESTORE);
        RECT bounds{};
        if (GetWindowRect(activePicker, &bounds))
            screen.center(activePicker, {bounds.right - bounds.left, bounds.bottom - bounds.top});
        SetForegroundWindow(activePicker);
        return;
    }
    Picker p;
    p.library = library;
    p.current = p.selected = current;
    p.settings = &settings;
    p.apply = apply;
    p.pump = pump;
    p.started = now();
    HINSTANCE h = GetModuleHandleW(nullptr);
    WNDCLASSW cls{};
    cls.hInstance = h;
    cls.lpfnWndProc = Picker::proc;
    cls.lpszClassName = L"OrangeCatModelPicker";
    cls.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&cls);
    const auto bounds = screen.centeredBounds({500, 540});
    HWND w = CreateWindowExW(WS_EX_APPWINDOW, cls.lpszClassName, p.t(L"桌宠模型").c_str(),
                             WS_OVERLAPPEDWINDOW, bounds.left, bounds.top, bounds.right - bounds.left,
                             bounds.bottom - bounds.top, owner, nullptr, h, &p);
    if (!w)
        throw std::runtime_error("Cannot create model window");
    activePicker = w;
    try {
        const auto dpi = GetDpiForWindow(w);
        screen.center(w, {MulDiv(500, dpi, 96), MulDiv(540, dpi, 96)});
        auto control = [&](const wchar_t *type, const wchar_t *title, DWORD style, int id) {
            auto child = CreateWindowW(type, title, WS_CHILD | WS_VISIBLE | style, 0, 0, 0, 0, w,
                                       reinterpret_cast<HMENU>(INT_PTR(id)), h, nullptr);
            SendMessageW(child, WM_SETFONT, reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)), TRUE);
            return child;
        };
        p.models =
            control(L"COMBOBOX", L"",
                    CBS_DROPDOWNLIST | CBS_OWNERDRAWFIXED | CBS_HASSTRINGS | WS_VSCROLL | WS_TABSTOP, 10);
        p.viewport = control(L"STATIC", L"", 0, 11);
        SetWindowLongPtrW(p.viewport, GWL_EXSTYLE,
                          GetWindowLongPtrW(p.viewport, GWL_EXSTYLE) | WS_EX_NOREDIRECTIONBITMAP);
        p.status = control(L"STATIC", L"", 0, 12);
        control(L"BUTTON", L"", BS_PUSHBUTTON | WS_TABSTOP, 101);
        p.use = control(L"BUTTON", L"", BS_DEFPUSHBUTTON | WS_TABSTOP, 102);
        p.remove = control(L"BUTTON", L"", BS_PUSHBUTTON | WS_TABSTOP, 103);
        p.cancel = control(L"BUTTON", L"", BS_PUSHBUTTON | WS_TABSTOP, 104);
        for (int i = 0; i < 4; i++)
            control(L"BUTTON", L"", BS_AUTORADIOBUTTON | BS_PUSHLIKE | WS_TABSTOP | (i == 0 ? WS_GROUP : 0),
                    20 + i);
        SendDlgItemMessageW(w, 20, BM_SETCHECK, BST_CHECKED, 0);
        p.renderer = std::make_unique<Renderer>(p.viewport, executableDir() / "resources");
        p.localizeControls();
        p.select();
        p.layout();
        DragAcceptFiles(w, TRUE);
        ShowWindow(w, SW_SHOW);
        SetForegroundWindow(w);
        SetTimer(w, 1, 16, nullptr);
        MSG msg;
        while (!p.closed) {
            BOOL got = GetMessageW(&msg, nullptr, 0, 0);
            if (got <= 0) {
                p.closed = true;
                if (!got)
                    PostQuitMessage(int(msg.wParam));
                break;
            }
            if (!(msg.hwnd == w || IsChild(w, msg.hwnd)) || !IsDialogMessageW(w, &msg)) {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    } catch (...) {
        p.renderer.reset();
        DestroyWindow(w);
        activePicker = nullptr;
        throw;
    }
    p.renderer.reset();
    DestroyWindow(w);
    activePicker = nullptr;
}
} // namespace cat
